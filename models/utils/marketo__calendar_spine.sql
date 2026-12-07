-- depends_on: {{ ref('stg_marketo__lead') }}

with spine as (

    {% if execute and flags.WHICH in ('run', 'build') %}
    {% set first_date_query %}
        select min(created_timestamp) as min_date from {{ ref('stg_marketo__lead') }}
    {% endset %}

    -- can set first date with var marketo__first_date;
    -- default first date is the minimum date of stg_marketo__lead
    {% set first_date_result = run_query(first_date_query).columns[0][0] %}
    {% set first_date = var('marketo__first_date', (first_date_result|string if first_date_result is not none else '2016-01-01')) %}

        {% if target.type in ('postgres', 'duckdb', 'lakecompute') %}
            {% set first_date_adjust = "cast('" ~ first_date[0:10] ~ "' as date)" %}

        {% else %}
            {% set first_date_adjust = "'" ~ first_date[0:10] ~ "'" %}

        {% endif %}

    {% else %} {% set first_date_adjust = "cast('2016-01-01' as date)" %}
    
    {% endif %}

{{
    dbt_utils.date_spine(
        datepart = "day", 
        start_date = first_date_adjust,
        end_date = dbt.dateadd("week", 1, "current_date")
    )   
}}

), recast as (
    select cast(date_day as date) as date_day
    from spine
)

select *
from recast
