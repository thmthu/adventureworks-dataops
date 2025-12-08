{{
  config(
    materialized='table',
    tags=['silver', 'product']
  )
}}

with products as (
    select * from {{ ref('stg_products') }}
),

order_details as (
    select * from {{ ref('stg_sales_order_details') }}
),

orders as (
    select * from {{ ref('stg_sales_orders') }}
),

-- Calculate product sales metrics
product_sales_metrics as (
    select
        od.product_id,
        count(distinct od.sales_order_id) as total_orders,
        count(distinct o.customer_id) as unique_customers,
        sum(od.order_quantity) as total_quantity_sold,
        sum(od.line_total) as total_revenue,
        sum(od.unit_price * od.order_quantity * od.unit_price_discount) as total_discount_given,
        avg(od.unit_price) as avg_selling_price,
        avg(od.unit_price_discount) as avg_discount_rate,
        min(o.order_date) as first_sale_date,
        max(o.order_date) as last_sale_date,
        count(distinct extract(year from o.order_date)) as years_sold,
        count(distinct extract(month from o.order_date)) as months_sold
    from order_details od
    inner join orders o on od.sales_order_id = o.sales_order_id
    where o.order_status not in ('Cancelled', 'Rejected')
    group by od.product_id
),

-- Calculate time-based metrics
recent_performance as (
    select
        od.product_id,
        sum(case when o.order_date >= dateadd(month, -3, current_date) 
                 then od.line_total else 0 end) as revenue_last_3m,
        sum(case when o.order_date >= dateadd(month, -6, current_date) 
                 then od.line_total else 0 end) as revenue_last_6m,
        sum(case when o.order_date >= dateadd(month, -12, current_date) 
                 then od.line_total else 0 end) as revenue_last_12m,
        sum(case when o.order_date >= dateadd(month, -3, current_date) 
                 then od.order_quantity else 0 end) as quantity_last_3m,
        sum(case when o.order_date >= dateadd(month, -6, current_date) 
                 then od.order_quantity else 0 end) as quantity_last_6m,
        sum(case when o.order_date >= dateadd(month, -12, current_date) 
                 then od.order_quantity else 0 end) as quantity_last_12m
    from order_details od
    inner join orders o on od.sales_order_id = o.sales_order_id
    where o.order_status not in ('Cancelled', 'Rejected')
    group by od.product_id
),

-- Combine all metrics
product_performance as (
    select
        -- Product identification
        p.product_id,
        p.product_name,
        p.product_number,
        p.category_name,
        p.subcategory_name,
        
        -- Product attributes
        p.color,
        p.size,
        p.product_status,
        p.price_tier,
        p.is_manufactured,
        p.is_finished_good,
        
        -- Pricing information
        p.standard_cost,
        p.list_price,
        p.profit_margin_pct,
        
        -- Sales performance metrics
        coalesce(psm.total_orders, 0) as total_orders,
        coalesce(psm.unique_customers, 0) as unique_customers,
        coalesce(psm.total_quantity_sold, 0) as total_quantity_sold,
        coalesce(psm.total_revenue, 0) as total_revenue,
        coalesce(psm.total_discount_given, 0) as total_discount_given,
        coalesce(psm.avg_selling_price, 0) as avg_selling_price,
        coalesce(psm.avg_discount_rate, 0) as avg_discount_rate,
        psm.first_sale_date,
        psm.last_sale_date,
        psm.years_sold,
        psm.months_sold,
        
        -- Recent performance
        coalesce(rp.revenue_last_3m, 0) as revenue_last_3m,
        coalesce(rp.revenue_last_6m, 0) as revenue_last_6m,
        coalesce(rp.revenue_last_12m, 0) as revenue_last_12m,
        coalesce(rp.quantity_last_3m, 0) as quantity_last_3m,
        coalesce(rp.quantity_last_6m, 0) as quantity_last_6m,
        coalesce(rp.quantity_last_12m, 0) as quantity_last_12m,
        
        -- Calculated KPIs
        cast(
            coalesce(psm.total_revenue, 0) / nullif(psm.total_orders, 0) 
            as decimal(19,4)
        ) as revenue_per_order,
        
        cast(
            coalesce(psm.total_revenue, 0) / nullif(psm.total_quantity_sold, 0) 
            as decimal(19,4)
        ) as revenue_per_unit,
        
        cast(
            (coalesce(psm.avg_selling_price, 0) - p.standard_cost) * psm.total_quantity_sold 
            as decimal(19,4)
        ) as total_profit,
        
        cast(
            coalesce(psm.total_discount_given, 0) / nullif(psm.total_revenue, 0) 
            as decimal(10,4)
        ) as discount_rate,
        
        case 
            when psm.last_sale_date is not null 
            then datediff(day, psm.last_sale_date, current_date)
            else null 
        end as days_since_last_sale,
        
        -- Performance classification
        case 
            when psm.total_revenue is null or psm.total_revenue = 0 then 'No Sales'
            when rp.revenue_last_3m > 0 then 'Active'
            when rp.revenue_last_6m > 0 then 'Slowing'
            when rp.revenue_last_12m > 0 then 'Stale'
            else 'Inactive'
        end as sales_velocity,
        
        case 
            when psm.total_revenue >= 100000 then 'Top Performer'
            when psm.total_revenue >= 50000 then 'Strong Performer'
            when psm.total_revenue >= 10000 then 'Average Performer'
            when psm.total_revenue > 0 then 'Low Performer'
            else 'No Sales'
        end as performance_tier,
        
        -- Inventory/product lifecycle flags
        case when p.product_status = 'Active' and psm.total_revenue > 0 then 1 else 0 end as is_active_seller,
        case when p.product_status = 'Discontinued' then 1 else 0 end as is_discontinued,
        case when rp.revenue_last_12m > 0 then 1 else 0 end as sold_in_last_year,
        case when p.selling_below_cost = 1 then 1 else 0 end as selling_below_cost,
        
        -- Metadata
        p.modified_date

    from products p
    left join product_sales_metrics psm on p.product_id = psm.product_id
    left join recent_performance rp on p.product_id = rp.product_id
)

select * from product_performance