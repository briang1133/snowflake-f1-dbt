{{
    config(
        materialized='table',
    )
}}

-- Why the winner won: one row per race and factor, comparing the winner with the runner-up (P2).
-- time_gained_s is the winner's estimated advantage in seconds over the race (positive = winner gained).
-- Race pace already includes tyre degradation and the sector splits, so those rows carry
-- is_component_of_pace = true and are left out of the headline ranking to avoid double counting.

with drivers as (
    select * from {{ ref('fct_driver_race_breakdown') }}
    where finish_position in (1, 2)
),

grid as (
    select * from {{ ref('stg_openf1__starting_grid') }}
),

positions as (
    select * from {{ ref('int_race_lap_positions') }}
),

stints as (
    select * from {{ ref('int_stint_degradation') }}
),

races as (
    select * from {{ ref('dim_races') }}
),

-- Time lost to tyre wear per driver: a stint of n clean laps at slope k s/lap loses about k * n(n-1)/2.
driver_deg as (
    select
        session_key,
        driver_number,
        sum(deg_slope_s_per_lap * clean_lap_count * (clean_lap_count - 1) / 2.0) as deg_time_loss_s,
        sum(deg_slope_s_per_lap * clean_lap_count) / nullif(sum(iff(deg_slope_s_per_lap is not null, clean_lap_count, 0)), 0)
            as weighted_deg_slope
    from stints
    where deg_slope_s_per_lap is not null
    group by session_key, driver_number
),

lap_one as (
    select session_key, driver_number, position_after_lap as lap1_position, gap_to_leader_seconds as lap1_gap_s
    from positions
    where lap_number = 1
),

laps_led as (
    select session_key, driver_number, cast(count_if(is_leading) as integer) as laps_led
    from positions
    group by session_key, driver_number
),

lap_spread as (
    select
        p.session_key,
        p.driver_number,
        percentile_cont(0.75) within group (order by p.lap_duration_seconds)
            - percentile_cont(0.25) within group (order by p.lap_duration_seconds) as lap_iqr_s
    from positions as p
    where p.lap_number > 1 and not p.is_pit_out_lap and p.lap_duration_seconds is not null
    group by p.session_key, p.driver_number
),

-- One row per race with winner (w_) and runner-up (p2_) columns side by side.
pair as (
    select
        d.session_key,
        max(iff(d.finish_position = 1, d.driver_number, null)) as w_driver_number,
        max(iff(d.finish_position = 2, d.driver_number, null)) as p2_driver_number,
        max(iff(d.finish_position = 1, d.driver_full_name, null)) as w_driver,
        max(iff(d.finish_position = 2, d.driver_full_name, null)) as p2_driver,
        max(iff(d.finish_position = 1, d.team_name, null)) as w_team,
        max(iff(d.finish_position = 2, d.team_name, null)) as p2_team,
        max(iff(d.finish_position = 1, d.winning_margin_seconds, null)) as winning_margin_s,
        max(iff(d.finish_position = 1, d.avg_clean_lap_seconds, null)) as w_avg_lap,
        max(iff(d.finish_position = 2, d.avg_clean_lap_seconds, null)) as p2_avg_lap,
        least(
            max(iff(d.finish_position = 1, d.clean_lap_count, null)),
            max(iff(d.finish_position = 2, d.clean_lap_count, null))
        ) as shared_clean_laps,
        max(iff(d.finish_position = 1, d.avg_sector_1_seconds, null)) as w_s1,
        max(iff(d.finish_position = 2, d.avg_sector_1_seconds, null)) as p2_s1,
        max(iff(d.finish_position = 1, d.avg_sector_2_seconds, null)) as w_s2,
        max(iff(d.finish_position = 2, d.avg_sector_2_seconds, null)) as p2_s2,
        max(iff(d.finish_position = 1, d.avg_sector_3_seconds, null)) as w_s3,
        max(iff(d.finish_position = 2, d.avg_sector_3_seconds, null)) as p2_s3,
        max(iff(d.finish_position = 1, d.total_pit_lane_seconds, null)) as w_pit_lane,
        max(iff(d.finish_position = 2, d.total_pit_lane_seconds, null)) as p2_pit_lane,
        max(iff(d.finish_position = 1, d.service_pit_stops, null)) as w_stops,
        max(iff(d.finish_position = 2, d.service_pit_stops, null)) as p2_stops,
        max(iff(d.finish_position = 1, d.max_speed_trap_kph, null)) as w_trap,
        max(iff(d.finish_position = 2, d.max_speed_trap_kph, null)) as p2_trap,
        max(iff(d.finish_position = 1, d.tyre_strategy, null)) as w_strategy,
        max(iff(d.finish_position = 2, d.tyre_strategy, null)) as p2_strategy
    from drivers as d
    group by d.session_key
    having w_driver_number is not null and p2_driver_number is not null
),

