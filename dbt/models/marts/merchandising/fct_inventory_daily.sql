{{
    config(
        materialized='incremental',
        incremental_strategy='delete+insert',
        unique_key='snapshot_date',
        on_schema_change='append_new_columns'
    )
}}

-- Grain: one product in one store on one day (end-of-day stock).
-- Periodic snapshot. SEMI-ADDITIVE: stock can be summed across stores and products,
-- never across days - use the period-end value or the daily average.
--
-- Incremental runs do not read int_inventory_daily_filled: carrying stock forward is a
-- window over each store x SKU's whole history, which no date filter can be pushed
-- below, so the view would compute all 3 years to keep 3 days. They run the same logic
-- (macros/inventory_daily_filled.sql) on the lookback window plus inventory_carry_days
-- of earlier reports, which is exact while no gap is that long (a test checks).
-- depends_on: {{ ref('stg_erp__stock_on_hand') }} {{ ref('dim_date') }}
{%- set fill_from -%}
    (
        select cast({{ dbt.dateadd(
            'day',
            -1 * (var('lookback_days') + var('inventory_carry_days')),
            'max(snapshot_date)'
        ) }} as date)
        from {{ this }}
    )
{%- endset %}

with

stock as (
    select * from
    {% if is_incremental() %}
            (
                {{ inventory_daily_filled(ref('stg_erp__stock_on_hand'), ref('dim_date'), fill_from) }}
            ) as filled_stock
    {% else %}
            {{ ref('int_inventory_daily_filled') }}
    {% endif %}
    where {{ incremental_lookback('snapshot_date') }}
),

stores as (
    select * from {{ ref('dim_store') }}
),

products as (
    select * from {{ ref('dim_product') }}
),

final as (
    select
        {{ dbt_utils.generate_surrogate_key(['stock.snapshot_date', 'stock.store_code', 'stock.sku']) }}
            as inventory_key,
        cast(
            extract(year from stock.snapshot_date) * 10000
            + extract(month from stock.snapshot_date) * 100
            + extract(day from stock.snapshot_date) as integer
        ) as date_key,
        stores.store_key,
        products.product_key,

        stock.snapshot_date,
        stock.store_code,
        stock.sku,

        stock.qty_on_hand,
        stock.qty_on_order,
        products.unit_cost_aed,
        {{ money('stock.qty_on_hand * products.unit_cost_aed') }} as stock_value_at_cost_aed,
        stock.qty_on_hand = 0 as is_out_of_stock,
        stock.is_imputed,
        stock.is_negative_reported,
        stock.qty_on_hand_reported
    from stock
    inner join stores
        on
            stock.store_code = stores.store_code
            and cast(stock.snapshot_date as timestamp) >= stores.valid_from
            and cast(stock.snapshot_date as timestamp) < stores.valid_to
    inner join products
        on
            stock.sku = products.sku
            and cast(stock.snapshot_date as timestamp) >= products.valid_from
            and cast(stock.snapshot_date as timestamp) < products.valid_to
)

select * from final
