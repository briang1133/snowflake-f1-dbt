{{
    config(
        materialized='semantic_view',
        static_analysis='off',
    )
}}

TABLES (
  races AS {{ ref('dim_races') }} PRIMARY KEY (session_key)
    WITH SYNONYMS = ('grands prix', 'GPs', 'rounds') COMMENT = 'One row per Grand Prix race (2025-2026 seasons)',
  teams AS {{ ref('dim_teams') }} PRIMARY KEY (team_name)
    WITH SYNONYMS = ('constructors') COMMENT = 'One row per Formula 1 racing team (constructor)',
  team_race AS {{ ref('fct_team_race_performance') }} PRIMARY KEY (team_race_id)
    COMMENT = 'One row per team per Grand Prix: points, reliability, pit crew execution, tyre strategy',
  driver_race AS {{ ref('fct_driver_race_breakdown') }} PRIMARY KEY (driver_race_id)
    COMMENT = 'One row per driver per Grand Prix: result, points, lap pace, pit stops, tyre strategy',
  debrief AS {{ ref('fct_team_debrief') }} PRIMARY KEY (team_race_id)
    COMMENT = 'One row per team per Grand Prix: car pace deficit, tyre degradation, teammate spread, aero profile',
  pit_stops AS {{ ref('int_team_pit_stops') }} PRIMARY KEY (pit_stop_id)
    COMMENT = 'One row per pit lane visit',
  stints AS {{ ref('int_stint_degradation') }} PRIMARY KEY (stint_id)
    COMMENT = 'One row per driver tyre stint with fuel-corrected degradation',
  win_factors AS {{ ref('fct_race_win_factors') }} PRIMARY KEY (race_factor_id)
    WITH SYNONYMS = ('why the winner won', 'race win analysis', 'winning factors')
    COMMENT = 'One row per Grand Prix and factor explaining why the winner beat the runner-up (P2)',
  race_debrief AS {{ ref('fct_race_debrief_narrative') }} PRIMARY KEY (session_key)
    WITH SYNONYMS = ('race report', 'race summary', 'post-race debrief')
    COMMENT = 'One row per Grand Prix: AI-written technical debrief of why the winner won'
)
RELATIONSHIPS (
  team_race_to_races AS team_race (session_key) REFERENCES races,
  team_race_to_teams AS team_race (team_name) REFERENCES teams,
  driver_race_to_races AS driver_race (session_key) REFERENCES races,
  driver_race_to_teams AS driver_race (team_name) REFERENCES teams,
  debrief_to_races AS debrief (session_key) REFERENCES races,
  debrief_to_teams AS debrief (team_name) REFERENCES teams,
  pit_stops_to_races AS pit_stops (session_key) REFERENCES races,
  pit_stops_to_teams AS pit_stops (team_name) REFERENCES teams,
  stints_to_races AS stints (session_key) REFERENCES races,
  stints_to_teams AS stints (team_name) REFERENCES teams,
  win_factors_to_races AS win_factors (session_key) REFERENCES races,
  race_debrief_to_races AS race_debrief (session_key) REFERENCES races
)
FACTS (
  team_race.team_points_scored AS team_race.team_points_scored,
  team_race.elite_stop_count AS team_race.elite_stop_count COMMENT = 'Service pit stops under 2.5 seconds in that race',
  team_race.service_pit_stops AS team_race.service_pit_stops COMMENT = 'Stationary tyre-service pit stops in that race',
  driver_race.points_scored AS driver_race.points_scored,
  driver_race.winning_margin_seconds AS driver_race.winning_margin_seconds
    WITH SYNONYMS = ('winning margin', 'margin of victory')
    COMMENT = 'Race winner''s gap to second place in seconds (same value on every row of that race)',
  driver_race.gap_to_leader_seconds AS driver_race.gap_to_leader_seconds
    WITH SYNONYMS = ('gap to winner', 'gap to leader', 'time behind winner')
    COMMENT = 'Finishing gap to the race winner in seconds (0 for the winner; NULL when lapped or not classified)',
  pit_stops.stop_duration_seconds AS pit_stops.stop_duration_seconds
    COMMENT = 'Stationary pit stop time in seconds (car stopped, tyres changed)',
  debrief.car_pace_deficit_pct AS debrief.car_pace_deficit_pct,
  debrief.avg_deg_slope_s_per_lap AS debrief.avg_deg_slope_s_per_lap COMMENT = 'Team mean fuel-corrected degradation slope in that race (seconds per lap)',
  stints.deg_slope_s_per_lap AS stints.deg_slope_s_per_lap,
  win_factors.time_gained_s AS win_factors.time_gained_s
    WITH SYNONYMS = ('time gained', 'advantage seconds')
    COMMENT = 'Winner''s estimated advantage over the runner-up from this factor, in seconds over the race (positive = winner gained)',
  win_factors.factor_value AS win_factors.factor_value
    COMMENT = 'Raw factor delta (winner vs runner-up), units depend on the factor: s/lap, positions, km/h, s',
  win_factors.headline_rank AS win_factors.headline_rank
    COMMENT = '1 = most decisive headline factor (start, race pace, pit lane); NULL for supporting factors'
)
DIMENSIONS (
  races.season AS races.season_year WITH SYNONYMS = ('year', 'season year') COMMENT = 'Championship season, e.g. 2025 or 2026',
  races.grand_prix AS races.meeting_name WITH SYNONYMS = ('race', 'GP', 'race name', 'event') COMMENT = 'Grand Prix name, e.g. Las Vegas Grand Prix',
  races.circuit AS races.circuit_short_name WITH SYNONYMS = ('track', 'venue') COMMENT = 'Circuit short name, e.g. Las Vegas, Lusail, Monza',
  races.country AS races.country_name,
  races.race_date AS races.race_date WITH SYNONYMS = ('date') COMMENT = 'Race day',
  races.circuit_archetype AS races.circuit_archetype WITH SYNONYMS = ('track type', 'circuit type')
    COMMENT = 'Engineering archetype: high_downforce_street, low_drag_power, high_speed_aero, rear_limited_traction, balanced_all_round, unknown',
  races.downforce_level AS races.downforce_level,
  races.tyre_deg_severity AS races.tyre_deg_severity WITH SYNONYMS = ('tire wear severity'),
  races.overtaking_difficulty AS races.overtaking_difficulty,
  teams.team AS teams.team_name WITH SYNONYMS = ('constructor', 'team name', 'manufacturer') COMMENT = 'Racing team (constructor) name, e.g. McLaren, Ferrari, Red Bull Racing',
  teams.team_colour_hex AS teams.team_colour_hex,
  team_race.team_race_date AS team_race.race_date COMMENT = 'Race day of the team entry (use for per-race trends of team metrics)',
  driver_race.driver AS driver_race.driver_full_name WITH SYNONYMS = ('driver name', 'racer') COMMENT = 'Driver full name',
  driver_race.driver_code AS driver_race.driver_acronym WITH SYNONYMS = ('driver acronym', 'driver abbreviation') COMMENT = 'Three-letter driver code, e.g. VER, NOR, LEC',
  driver_race.finish_position AS driver_race.finish_position WITH SYNONYMS = ('result', 'position', 'place'),
  driver_race.is_winner AS driver_race.is_winner,
  driver_race.is_dnf AS driver_race.is_dnf WITH SYNONYMS = ('retired', 'did not finish'),
  driver_race.tyre_strategy AS driver_race.tyre_strategy WITH SYNONYMS = ('tire strategy', 'stint sequence'),
  pit_stops.is_service_stop AS pit_stops.is_service_stop COMMENT = 'True for stationary tyre-change stops (excludes drive-throughs and penalties)',
  pit_stops.pit_execution_tier AS pit_stops.pit_execution_tier COMMENT = 'elite (<2.5s), strong, average, slow_or_issue',
  pit_stops.pit_driver_code AS pit_stops.driver_acronym,
  stints.compound AS stints.compound WITH SYNONYMS = ('tyre', 'tire', 'tyre compound', 'tire compound') COMMENT = 'Pirelli compound: SOFT, MEDIUM, HARD, INTERMEDIATE, WET',
  stints.pirelli_c_spec AS stints.pirelli_c_spec WITH SYNONYMS = ('C-spec', 'compound spec') COMMENT = 'Pirelli C1 (hardest) to C5 (softest)',
  stints.deg_profile_tier AS stints.deg_profile_tier,
  debrief.debrief_race_date AS debrief.race_date COMMENT = 'Race day of the debrief entry (use for per-race trends of debrief metrics)',
  debrief.lead_driver_code AS debrief.lead_driver_acronym COMMENT = 'Faster of the two team drivers in that race',
  debrief.car_pace_rank AS debrief.car_pace_rank COMMENT = 'Team car pace rank in the race (1 = fastest car)',
  debrief.primary_focus_area AS debrief.primary_focus_area WITH SYNONYMS = ('focus area', 'priority', 'debrief diagnosis'),
  win_factors.factor AS win_factors.factor WITH SYNONYMS = ('reason', 'win reason', 'deciding factor')
    COMMENT = 'Qualifying & grid, Start & lap 1, Race pace (clean laps), Pit lane time, Tyre degradation, Sector 1-3, Top speed, Consistency',
  win_factors.is_component_of_pace AS win_factors.is_component_of_pace
    COMMENT = 'True for sector, tyre, top-speed and consistency rows, which explain race pace and must not be added to it',
  win_factors.evidence AS win_factors.evidence COMMENT = 'Human-readable numbers backing the factor (winner vs runner-up)',
  win_factors.race_winner AS win_factors.winner COMMENT = 'Race winner (driver full name)',
  win_factors.race_runner_up AS win_factors.runner_up WITH SYNONYMS = ('P2', 'second place') COMMENT = 'Runner-up (driver full name)',
  race_debrief.debrief_markdown AS race_debrief.debrief_markdown WITH SYNONYMS = ('race debrief text', 'race analysis')
    COMMENT = 'AI-written markdown explaining why the winner won; return as-is when asked why someone won a race'
)
METRICS (
  team_race.team_points AS SUM(team_race.team_points_scored) WITH SYNONYMS = ('constructor points', 'championship points', 'points')
    COMMENT = 'Total constructor championship points',
  team_race.races_run AS COUNT(team_race.team_race_id) WITH SYNONYMS = ('entries', 'team race entries')
    COMMENT = 'Number of Grand Prix team entries',
  team_race.races_analyzed AS COUNT(DISTINCT team_race.session_key) COMMENT = 'Number of distinct Grands Prix',
  team_race.points_per_race AS SUM(team_race.team_points_scored) / NULLIF(COUNT(team_race.team_race_id), 0)
    COMMENT = 'Average constructor points per Grand Prix entry',
  team_race.double_points_races AS SUM(IFF(team_race.is_double_points_finish, 1, 0))
    COMMENT = 'Races where both cars finished in the points',
  team_race.double_points_rate AS SUM(IFF(team_race.is_double_points_finish, 1, 0)) / NULLIF(COUNT(team_race.team_race_id), 0)
    COMMENT = 'Share of Grands Prix where both cars scored points',
  team_race.total_dnfs AS SUM(team_race.dnf_count) WITH SYNONYMS = ('retirements', 'DNFs'),
  team_race.total_service_pit_stops AS SUM(team_race.service_pit_stops) WITH SYNONYMS = ('pit stops'),
  team_race.total_elite_pit_stops AS SUM(team_race.elite_stop_count) COMMENT = 'Stationary pit stops under 2.5 seconds',
  team_race.elite_pit_stop_rate AS SUM(team_race.elite_stop_count) / NULLIF(SUM(team_race.service_pit_stops), 0)
    COMMENT = 'Share of service pit stops completed in under 2.5 seconds',
  team_race.avg_pit_stop_seconds AS AVG(team_race.avg_stop_duration_seconds) WITH SYNONYMS = ('average pit stop', 'avg stop time')
    COMMENT = 'Mean stationary pit stop time (seconds), averaged across team race entries',
  team_race.fastest_pit_stop_seconds AS MIN(team_race.fastest_stop_duration_seconds) WITH SYNONYMS = ('quickest pit stop', 'best stop time'),
  team_race.fastest_stop_awards AS SUM(IFF(team_race.had_race_fastest_stop, 1, 0)) COMMENT = 'Grands Prix where the team had the fastest pit stop',
  team_race.top_speed_kph AS MAX(team_race.max_speed_trap_kph) WITH SYNONYMS = ('top speed', 'speed trap'),
  driver_race.driver_points AS SUM(driver_race.points_scored) WITH SYNONYMS = ('drivers points', 'driver championship points'),
  driver_race.race_wins AS SUM(IFF(driver_race.is_winner, 1, 0)) WITH SYNONYMS = ('wins', 'victories'),
  driver_race.podiums AS SUM(IFF(driver_race.finish_position <= 3, 1, 0)),
  driver_race.driver_races AS COUNT(driver_race.driver_race_id) WITH SYNONYMS = ('starts'),
  driver_race.avg_finish_position AS AVG(driver_race.finish_position) WITH SYNONYMS = ('average finish'),
  driver_race.fastest_lap_seconds AS MIN(driver_race.fastest_lap_seconds) WITH SYNONYMS = ('fastest lap', 'best lap time'),
  pit_stops.median_stop_seconds AS MEDIAN(pit_stops.stop_duration_seconds) WITH SYNONYMS = ('median pit stop')
    COMMENT = 'Median stationary stop time across individual pit stops (filter is_service_stop = TRUE for tyre stops)',
  pit_stops.pit_stop_count AS COUNT(pit_stops.pit_stop_id),
  stints.stint_count AS COUNT(stints.stint_id) WITH SYNONYMS = ('stints'),
  stints.avg_stint_laps AS AVG(stints.stint_laps) WITH SYNONYMS = ('stint length'),
  stints.avg_compound_deg_slope AS AVG(stints.deg_slope_s_per_lap) COMMENT = 'Mean fuel-corrected degradation (seconds lost per lap) across stints',
  debrief.avg_car_pace_deficit_pct AS AVG(debrief.car_pace_deficit_pct) WITH SYNONYMS = ('pace deficit', 'gap to fastest car')
    COMMENT = 'Mean fuel-corrected pace deficit of the team''s faster car vs. the race benchmark car (fraction, 0.01 = 1%)',
  debrief.avg_tyre_deg_slope AS AVG(debrief.avg_deg_slope_s_per_lap) WITH SYNONYMS = ('tyre degradation', 'tire deg', 'tyre wear')
    COMMENT = 'Mean fuel-corrected tyre degradation slope (seconds lost per lap)',
  debrief.avg_teammate_pace_spread AS AVG(debrief.teammate_pace_spread_s) WITH SYNONYMS = ('teammate gap', 'driver spread')
    COMMENT = 'Mean lap-time gap between teammates in identical cars (seconds per lap)',
  debrief.avg_speed_trap_delta_kph AS AVG(debrief.speed_trap_delta_vs_field_kph) WITH SYNONYMS = ('straight-line speed advantage', 'aero profile')
    COMMENT = 'Speed-trap delta vs. field average (positive = lower drag / higher top speed)',
  debrief.total_purple_mini_sectors AS SUM(debrief.total_purple_mini_sectors) WITH SYNONYMS = ('purple sectors'),
  debrief.avg_team_points AS AVG(debrief.team_points_scored) COMMENT = 'Mean constructor points per Grand Prix entry (debrief grain)',
  debrief.debrief_entries AS COUNT(debrief.team_race_id) COMMENT = 'Number of team race entries with a post-race debrief',
  win_factors.total_time_gained_s AS SUM(win_factors.time_gained_s)
    COMMENT = 'Sum of time gained across factors; only meaningful filtered to is_component_of_pace = FALSE'
)
COMMENT = 'Formula 1 constructor and driver analytics for the 2025-2026 seasons (OpenF1): points, results, pit crew execution, tyre strategy and degradation, car pace, and teammate benchmarks'
AI_SQL_GENERATION 'Season means races.season. "Points" means constructor points (team_race.team_points) unless the question names a driver. Pit stop time means stationary stop time; for individual stops filter pit_stops.is_service_stop = TRUE. Lower is better for pit stop times, pace deficit, degradation, teammate spread, and finish position. Pace deficit values are fractions (0.01 = 1%). Round seconds to 2 decimals and percentages to 1 decimal place. Grand Prix names end in "Grand Prix" (e.g. "Las Vegas Grand Prix"); match them with ILIKE. For "why did X win" questions return race_debrief.debrief_markdown plus win_factors rows (factor, time_gained_s, evidence) ordered by headline_rank NULLS LAST; never sum time_gained_s across rows where is_component_of_pace is TRUE.'
AI_VERIFIED_QUERIES (
  constructor_standings_2026 AS (
    QUESTION 'What are the 2026 constructor standings?'
    ONBOARDING_QUESTION TRUE
    SQL 'SELECT tr.team_name, SUM(tr.team_points_scored) AS team_points, COUNT(tr.team_race_id) AS races_run FROM __team_race AS tr JOIN __races AS r ON tr.session_key = r.session_key WHERE r.season = 2026 GROUP BY tr.team_name ORDER BY team_points DESC NULLS LAST'
  ),
  fastest_median_pit_stop_2026 AS (
    QUESTION 'Which team had the fastest median pit stop in 2026?'
    ONBOARDING_QUESTION TRUE
    SQL 'SELECT ps.team_name, ROUND(MEDIAN(ps.stop_duration_seconds), 2) AS median_stop_seconds, COUNT(ps.pit_stop_id) AS pit_stops FROM __pit_stops AS ps JOIN __races AS r ON ps.session_key = r.session_key WHERE ps.is_service_stop = TRUE AND r.season = 2026 GROUP BY ps.team_name ORDER BY median_stop_seconds ASC NULLS LAST'
  ),
  las_vegas_2026_winner AS (
    QUESTION 'Who won the 2026 Las Vegas Grand Prix?'
    ONBOARDING_QUESTION TRUE
    SQL 'SELECT r.grand_prix, dr.driver, dr.team_name, dr.winning_margin_seconds FROM __driver_race AS dr JOIN __races AS r ON dr.session_key = r.session_key WHERE dr.is_winner = TRUE AND r.season = 2026 AND r.grand_prix ILIKE ''%Las Vegas%'''
  ),
  most_wins_2025 AS (
    QUESTION 'Which drivers won the most races in 2025?'
    SQL 'SELECT dr.driver, dr.team_name, SUM(IFF(dr.is_winner, 1, 0)) AS race_wins FROM __driver_race AS dr JOIN __races AS r ON dr.session_key = r.session_key WHERE r.season = 2025 GROUP BY dr.driver, dr.team_name HAVING SUM(IFF(dr.is_winner, 1, 0)) > 0 ORDER BY race_wins DESC NULLS LAST'
  ),
  tyre_deg_high_downforce_street AS (
    QUESTION 'Which constructor has the worst tyre degradation on high-downforce street circuits?'
    SQL 'SELECT d.team_name, ROUND(AVG(d.avg_deg_slope_s_per_lap), 4) AS avg_tyre_deg_slope FROM __debrief AS d JOIN __races AS r ON d.session_key = r.session_key WHERE r.circuit_archetype = ''high_downforce_street'' AND d.avg_deg_slope_s_per_lap IS NOT NULL GROUP BY d.team_name ORDER BY avg_tyre_deg_slope DESC NULLS LAST'
  ),
  why_winner_won_las_vegas_2026 AS (
    QUESTION 'Why did the winner win the 2026 Las Vegas Grand Prix?'
    ONBOARDING_QUESTION TRUE
    SQL 'SELECT wf.winner, wf.runner_up, wf.factor, wf.headline_rank, wf.time_gained_s, wf.evidence, rd.debrief_markdown FROM __win_factors AS wf JOIN __races AS r ON wf.session_key = r.session_key JOIN __race_debrief AS rd ON r.session_key = rd.session_key WHERE r.season = 2026 AND r.grand_prix ILIKE ''%Las Vegas%'' ORDER BY wf.headline_rank ASC NULLS LAST, wf.factor'
  ),
  elite_pit_stop_rate_by_season AS (
    QUESTION 'What is each team''s elite pit stop rate by season?'
    SQL 'SELECT r.season, tr.team_name, ROUND(SUM(tr.elite_stop_count) / NULLIF(SUM(tr.service_pit_stops), 0), 3) AS elite_pit_stop_rate FROM __team_race AS tr JOIN __races AS r ON tr.session_key = r.session_key GROUP BY r.season, tr.team_name ORDER BY r.season, elite_pit_stop_rate DESC NULLS LAST'
  )
)