enriched as (
    select
        pair.*,
        races.meeting_name,
        races.season_year,
        races.race_date,
        races.circuit_archetype,
        wg.grid_position as w_grid,
        p2g.grid_position as p2_grid,
        wg.qualifying_lap_seconds as w_quali_lap,
        p2g.qualifying_lap_seconds as p2_quali_lap,
        w1.lap1_position as w_lap1_pos,
        p21.lap1_position as p2_lap1_pos,
        p21.lap1_gap_s - w1.lap1_gap_s as lap1_gap_s,
        wl.laps_led as w_laps_led,
        p2l.laps_led as p2_laps_led,
        wd.deg_time_loss_s as w_deg_loss,
        p2d.deg_time_loss_s as p2_deg_loss,
        wd.weighted_deg_slope as w_deg_slope,
        p2d.weighted_deg_slope as p2_deg_slope,
        ws.lap_iqr_s as w_iqr,
        p2s.lap_iqr_s as p2_iqr
    from pair
    inner join races on pair.session_key = races.session_key
    left join grid as wg on races.meeting_key = wg.meeting_key and pair.w_driver_number = wg.driver_number
    left join grid as p2g on races.meeting_key = p2g.meeting_key and pair.p2_driver_number = p2g.driver_number
    left join lap_one as w1 on pair.session_key = w1.session_key and pair.w_driver_number = w1.driver_number
    left join lap_one as p21 on pair.session_key = p21.session_key and pair.p2_driver_number = p21.driver_number
    left join laps_led as wl on pair.session_key = wl.session_key and pair.w_driver_number = wl.driver_number
    left join laps_led as p2l on pair.session_key = p2l.session_key and pair.p2_driver_number = p2l.driver_number
    left join driver_deg as wd on pair.session_key = wd.session_key and pair.w_driver_number = wd.driver_number
    left join driver_deg as p2d on pair.session_key = p2d.session_key and pair.p2_driver_number = p2d.driver_number
    left join lap_spread as ws on pair.session_key = ws.session_key and pair.w_driver_number = ws.driver_number
    left join lap_spread as p2s on pair.session_key = p2s.session_key and pair.p2_driver_number = p2s.driver_number
),

