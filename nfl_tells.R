# Do NFL team's play calls shift based on the last play?
# And if so, does this hurt or help efficiency?
library(tidyverse)
library(nflreadr)
library(ggrepel)

pbp <- load_pbp(seasons = 2021:2025)

pbp_seq <- pbp |>
  arrange(game_id, drive, play_id) |>
  group_by(game_id, drive) |>
  mutate(
    # Define true coaching play-call intent (scrambles count as PASS intent)
    call_type = case_when(
      play_type == "no_play" | qb_kneel == 1 | qb_spike == 1 ~ "OTHER",
      qb_dropback == 1 ~ "PASS",
      rush == 1 & qb_scramble == 0 ~ "RUN",
      TRUE ~ "OTHER"
    ),
    # Grab the previous play's call and success within the same drive
    prev_play = lag(call_type),
    prev_success = lag(success),
    prev_penalty = lag(penalty),
    # Check if this is the very first play of the drive
    drive_play_num = row_number(),
    # Build the context column
    context = case_when(
      drive_play_num == 1 ~ "Drive_Open",
      prev_play == "OTHER" | is.na(prev_play) ~ NA_character_,
      prev_penalty == 1 ~ NA_character_, # Don't attribute shift to a penalty-interrupted play
      TRUE ~ paste0(prev_play, "_", ifelse(prev_success == 1, "Success", "Fail"))
    )
  ) |>
  ungroup()


pbp_clean <- pbp_seq |>
  filter(
    # keep only true play calls
    call_type %in% c("RUN", "PASS"),
    !is.na(context),
    !is.na(posteam),
    !is.na(down),
    !is.na(ydstogo),
    qtr <= 4, # take out OT; rules and play calling in OT has changed over our sample
    half_seconds_remaining > 120, # take out 2-minute drill play calling
    wp >= 0.05, wp <= 0.95 # take out garbage time
  ) |>
  mutate(
    dist_bucket = case_when(
      down == 1 & ydstogo <= 10 ~ "10",
      ydstogo <= 3 ~ "Short",
      ydstogo <= 7 ~ "Med",
      TRUE ~ "Long"
  ))

# adjusted states
pbp_clean <- pbp_clean |>
  mutate(
    state = case_when(
      goal_to_go == 1 & ydstogo <= 3 ~ "GTG_Short",
      goal_to_go == 1 ~ "GTG_Long",
      down == 1 & ydstogo < 10 ~ "D1_Short",
      down == 1 & ydstogo == 10 ~ "D1_10",
      down == 1 & ydstogo > 10 ~ "D1_Long",
      down == 4 ~ "D4",
      TRUE ~ paste0("D", down, "_", dist_bucket)
    )
  )

# checked state sample sizes to determine which to go forward with
pbp_clean |> 
  count(state, sort = TRUE) |> 
  print(n = Inf)

# took out less common states/situations
pbp_model <- pbp_clean |>
  filter(!state %in% c("D1_Long", "D1_Short", "D4", "GTG_Short", "GTG_Long"))

# States included:
# D1_10, D2_Long, D2_Med, D2_Short, D3_Long, D3_Med, D3_Short

# Compute team-season baseline Q(a | s) over the exact modeling pool
baseline_q <- pbp_model |>
  count(posteam, season, state, call_type, name = "n_base") |>
  group_by(posteam, season, state) |>
  mutate(
    n_state = sum(n_base),
    q_prob = n_base / n_state
  ) |>
  ungroup() |>
  select(posteam, season, state, call_type, q_prob, n_state)

# Compute context-conditioned counts P(a | s, c)
context_counts <- pbp_model |>
  count(posteam, season, state, context, call_type, name = "n_act")

context_totals <- context_counts |>
  group_by(posteam, season, state, context) |>
  summarise(n_cell = sum(n_act), .groups = "drop")

# Minimum plays per (posteam, season, state, context) cell to reduce small-sample bias
min_cell_n <- 15
eps <- 1e-4 # Tiny floor for log2 safety after smoothing

# Complete grid of actions (RUN, PASS) so missing actions are explicit 0s
actions <- tibble(call_type = c("RUN", "PASS"))

# Keep only cells meeting the sample-size guardrail
valid_cells <- context_totals |>
  filter(n_cell >= min_cell_n)

# Expand to (RUN, PASS), attach Q(a | s), apply mild smoothing, compute KL
cell_kl <- valid_cells |>
  crossing(actions) |>
  left_join(context_counts, by = c("posteam", "season", "state", "context", "call_type")) |>
  mutate(n_act = coalesce(n_act, 0L)) |>
  left_join(baseline_q, by = c("posteam", "season", "state", "call_type")) |>
  mutate(
    q_prob = coalesce(q_prob, 0),
    n_state = coalesce(n_state, 0L)
  ) |>
  group_by(posteam, season, state, context) |>
  mutate(
    # Light additive smoothing (alpha = 0.5 per action) to stabilize rare tails
    alpha = 0.5,
    p_smooth = (n_act + alpha) / (n_cell + 2 * alpha),
    q_smooth = pmax(q_prob, eps),
    n_state_cell = max(n_state)
  ) |>
  summarise(
    n_cell = first(n_cell),
    n_state = first(n_state_cell),
    kl_bits = sum(p_smooth * log2(p_smooth / q_smooth)),
    .groups = "drop"
  )

# Aggregate context KL -> State Tell Score (weighted by P(c | s) within valid cells)
state_tell <- cell_kl |>
  group_by(posteam, season, state) |>
  mutate(
    n_state_valid = sum(n_cell),
    w_context = n_cell / n_state_valid
  ) |>
  summarise(
    n_state_valid = first(n_state_valid),
    state_tell_bits = sum(w_context * kl_bits),
    .groups = "drop"
  )

