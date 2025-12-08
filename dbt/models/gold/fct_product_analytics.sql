{{
  config(
    materialized='table',
    tags=['gold', 'mart', 'product']
  )
}}

with product_performance as (
    select * from {{ ref('int_product_performance') }}
),

-- Calculate category-level benchmarks
category_benchmarks as (
    select
        category_name,
        avg(total_revenue) as category_avg_revenue,
        avg(total_quantity_sold) as category_avg_quantity,
        avg(profit_margin_pct) as category_avg_margin,
        percentile_cont(0.5) within group (order by total_revenue) as category_median_revenue,
        percentile_cont(0.75) within group (order by total_revenue) as category_75th_revenue,
        percentile_cont(0.90) within group (order by total_revenue) as category_90th_revenue
    from product_performance
    where total_revenue > 0
    group by category_name
),

-- Calculate product rankings
product_rankings as (
    select
        product_id,
        row_number() over (order by total_revenue desc) as revenue_rank_overall,
        row_number() over (order by total_quantity_sold desc) as quantity_rank_overall,
        row_number() over (order by total_profit desc) as profit_rank_overall,
        row_number() over (partition by category_name order by total_revenue desc) as revenue_rank_category,
        row_number() over (partition by category_name order by total_quantity_sold desc) as quantity_rank_category,
        
        -- Calculate percentile ranks
        percent_rank() over (order by total_revenue) as revenue_percentile,
        percent_rank() over (order by total_quantity_sold) as quantity_percentile,
        percent_rank() over (order by total_profit) as profit_percentile
    from product_performance
    where total_revenue > 0
),

-- Build comprehensive product analytics
product_analytics as (
    select
        -- Product identification
        pp.product_id,
        pp.product_name,
        pp.product_number,
        pp.category_name,
        pp.subcategory_name,
        pp.color,
        pp.size,
        pp.price_tier,
        
        -- Product status and flags
        pp.product_status,
        pp.sales_velocity,
        pp.performance_tier,
        pp.is_active_seller,
        pp.is_discontinued,
        pp.sold_in_last_year,
        pp.selling_below_cost,
        
        -- Pricing and profitability
        pp.standard_cost,
        pp.list_price,
        pp.avg_selling_price,
        pp.profit_margin_pct,
        cast((pp.avg_selling_price - pp.standard_cost) as decimal(19,4)) as unit_profit,
        
        -- Sales performance metrics
        pp.total_orders,
        pp.unique_customers,
        pp.total_quantity_sold,
        pp.total_revenue,
        pp.total_profit,
        pp.total_discount_given,
        pp.avg_discount_rate,
        
        -- Time-based metrics
        pp.first_sale_date,
        pp.last_sale_date,
        pp.days_since_last_sale,
        pp.years_sold,
        pp.months_sold,
        
        -- Recent performance
        pp.revenue_last_3m,
        pp.revenue_last_6m,
        pp.revenue_last_12m,
        pp.quantity_last_3m,
        pp.quantity_last_6m,
        pp.quantity_last_12m,
        
        -- Calculated KPIs
        pp.revenue_per_order,
        pp.revenue_per_unit,
        pp.discount_rate,
        cast(pp.total_profit / nullif(pp.total_revenue, 0) * 100 as decimal(10,2)) as profit_margin_realized_pct,
        cast(pp.unique_customers / nullif(pp.total_orders, 0) as decimal(10,4)) as customer_repeat_rate,
        
        -- Rankings
        pr.revenue_rank_overall,
        pr.quantity_rank_overall,
        pr.profit_rank_overall,
        pr.revenue_rank_category,
        pr.quantity_rank_category,
        pr.revenue_percentile,
        pr.quantity_percentile,
        pr.profit_percentile,
        
        -- Category benchmarks
        cb.category_avg_revenue,
        cb.category_avg_quantity,
        cb.category_avg_margin,
        cb.category_median_revenue,
        
        -- Performance vs category
        cast(
            (pp.total_revenue - cb.category_avg_revenue) / nullif(cb.category_avg_revenue, 0) * 100 
            as decimal(10,2)
        ) as revenue_vs_category_avg_pct,
        
        cast(
            (pp.profit_margin_pct - cb.category_avg_margin) / nullif(cb.category_avg_margin, 0) * 100 
            as decimal(10,2)
        ) as margin_vs_category_avg_pct,
        
        -- Growth and trend indicators
        cast(
            (pp.revenue_last_3m - (pp.revenue_last_6m - pp.revenue_last_3m)) / 
            nullif((pp.revenue_last_6m - pp.revenue_last_3m), 0) * 100 
            as decimal(10,2)
        ) as revenue_growth_3m_pct,
        
        case 
            when pp.revenue_last_3m > pp.revenue_last_6m - pp.revenue_last_3m then 'Growing'
            when pp.revenue_last_3m < pp.revenue_last_6m - pp.revenue_last_3m then 'Declining'
            else 'Stable'
        end as revenue_trend,
        
        -- Business insights
        case 
            when pp.total_revenue > cb.category_90th_revenue then 'Star'
            when pp.total_revenue > cb.category_75th_revenue then 'High Performer'
            when pp.total_revenue > cb.category_median_revenue then 'Average'
            when pp.total_revenue > 0 then 'Low Performer'
            else 'No Sales'
        end as product_tier,
        
        case 
            when pp.days_since_last_sale is null then null
            when pp.days_since_last_sale <= 30 then 'Hot'
            when pp.days_since_last_sale <= 90 then 'Warm'
            when pp.days_since_last_sale <= 180 then 'Cool'
            else 'Cold'
        end as product_temperature,
        
        case 
            when pp.product_status = 'Active' and pp.days_since_last_sale > 180 then 'Review for Discontinuation'
            when pp.selling_below_cost = 1 and pp.sold_in_last_year = 1 then 'Pricing Issue'
            when pp.avg_discount_rate > 0.25 and pp.profit_margin_pct < 20 then 'Margin Risk'
            when pp.revenue_last_3m = 0 and pp.product_status = 'Active' then 'No Recent Sales'
            when pr.revenue_percentile >= 0.90 then 'Top Performer'
            else 'Normal'
        end as business_flag,
        
        -- Metadata
        pp.modified_date,
        current_timestamp as last_updated

    from product_performance pp
    left join product_rankings pr on pp.product_id = pr.product_id
    left join category_benchmarks cb on pp.category_name = cb.category_name
)

select * from product_analytics
order by total_revenue desc