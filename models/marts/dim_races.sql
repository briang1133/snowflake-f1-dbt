-- One row per Grand Prix (race session). Shared race/circuit dimension for the semantic view,
-- so season, Grand Prix, and circuit-archetype slicing behaves the same across every fact table.
with sessions as (
    select * from {{ ref('stg_openf1__sessions') }}
),

meetings as (
    select * from {{ ref('stg_openf1__meetings') }}
),

circuit_profiles as (
    select * from {{ ref('circuit_profiles') }}
)

select
    sessions.session_key,
    sessions.meeting_key,
    meetings.meeting_name,
    sessions.circuit_short_name,
    sessions.country_name,
    sessions.location,
    sessions.season_year,
    sessions.session_date as race_date,
    coalesce(circuit_profiles.circuit_archetype, 'unknown') as circuit_archetype,
    circuit_profiles.downforce_level,
    circuit_profiles.tyre_deg_severity,
    circuit_profiles.overtaking_difficulty
from sessions
inner join meetings
    on sessions.meeting_key = meetings.meeting_key
left join circuit_profiles
    on sessions.circuit_short_name = circuit_profiles.circuit_short_name
