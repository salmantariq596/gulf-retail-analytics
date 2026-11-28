{#
    A complete daily stock series per store x SKU. About 1% of daily ERP files never
    arrive: on those days the last known stock is carried forward and flagged
    (is_imputed). Negative stock from ERP sync errors is floored at zero and flagged.

    Used by int_inventory_daily_filled (whole history) and by fct_inventory_daily on
    incremental runs with `from_date`: only stock reported on or after that date is read.
    That is exact for every day at least `inventory_carry_days` after `from_date`, as long
    as no store x SKU goes that long without a report;
    tests/assert_stock_gaps_within_carry_window.sql checks this.

    CTE names are prefixed `fill_`: the caller may nest this inside its own CTEs, and
    Snowflake reads an inner CTE named like an outer one as an invalid recursive CTE.
#}
{% macro inventory_daily_filled(stock_relation, calendar_relation, from_date=none) %}
{%- set fill_window = 'partition by store_code, sku order by snapshot_date
    rows between unbounded preceding and current row' %}

with

fill_reports as (
    select * from {{ stock_relation }}
    where {% if from_date is not none %}snapshot_date >= {{ from_date }}{% else %}1 = 1{% endif %}
),

fill_calendar as (
    select date_day from {{ calendar_relation }}
),

fill_pairs as (
    select
        store_code,
        sku,
        min(snapshot_date) as first_seen_on,
        max(snapshot_date) as last_seen_on
    from fill_reports
    group by store_code, sku
),

fill_grid as (
    select
        fill_pairs.store_code,
        fill_pairs.sku,
        fill_calendar.date_day as snapshot_date
    from fill_pairs
    inner join fill_calendar
        on fill_calendar.date_day between fill_pairs.first_seen_on and fill_pairs.last_seen_on
),

fill_joined as (
    select
        fill_grid.store_code,
        fill_grid.sku,
        fill_grid.snapshot_date,
        fill_reports.qty_on_hand,
        fill_reports.qty_on_order,
        fill_reports.snapshot_date is null as is_imputed
    from fill_grid
    left join fill_reports
        on
            fill_grid.store_code = fill_reports.store_code
            and fill_grid.sku = fill_reports.sku
            and fill_grid.snapshot_date = fill_reports.snapshot_date
),

fill_carried as (
    select
        store_code,
        sku,
        snapshot_date,
        is_imputed,
        {{ last_value_ignore_nulls('qty_on_hand', fill_window) }} as qty_on_hand_reported,
        {{ last_value_ignore_nulls('qty_on_order', fill_window) }} as qty_on_order
    from fill_joined
)

select
    store_code,
    sku,
    snapshot_date,
    is_imputed,
    qty_on_hand_reported,
    qty_on_hand_reported < 0 as is_negative_reported,
    greatest(qty_on_hand_reported, 0) as qty_on_hand,
    qty_on_order
from fill_carried
{% endmacro %}
