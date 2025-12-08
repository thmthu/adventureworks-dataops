{{
  config(
    materialized='table',
    tags=['silver', 'sales']
  )
}}

with orders as (
    select * from {{ ref('stg_sales_orders') }}
),

order_details as (
    select * from {{ ref('stg_sales_order_details') }}
),

products as (
    select * from {{ ref('stg_products') }}
),

customers as (
    select * from {{ ref('stg_customers') }}
),

-- Aggregate order line items
order_aggregates as (
    select
        od.sales_order_id,
        count(distinct od.product_id) as unique_product_count,
        count(*) as total_line_items,
        sum(od.order_quantity) as total_units_ordered,
        sum(od.line_total) as calculated_subtotal,
        avg(od.unit_price) as avg_unit_price,
        max(od.unit_price) as max_unit_price,
        min(od.unit_price) as min_unit_price,
        sum(od.unit_price * od.order_quantity * od.unit_price_discount) as total_discount_amount,
        avg(od.unit_price_discount) as avg_discount_rate,
        sum(case when od.unit_price_discount > 0 then 1 else 0 end) as discounted_line_items
    from order_details od
    group by od.sales_order_id
),

-- Enrich with product category information
order_product_mix as (
    select
        od.sales_order_id,
        count(distinct p.category_name) as unique_categories,
        count(distinct p.subcategory_name) as unique_subcategories,
        string_agg(distinct p.category_name, ', ') as categories_purchased,
        max(case when p.category_name = 'Bikes' then 1 else 0 end) as contains_bikes,
        max(case when p.category_name = 'Components' then 1 else 0 end) as contains_components,
        max(case when p.category_name = 'Clothing' then 1 else 0 end) as contains_clothing,
        max(case when p.category_name = 'Accessories' then 1 else 0 end) as contains_accessories
    from order_details od
    inner join products p on od.product_id = p.product_id
    group by od.sales_order_id
),

-- Final enriched order facts
enriched_orders as (
    select
        -- Order identifiers
        o.sales_order_id,
        o.purchase_order_number,
        o.account_number,
        
        -- Customer information
        o.customer_id,
        c.full_name as customer_name,
        c.customer_type,
        c.person_type_description,
        
        -- Date dimensions
        o.order_date,
        o.due_date,
        o.ship_date,
        extract(year from o.order_date) as order_year,
        extract(quarter from o.order_date) as order_quarter,
        extract(month from o.order_date) as order_month,
        extract(day from o.order_date) as order_day,
        to_char(o.order_date, 'Day') as order_day_of_week,
        
        -- Order status and delivery
        o.order_status,
        o.delivery_status,
        case 
            when o.ship_date is not null 
            then datediff(day, o.order_date, o.ship_date)
            else null 
        end as days_to_ship,
        case 
            when o.ship_date is not null and o.due_date is not null
            then datediff(day, o.due_date, o.ship_date)
            else null 
        end as days_late_or_early,
        
        -- Financial metrics from order header
        o.subtotal_amount,
        o.tax_amount,
        o.freight_amount,
        o.total_due_amount,
        
        -- Product mix metrics
        oa.unique_product_count,
        oa.total_line_items,
        oa.total_units_ordered,
        oa.calculated_subtotal,
        oa.avg_unit_price,
        oa.max_unit_price,
        oa.min_unit_price,
        oa.total_discount_amount,
        oa.avg_discount_rate,
        oa.discounted_line_items,
        
        -- Category mix
        opm.unique_categories,
        opm.unique_subcategories,
        opm.categories_purchased,
        opm.contains_bikes,
        opm.contains_components,
        opm.contains_clothing,
        opm.contains_accessories,
        
        -- Calculated KPIs
        cast(o.total_due_amount / nullif(oa.total_units_ordered, 0) as decimal(19,4)) as revenue_per_unit,
        cast(oa.total_discount_amount / nullif(o.subtotal_amount, 0) as decimal(10,4)) as discount_rate,
        cast(o.tax_amount / nullif(o.subtotal_amount, 0) as decimal(10,4)) as tax_rate,
        cast(o.freight_amount / nullif(o.subtotal_amount, 0) as decimal(10,4)) as freight_rate,
        
        -- Order classification
        case 
            when o.total_due_amount < 500 then 'Small'
            when o.total_due_amount >= 500 and o.total_due_amount < 2000 then 'Medium'
            when o.total_due_amount >= 2000 and o.total_due_amount < 10000 then 'Large'
            when o.total_due_amount >= 10000 then 'Enterprise'
            else 'Unknown'
        end as order_size_category,
        
        case 
            when o.is_online_order = 1 then 'Online'
            else 'In-Store'
        end as order_channel,
        
        -- Flags
        o.is_online_order,
        case when oa.discounted_line_items > 0 then 1 else 0 end as has_discounts,
        case when o.sales_person_id is not null then 1 else 0 end as has_sales_person,
        
        -- Metadata
        o.modified_date

    from orders o
    left join order_aggregates oa on o.sales_order_id = oa.sales_order_id
    left join order_product_mix opm on o.sales_order_id = opm.sales_order_id
    left join customers c on o.customer_id = c.customer_id
    
    where o.order_status not in ('Cancelled', 'Rejected')
)

select * from enriched_orders