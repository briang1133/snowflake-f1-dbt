{{
    config(
        materialized='table',
    )
}}

with days as (
    -- 2023-01-01 through 2027-12-31 (1826 days)
    select
        dateadd(day, row_number() over (order by seq4()) - 1, date '2023-01-01') as date_day
    from table(generator(rowcount => 1826))
)

select date_day from days
