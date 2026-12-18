# NFL Play-Calling Predictability vs. Offensive Efficiency (2021–2025)

**Do predictable play-calling sequences hurt an NFL offense?**  
Using 5 seasons of play-by-play data (`nflreadr`) across all 160 team-seasons (2021–2025), this project measures how much a team's run/pass distribution shifts based on the previous play's call and outcome, then tests whether those "tells" explain season-long offensive efficiency.

---

## Main Finding

**Sequencing predictability shows no statistically significant linear relationship with season-long offensive efficiency.**

* **Tell Score vs. EPA/Play:** `r = 0.0718`, `p = 0.3667`, 95% CI `[-0.0843, 0.2245]` (`df = 158`)
* **Tell Score vs. Success Rate:** `r = 0.0984`, `p = 0.216` (`df = 158`)

Offenses with a high-tell score can still be elite (BUF 2025), while low-tell offenses can also be a top offense in the league (DET 2024). This shows that an offense's overall talent and execution outweigh the effect of predictable play call patterns.

![Tell Score vs EPA per Play](plots/tell_vs_epa_scatter.png)

---

## Methodology

Each team's tell score was measured by comparing a context-conditioned distribution $P(a \mid s, c)$ against its own state-specific baseline identity $Q(a \mid s)$ using KL Divergence (bits):

* **Play-Call Intent:** Quarterback scrambles were counted as a pass call, while designed quarterback runs were counted as a rush. Kneels, spikes, and no-plays were excluded from the study.
* **Context:** Context was determined based on the prior play call and outcome of the play call. This gave 5 context categories: `Drive_Open`, `RUN_Success`, `RUN_Fail`, `PASS_Success`, and `PASS_Fail`, with penalty-interrupted prior snaps excluded. Success vs. Fail was determined using positive or negative EPA.
* **Game-State Filters:** The study excluded overtime (`qtr <= 4`), two-minute drills (`half_seconds_remaining > 120`), and garbage time (`0.05 <= wp <= 0.95`). The study then looked into the most common 7 down-and-distance states (`D1_10`, `D2_Short/Med/Long`, `D3_Short/Med/Long`), while excluding goal-to-go plays, fourth down attempts, and rare first-down situations (1st & 5, 1st & 20, etc.) due to low sample size.
* **Sample Size Guidelines:** Any cell (`posteam`, `season`, `state`, `context`) with fewer than 15 plays was dropped. Additionally, Laplace smoothing (`alpha = 0.5`) was applied to avoid zero-probability estimates and keep small cells from skewing the results.

---

## Team-Season Tell Scores (2021–2025)

![Sequencing Predictability Heatmap](tell_heatmap.png)

Most franchises fluctuate in tell-scores from year to year. This happens both when franchises change play-callers (TB throughout the 5 years) and when a play-caller remains constant (CIN - Zac Taylor). It is worth noting that Minnesota consistently remained near the top in tell score, including 2021 which was pre-Kevin O'Connell. Further tests and studies into play-caller changes could give better results into whether certain play-callers have tendencies that are not just random.

---

## Notable Extremes

| Rank Group | Team-Season | Modeled Plays | Tell Score (bits) | EPA / Play | Success Rate |
| :--- | :--- | :---: | :---: | :---: | :---: |
| Highest | MIN 2021 | 520 | 0.0749 | 0.103 | 46.6% |
| Highest | MIN 2024 | 569 | 0.0712 | 0.047 | 49.5% |
| Highest | CIN 2025 | 480 | 0.0619 | 0.004 | 46.6% |
| Highest | MIN 2025 | 433 | 0.0597 | -0.086 | 45.6% |
| Highest | BUF 2025 | 670 | 0.0584 | 0.124 | 49.7% |
| Lowest | DET 2025 | 557 | 0.0057 | 0.069 | 45.5% |
| Lowest | DET 2024 | 533 | 0.0064 | 0.159 | 53.3% |
| Lowest | SEA 2021 | 503 | 0.0082 | 0.030 | 42.6% |
| Lowest | PHI 2023 | 588 | 0.0083 | 0.054 | 45.8% |
| Lowest | LA 2023 | 564 | 0.0086 | 0.066 | 48.9% |

---

## Limitations & Next Steps

* **Unmodeled context:** Further tests could control for different context situations, including personnel and formation. Do certain teams use a specific personnel differently based on the situation?
* **Correlation ≠ causation:** A flat season-wide slope does not measure whether defenses actively diagnosed a specific tell on game day.
* **Future Additions:** Future studies can split by offensive play-caller/OC rather than franchise, dive deeper into specific states/situations, and test how offensive identities change based on score and time remaining.

---

## Repository Structure

* `nfl_tells.R` — Full reproducible R pipeline (`tidyverse`, `nflreadr`, `ggrepel`)
* `tell_vs_epa_scatter.png` & `tell_heatmap.png` — Generated portfolio visuals
* `team_summary.csv` — Final 160 team-season dataset