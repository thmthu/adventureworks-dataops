{{
  config(
    materialized='table',
    tags=['gold', 'mart', 'sales']
  )
}}

with order_facts as (
    select * from {{ ref('int_order_facts') }}
),

-- Daily sales aggregation
daily_sales as (
    select
        order_date,
        order_year,
        order_quarter,
        order_month,
        order_day_of_week,
        
        -- Order metrics
        count(distinct sales_order_id) as total_orders,
        count(distinct customer_id) as unique_customers,
        sum(total_line_items) as total_line_items,
        sum(total_units_ordered) as total_units_sold,
        
        -- Revenue metrics
        sum(subtotal_amount) as gross_revenue,
        sum(total_discount_amount) as total_discounts,
        sum(subtotal_amount - total_discount_amount) as net_revenue,
        sum(tax_amount) as total_tax,
        sum(freight_amount) as total_freight,
        sum(total_due_amount) as total_revenue,
        
        -- Average metrics
        avg(subtotal_amount) as avg_order_value,
        avg(total_units_ordered) as avg_units_per_order,
        avg(unique_product_count) as avg_products_per_order,
        avg(days_to_ship) as avg_days_to_ship,
        
        -- Channel breakdown
        sum(case when order_channel = 'Online' then 1 else 0 end) as online_orders,
        sum(case when order_channel = 'In-Store' then 1 else 0 end) as instore_orders,
        sum(case when order_channel = 'Online' then total_due_amount else 0 end) as online_revenue,
        sum(case when order_channel = 'In-Store' then total_due_amount else 0 end) as instore_revenue,
        
        -- Order size distribution
        sum(case when order_size_category = 'Small' then 1 else 0 end) as small_orders,
        sum(case when order_size_category = 'Medium' then 1 else 0 end) as medium_orders,
        sum(case when order_size_category = 'Large' then 1 else 0 end) as large_orders,
        sum(case when order_size_category = 'Enterprise' then 1 else 0 end) as enterprise_orders,
        
        -- Product category breakdown
        sum(case when contains_bikes = 1 then total_due_amount else 0 end) as bikes_revenue,
        sum(case when contains_components = 1 then total_due_amount else 0 end) as components_revenue,
        sum(case when contains_clothing = 1 then total_due_amount else 0 end) as clothing_revenue,
        sum(case when contains_accessories = 1 then total_due_amount else 0 end) as accessories_revenue,
        
        -- Delivery performance
        sum(case when delivery_status = 'On Time' then 1 else 0 end) as ontime_deliveries,
        sum(case when delivery_status = 'Late' then 1 else 0 end) as late_deliveries,
        avg(case when days_late_or_early is not null then days_late_or_early else null end) as avg_days_variance,
        
        -- Discount metrics
        sum(case when has_discounts = 1 then 1 else 0 end) as orders_with_discounts,
        avg(discount_rate) as avg_discount_rate
        
    from order_facts
    group by 
        order_date,
        order_year,
        order_quarter,
        order_month,
        order_day_of_week
),

-- Add calculated KPIs and period comparisons
enriched_daily_sales as (
    select
        *,
        
        -- Conversion and efficiency metrics
        cast(total_revenue / nullif(total_orders, 0) as decimal(19,4)) as revenue_per_order,
        cast(total_revenue / nullif(unique_customers, 0) as decimal(19,4)) as revenue_per_customer,
        cast(total_units_sold / nullif(total_orders, 0) as decimal(19,4)) as units_per_order,
        cast(total_discounts / nullif(gross_revenue, 0) * 100 as decimal(10,2)) as discount_rate_pct,
        cast(online_revenue / nullif(total_revenue, 0) * 100 as decimal(10,2)) as online_revenue_pct,
        cast(ontime_deliveries / nullif((ontime_deliveries + late_deliveries), 0) * 100 as decimal(10,2)) as ontime_delivery_rate,
        
        -- Running totals (window functions)
        sum(total_revenue) over (
            partition by order_year, order_month 
            order by order_date 
            rows between unbounded preceding and current row
        ) as mtd_revenue,
        
        sum(total_revenue) over (
            partition by order_year, order_quarter 
            order by order_date 
            rows between unbounded preceding and current row
        ) as qtd_revenue,
        
        sum(total_revenue) over (
            partition by order_year 
            order by order_date 
            rows between unbounded preceding and current row
        ) as ytd_revenue,
        
        -- Moving averages
        avg(total_revenue) over (
            order by order_date 
            rows between 6 preceding and current row
        ) as revenue_7day_ma,
        
        avg(total_revenue) over (
            order by order_date 
            rows between 29 preceding and current row
        ) as revenue_30day_ma,
        
        -- Prior period comparison
        lag(total_revenue, 1) over (order by order_date) as prior_day_revenue,
        lag(total_revenue, 7) over (order by order_date) as prior_week_revenue,
        
        -- Growth rates
        cast(
            (total_revenue - lag(total_revenue, 1) over (order by order_date)) / 
            nullif(lag(total_revenue, 1) over (order by order_date), 0) * 100 
            as decimal(10,2)
        ) as day_over_day_growth_pct,
        
        cast(
            (total_revenue - lag(total_revenue, 7) over (order by order_date)) / 
            nullif(lag(total_revenue, 7) over (order by order_date), 0) * 100 
            as decimal(10,2)
        ) as week_over_week_growth_pct

    from daily_sales
)

select * from enriched_daily_sales
order by order_date desc