-- OpenF1 publishes starting grids per meeting, keyed by the qualifying session that set them. Sprint weekends
-- have two (sprint qualifying, then qualifying); the Grand Prix grid comes from the later session.
with source as (
    select * from {{ source('openf1', 'starting_grid') }}
),

race_grid_session as (
    select meeting_key, max(session_key) as grid_session_key
    from source
    group by meeting_key
),

renamed as (
    select
        cast(s.meeting_key as varchar) || '-' || cast(s.driver_number as varchar) as grid_id,
        cast(s.meeting_key as bigint) as meeting_key,
        cast(s.session_key as bigint) as grid_session_key,
        cast(s.driver_number as integer) as driver_number,
        cast(s.position as integer) as grid_position,
        cast(s.lap_duration as double) as qualifying_lap_seconds,
        s._ingested_at
    from source as s
    inner join race_grid_session as g
        on s.meeting_key = g.meeting_key
        and s.session_key = g.grid_session_key
)

select * from renamed