factors as (
    -- Qualifying / grid: the starting gap is not race time, so it carries no time_gained_s.
    select session_key, 'grid' as factor_key, 'Qualifying & grid' as factor, false as is_component_of_pace,
        cast(null as double) as time_gained_s,
        coalesce(p2_grid - w_grid, 0) * 1.0 as factor_value,
        'Started P' || coalesce(to_varchar(w_grid), '?') || ' vs P2 finisher from P' || coalesce(to_varchar(p2_grid), '?')
            || iff(w_quali_lap is not null and p2_quali_lap is not null,
                   ' (qualifying lap ' || to_varchar(round(p2_quali_lap - w_quali_lap, 3)) || ' s quicker)', '') as evidence
    from enriched
    union all
    select session_key, 'start', 'Start & lap 1', false,
        cast(round(lap1_gap_s, 3) as double),
        coalesce(w_grid - w_lap1_pos, 0) * 1.0,
        'Grid P' || coalesce(to_varchar(w_grid), '?') || ' to P' || coalesce(to_varchar(w_lap1_pos), '?')
            || ' after lap 1; ' || coalesce(to_varchar(round(lap1_gap_s, 2)), '?') || ' s ahead of the eventual P2'
    from enriched
    union all
    select session_key, 'race_pace', 'Race pace (clean laps)', false,
        cast(round((p2_avg_lap - w_avg_lap) * shared_clean_laps, 2) as double),
        round(p2_avg_lap - w_avg_lap, 3),
        to_varchar(round(abs(p2_avg_lap - w_avg_lap), 3)) || ' s/lap '
            || iff(p2_avg_lap >= w_avg_lap, 'faster', 'slower') || ' over ' || to_varchar(shared_clean_laps) || ' green-flag laps'
    from enriched
    union all
    select session_key, 'pit_lane', 'Pit lane time', false,
        cast(round(p2_pit_lane - w_pit_lane, 2) as double),
        round(p2_pit_lane - w_pit_lane, 2),
        'winner ' || to_varchar(w_stops) || ' stop(s), ' || to_varchar(round(w_pit_lane, 1)) || ' s total pit-lane time vs runner-up '
            || to_varchar(p2_stops) || ' stop(s), ' || to_varchar(round(p2_pit_lane, 1)) || ' s'
    from enriched
    union all
    select session_key, 'tyre_deg', 'Tyre degradation', true,
        cast(round(p2_deg_loss - w_deg_loss, 2) as double),
        round(p2_deg_slope - w_deg_slope, 4),
        'Fuel-corrected wear (lower is better): winner ' || coalesce(to_varchar(round(w_deg_slope, 3)), '?') || ' vs runner-up '
            || coalesce(to_varchar(round(p2_deg_slope, 3)), '?') || ' s/lap (winner ' || w_strategy || ' vs runner-up ' || p2_strategy || ')'
    from enriched
    union all
    -- Sector splits are per-lap deltas only: OpenF1 sector boundaries can shift time between sectors,
    -- so race totals per sector overstate the effect (only their sum, race pace, is reliable).
    select session_key, 'sector_' || s.n, 'Sector ' || s.n, true,
        cast(null as double),
        round(s.delta, 3),
        to_varchar(round(abs(s.delta), 3)) || ' s/lap ' || iff(s.delta >= 0, 'faster', 'slower') || ' in sector ' || s.n
    from (
        select session_key, shared_clean_laps, '1' as n, p2_s1 - w_s1 as delta from enriched
        union all select session_key, shared_clean_laps, '2', p2_s2 - w_s2 from enriched
        union all select session_key, shared_clean_laps, '3', p2_s3 - w_s3 from enriched
    ) as s
    union all
    select session_key, 'top_speed', 'Top speed', true,
        cast(null as double),
        (w_trap - p2_trap) * 1.0,
        'Speed trap: winner ' || to_varchar(w_trap) || ' vs runner-up ' || to_varchar(p2_trap) || ' km/h'
    from enriched
    union all
    select session_key, 'consistency', 'Consistency', true,
        cast(null as double),
        round(p2_iqr - w_iqr, 3),
        'Lap-time spread (IQR, lower is better): winner ' || to_varchar(round(w_iqr, 3)) || ' vs runner-up ' || to_varchar(round(p2_iqr, 3)) || ' s'
    from enriched
),

final as (
    select
        f.session_key || '-' || f.factor_key as race_factor_id,
        f.session_key,
        e.meeting_name,
        e.season_year,
        e.race_date,
        e.circuit_archetype,
        e.w_driver as winner,
        e.w_team as winner_team,
        e.p2_driver as runner_up,
        e.p2_team as runner_up_team,
        e.winning_margin_s as winning_margin_seconds,
        e.w_grid as winner_grid_position,
        e.p2_grid as runner_up_grid_position,
        e.w_laps_led as winner_laps_led,
        f.factor_key,
        f.factor,
        f.is_component_of_pace,
        f.time_gained_s,
        f.factor_value,
        f.evidence,
        case
            when not f.is_component_of_pace and f.time_gained_s is not null
                then cast(rank() over (
                    partition by f.session_key, (not f.is_component_of_pace and f.time_gained_s is not null)
                    order by f.time_gained_s desc
                ) as integer)
        end as headline_rank
    from factors as f
    inner join enriched as e on f.session_key = e.session_key
)

select * from final