# Aggregate State Tell Score -> Team-Season Tell Score (weighted by P(s))
team_tell <- state_tell |>
  group_by(posteam, season) |>
  mutate(
    n_total_valid = sum(n_state_valid),
    w_state = n_state_valid / n_total_valid
  ) |>
  summarise(
    plays_modeled = first(n_total_valid),
    tell_score_bits = sum(w_state * state_tell_bits),
    .groups = "drop"
  )

# Efficiency metrics over the exact same pbp_model rows
efficiency <- pbp_model |>
  group_by(posteam, season) |>
  summarise(
    epa_per_play = mean(epa, na.rm = TRUE),
    success_rate = mean(success, na.rm = TRUE),
    .groups = "drop"
  )

# Final table
team_summary <- team_tell |>
  left_join(efficiency, by = c("posteam", "season")) |>
  arrange(desc(tell_score_bits))

print(team_summary, n = 20)





# Correlation tests and residual
cor_epa <- cor.test(team_summary$tell_score_bits, team_summary$epa_per_play)
cor_sr  <- cor.test(team_summary$tell_score_bits, team_summary$success_rate)

print(cor_epa)
print(cor_sr)

lm_epa <- lm(epa_per_play ~ tell_score_bits, data = team_summary)
summary(lm_epa)

team_summary <- team_summary |>
  mutate(
    pred_epa  = predict(lm_epa, newdata = team_summary),
    epa_resid = epa_per_play - pred_epa
  )

# Scouting drill-down: biggest (state, context) pass-rate shifts on top tells
top_teams <- team_summary |>
  slice_max(tell_score_bits, n = 3) |>
  select(posteam, season)

top_tells_detail <- valid_cells |>
  semi_join(top_teams, by = c("posteam", "season")) |>
  crossing(actions) |>
  left_join(context_counts, by = c("posteam", "season", "state", "context", "call_type")) |>
  mutate(n_act = coalesce(n_act, 0L)) |>
  left_join(baseline_q, by = c("posteam", "season", "state", "call_type")) |>
  filter(call_type == "PASS") |>
  mutate(
    base_pass_pct = round(100 * coalesce(q_prob, 0), 1),
    ctx_pass_pct  = round(100 * n_act / n_cell, 1),
    pass_shift    = round(ctx_pass_pct - base_pass_pct, 1)
  ) |>
  left_join(
    cell_kl |> select(posteam, season, state, context, kl_bits),
    by = c("posteam", "season", "state", "context")
  ) |>
  arrange(desc(kl_bits)) |>
  select(posteam, season, state, context, n_cell, base_pass_pct, ctx_pass_pct, pass_shift, kl_bits)

print(top_tells_detail, n = 15)

# Portfolio visuals
dir.create("plots", showWarnings = FALSE)
dir.create("outputs", showWarnings = FALSE)

med_tell <- median(team_summary$tell_score_bits)
med_epa  <- median(team_summary$epa_per_play)

labels_df <- team_summary |>
  filter(
    (posteam == "DET" & season == 2024) |
      (posteam == "MIN" & season == 2021) |
      (posteam == "MIN" & season == 2025) |
      (posteam == "BUF" & season == 2025) |
      (posteam == "CIN" & season == 2025)
  )

p_scatter <- ggplot(team_summary, aes(x = tell_score_bits, y = epa_per_play)) +
  geom_hline(yintercept = med_epa, linetype = "dashed", color = "grey60") +
  geom_vline(xintercept = med_tell, linetype = "dashed", color = "grey60") +
  geom_point(aes(color = success_rate, size = plays_modeled), alpha = 0.85) +
  geom_smooth(method = "lm", se = TRUE, color = "#1f2937", linewidth = 0.9) +
  geom_text_repel(
    data = labels_df,
    aes(label = paste(posteam, season)),
    size = 3.2,
    box.padding = 0.4,
    max.overlaps = Inf,
    seed = 12
  ) +
  scale_color_viridis_c(option = "C", labels = scales::percent_format(accuracy = 1)) +
  labs(
    title = "Play-Calling Tells Do Not Explain Season-Long EPA/Play",
    subtitle = "160 NFL team-seasons (2021-2025); KL divergence vs. state-specific baseline Q(a | s)",
    x = "Tell Score (bits, KL divergence)",
    y = "EPA per Play (modeled snaps)",
    color = "Success Rate",
    size = "Modeled Plays"
  ) +
  theme_minimal(base_size = 12)

team_order <- team_summary |>
  group_by(posteam) |>
  summarise(mean_tell = mean(tell_score_bits), .groups = "drop") |>
  arrange(mean_tell) |>
  pull(posteam)

p_heatmap <- team_summary |>
  mutate(posteam = factor(posteam, levels = team_order)) |>
  ggplot(aes(x = factor(season), y = posteam, fill = tell_score_bits)) +
  geom_tile(color = "white", linewidth = 0.4) +
  scale_fill_viridis_c(option = "magma", name = "Tell Score\n(bits)") +
  labs(
    title = "Sequencing Predictability Across Teams and Seasons",
    subtitle = "Teams ordered by 5-year mean Tell Score",
    x = "Season",
    y = NULL
  ) +
  theme_minimal(base_size = 11) +
  theme(panel.grid = element_blank())

ggsave("plots/tell_vs_epa_scatter.png", p_scatter, width = 9, height = 6, dpi = 300)
ggsave("plots/tell_heatmap.png", p_heatmap, width = 7.5, height = 9.5, dpi = 300)
write_csv(team_summary, "outputs/team_summary.csv")
