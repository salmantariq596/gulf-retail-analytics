-- fct_inventory_daily's incremental runs fill stock gaps from only the last
-- `inventory_carry_days` (+ lookback) days of ERP reports (macros/inventory_daily_filled.sql).
-- That is exact only while no store x SKU goes that many days without a report. Missing
-- ERP files are single days today; a longer outage must fail the build, and needs a
-- `dbt build --full-refresh -s fct_inventory_daily` (or a larger var) once it is back.
with

stock as (
    select * from {{ ref('stg_erp__stock_on_hand') }}
),

gaps as (
    select
        store_code,
        sku,
        snapshot_date,
        {{ dbt.datediff(
            'lag(snapshot_date) over (partition by store_code, sku order by snapshot_date)',
            'snapshot_date',
            'day'
        ) }} - 1 as missing_days
    from stock
)

select *
from gaps
where missing_days >= {{ var('inventory_carry_days') }}
