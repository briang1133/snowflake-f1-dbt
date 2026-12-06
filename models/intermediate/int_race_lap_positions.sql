{{
    config(
        materialized='table',
    )
}}

-- Running order and gap to the leader at the end of every lap, from line-crossing timestamps.
-- A lap ends when the next one starts; the final lap ends at start + duration. Using timestamps rather
-- than summed lap times keeps the order correct when OpenF1 is missing a lap duration (common on lap 1).

with laps as (
    select * from {{ ref('stg_openf1__laps') }}
    where lap_started_at is not null
),

grid as (
    select * from {{ ref('stg_openf1__starting_grid') }}
),

drivers as (
    select * from {{ ref('stg_openf1__drivers') }}
),

lap_ends as (
    select
        session_key,
        meeting_key,
        driver_number,
        lap_number,
        lap_duration_seconds,
        is_pit_out_lap,
        coalesce(
            lead(lap_started_at) over (partition by session_key, driver_number order by lap_number),
            dateadd('millisecond', cast(lap_duration_seconds * 1000 as integer), lap_started_at)
        ) as lap_completed_at
    from laps
),

ordered as (
    select
        *,
        cast(row_number() over (
            partition by session_key, lap_number
            order by lap_completed_at, driver_number
        ) as integer) as position_after_lap,
        min(lap_completed_at) over (partition by session_key, lap_number) as leader_completed_at
    from lap_ends
    where lap_completed_at is not null
),

final as (
    select
        cast(ordered.session_key as varchar) || '-' || cast(ordered.driver_number as varchar)
            || '-' || cast(ordered.lap_number as varchar) as lap_position_id,
        ordered.session_key,
        ordered.meeting_key,
        ordered.driver_number,
        drivers.driver_acronym,
        drivers.team_name,
        ordered.lap_number,
        ordered.position_after_lap,
        grid.grid_position,
        cast(round(
            datediff('millisecond', ordered.leader_completed_at, ordered.lap_completed_at) / 1000.0, 3
        ) as double) as gap_to_leader_seconds,
        ordered.position_after_lap = 1 as is_leading,
        ordered.lap_duration_seconds,
        ordered.is_pit_out_lap
    from ordered
    inner join drivers
        on ordered.session_key = drivers.session_key
        and ordered.driver_number = drivers.driver_number
    left join grid
        on ordered.meeting_key = grid.meeting_key
        and ordered.driver_number = grid.driver_number
)

select * from final
