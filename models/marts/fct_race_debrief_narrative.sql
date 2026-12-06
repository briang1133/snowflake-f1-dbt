{{
    config(
        materialized='incremental',
        unique_key='session_key',
        on_schema_change='append_new_columns',
    )
}}

-- AI-written technical debrief per race. Incremental: AI_COMPLETE runs only for races not yet narrated,
-- so a weekly build makes one call per newly ingested race. Run with --full-refresh to rewrite them all.

with factors as (
    select * from {{ ref('fct_race_win_factors') }}
    {% if is_incremental() %}
    where session_key not in (select session_key from {{ this }})
    {% endif %}
),

race_facts as (
    select
        session_key,
        any_value(meeting_name) as meeting_name,
        any_value(season_year) as season_year,
        any_value(race_date) as race_date,
        any_value(winner) as winner,
        any_value(winner_team) as winner_team,
        any_value(runner_up) as runner_up,
        any_value(runner_up_team) as runner_up_team,
        any_value(winning_margin_seconds) as winning_margin_seconds,
        listagg(
            '- ' || factor
                || coalesce(' [rank ' || to_varchar(headline_rank) || ']', iff(is_component_of_pace, ' [pace component]', ''))
                || coalesce(': time gained ' || to_varchar(time_gained_s) || ' s', '')
                || '; ' || coalesce(evidence, 'no data'),
            '\n'
        ) within group (order by headline_rank nulls last, factor_key) as factor_lines
    from factors
    group by session_key
),

final as (
    select
        session_key,
        meeting_name,
        season_year,
        race_date,
        winner,
        winner_team,
        trim(ai_complete(
            'claude-sonnet-4-5',
            'You are a Formula 1 race engineer writing a technical post-race debrief for team principals. '
            || 'Using only the data below, explain why ' || winner || ' (' || winner_team || ') won the '
            || to_varchar(season_year) || ' ' || meeting_name || ' ahead of ' || runner_up || ' (' || runner_up_team
            || ') by ' || coalesce(to_varchar(winning_margin_seconds) || ' s', 'an unknown margin') || '.\n\n'
            || 'Factors (winner vs runner-up; positive time gained favours the winner; ranked factors are the headline '
            || 'reasons, pace components explain race pace and must not be added to it):\n' || factor_lines || '\n\n'
            || 'Write markdown: a one-sentence verdict in bold, then a "Top reasons" numbered list of the 3 most decisive '
            || 'factors with the numbers that prove each, then one short paragraph on where the runner-up was stronger. '
            || 'Use seconds to 2-3 decimals. Sector deltas are per lap and can trade off against each other; never '
            || 'convert them into race totals. Pit lane time is total time in the pit lane, not stationary stop time. '
            || 'Do not invent data that is not listed. Under 220 words.'
        )) as debrief_markdown,
        current_timestamp() as generated_at
    from race_facts
)

select * from final
