{{
    config(
        materialized='table' if target.type == 'lakecompute' else 'incremental',
        partition_by = {'field': 'date_day', 'data_type': 'date'} if target.type not in ('spark', 'databricks', 'duckdb') else ['date_day'],
        unique_key='lead_day_id',
        incremental_strategy='merge' if target.type not in ['postgres', 'redshift'] else 'delete+insert',
        file_format='delta'
        ) 
}}

{% if execute and flags.WHICH in ('run', 'build') -%}
    {% set results = run_query('select distinct rest_name_xf from ' ~ ref('stg_marketo__lead_describe')) %}
    {% set results_list = results.columns[0].values() %}
{% else -%}
    {% set results_list = [] %}
{% endif -%}

with change_data as (

    select *
    from {{ ref('stg_marketo__activity_change_data_value') }}
    {% if is_incremental() %}
    where cast({{ dbt.dateadd('day', -1, 'activity_timestamp') }} as date) >= (select max(date_day) from {{ this }})
    {% endif %}

), lead_describe as (

    select *
    from {{ ref('stg_marketo__lead_describe') }}

), joined as (

    -- Join the column names from the describe table onto the change data table

    select 
        change_data.*,
        lead_describe.rest_name_xf as primary_attribute_column
    from change_data
    left join lead_describe
        on change_data.source_relation = lead_describe.source_relation
        and change_data.primary_attribute_value_id = lead_describe.lead_describe_id

), event_order as (

    select 
        *,
        row_number() over (
            partition by cast(activity_timestamp as date), lead_id, primary_attribute_value_id {{ fivetran_utils.partition_by_source_relation(package_name='marketo') }}
            order by activity_timestamp asc, activity_id desc -- In the case that events come in the exact same time, we will rely on the activity_id to prove the order
            ) as row_num
    from joined

), filtered as (

    -- Find the first event that occurs on each day for each lead

    select *
    from event_order
    where row_num = 1

), pivots as (

    -- For each column that is in both the lead_history_columns variable and the restname of the lead_describe table,
    -- pivot out the value into it's own column. This will feed the daily slowly changing dimension model.

    select
        source_relation,
        lead_id,
        cast({{ dbt.dateadd('day', -1, 'activity_timestamp') }} as date) as date_day

        {% for col in results_list if col|lower|replace("__c","_c") in var('lead_history_columns') %}
        {% set col_xf = col|lower|replace("__c","_c") %}
        , min(case when lower(primary_attribute_column) = '{{ col|lower }}' then old_value end) as {{ col_xf }}
        {% endfor %}

    from filtered
    where cast(activity_timestamp as date) < current_date
    group by 1,2,3

), surrogate_key as (

    select 
        *,
        {{ dbt_utils.generate_surrogate_key(['source_relation','lead_id','date_day'])}} as lead_day_id
    from pivots

)

select *
from surrogate_key