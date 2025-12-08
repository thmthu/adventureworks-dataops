{{
  config(
    materialized='view',
    tags=['bronze', 'sales']
  )
}}

with source as (
    select * from {{ source('adventureworks', 'SalesOrderHeader') }}
),

cleaned as (
    select
        -- Primary key
        SalesOrderID as sales_order_id,
        
        -- Dates
        cast(OrderDate as date) as order_date,
        cast(DueDate as date) as due_date,
        cast(ShipDate as date) as ship_date,
        
        -- Customer information
        CustomerID as customer_id,
        SalesPersonID as sales_person_id,
        TerritoryID as territory_id,
        
        -- Order details
        case 
            when Status = 1 then 'In Process'
            when Status = 2 then 'Approved'
            when Status = 3 then 'Backordered'
            when Status = 4 then 'Rejected'
            when Status = 5 then 'Shipped'
            when Status = 6 then 'Cancelled'
            else 'Unknown'
        end as order_status,
        
        PurchaseOrderNumber as purchase_order_number,
        AccountNumber as account_number,
        
        -- Financial amounts (ensure non-null with COALESCE)
        coalesce(SubTotal, 0) as subtotal_amount,
        coalesce(TaxAmt, 0) as tax_amount,
        coalesce(Freight, 0) as freight_amount,
        coalesce(TotalDue, 0) as total_due_amount,
        
        -- Shipping information
        ShipMethodID as ship_method_id,
        
        -- Metadata
        OnlineOrderFlag as is_online_order,
        RevisionNumber as revision_number,
        ModifiedDate as modified_date,
        
        -- Data quality flag
        case 
            when SubTotal is null or TaxAmt is null or Freight is null 
            then 1 
            else 0 
        end as has_null_amounts,
        
        -- Derived fields
        case 
            when ShipDate < DueDate then 'On Time'
            when ShipDate >= DueDate then 'Late'
            when ShipDate is null and DueDate < current_timestamp then 'Overdue'
            else 'Pending'
        end as delivery_status

    from source
    
    -- Basic data quality filter
    where OrderDate is not null
      and CustomerID is not null
)

select * from cleaned