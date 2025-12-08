{{
  config(
    materialized='view',
    tags=['bronze', 'product']
  )
}}

with product_source as (
    select * from {{ source('adventureworks_production', 'Product') }}
),

subcategory_source as (
    select * from {{ source('adventureworks_production', 'ProductSubcategory') }}
),

category_source as (
    select * from {{ source('adventureworks_production', 'ProductCategory') }}
),

cleaned as (
    select
        -- Primary key
        p.ProductID as product_id,
        
        -- Product identification
        trim(p.Name) as product_name,
        trim(p.ProductNumber) as product_number,
        
        -- Product attributes
        coalesce(trim(p.Color), 'Not Specified') as color,
        coalesce(trim(p.Size), 'Not Specified') as size,
        coalesce(p.Weight, 0) as weight,
        coalesce(trim(p.SizeUnitMeasureCode), 'N/A') as size_unit_measure,
        coalesce(trim(p.WeightUnitMeasureCode), 'N/A') as weight_unit_measure,
        
        -- Pricing information
        cast(coalesce(p.StandardCost, 0) as decimal(19,4)) as standard_cost,
        cast(coalesce(p.ListPrice, 0) as decimal(19,4)) as list_price,
        
        -- Calculate profit margin
        case 
            when p.ListPrice > 0 
            then cast(
                ((p.ListPrice - p.StandardCost) / p.ListPrice) * 100 
                as decimal(10,2)
            )
            else 0 
        end as profit_margin_pct,
        
        -- Category hierarchy
        p.ProductSubcategoryID as product_subcategory_id,
        coalesce(trim(sc.Name), 'Uncategorized') as subcategory_name,
        sc.ProductCategoryID as product_category_id,
        coalesce(trim(c.Name), 'Uncategorized') as category_name,
        
        -- Product status and flags
        p.MakeFlag as is_manufactured,
        p.FinishedGoodsFlag as is_finished_good,
        
        -- Product lifecycle dates
        cast(p.SellStartDate as date) as sell_start_date,
        cast(p.SellEndDate as date) as sell_end_date,
        cast(p.DiscontinuedDate as date) as discontinued_date,
        
        -- Current product status
        case 
            when p.DiscontinuedDate is not null then 'Discontinued'
            when p.SellEndDate is not null and p.SellEndDate < current_timestamp then 'Inactive'
            when p.SellStartDate is null or p.SellStartDate > current_timestamp then 'Not Yet Available'
            else 'Active'
        end as product_status,
        
        -- Price categorization
        case 
            when p.ListPrice = 0 then 'No Price'
            when p.ListPrice > 0 and p.ListPrice <= 100 then 'Budget ($0-$100)'
            when p.ListPrice > 100 and p.ListPrice <= 500 then 'Mid-Range ($100-$500)'
            when p.ListPrice > 500 and p.ListPrice <= 2000 then 'Premium ($500-$2K)'
            when p.ListPrice > 2000 then 'Luxury (>$2K)'
            else 'Unknown'
        end as price_tier,
        
        -- Metadata
        p.ModifiedDate as modified_date,
        
        -- Data quality flags
        case 
            when p.StandardCost < 0 or p.ListPrice < 0 
            then 1 
            else 0 
        end as has_negative_price,
        
        case 
            when p.ListPrice < p.StandardCost 
            then 1 
            else 0 
        end as selling_below_cost

    from product_source p
    left join subcategory_source sc 
        on p.ProductSubcategoryID = sc.ProductSubcategoryID
    left join category_source c 
        on sc.ProductCategoryID = c.ProductCategoryID
    
    where p.ProductID is not null
)

select * from cleaned