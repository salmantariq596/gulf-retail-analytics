-- A complete daily stock series per store x SKU over the whole history: missing ERP
-- days carried forward and flagged, negative stock floored at zero. The logic lives in
-- macros/inventory_daily_filled.sql, shared with fct_inventory_daily's incremental runs.
{{ inventory_daily_filled(ref('stg_erp__stock_on_hand'), ref('dim_date')) }}
