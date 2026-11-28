-- ============================================================
-- Fix: Disable destructive cron job that deletes orders
-- Keep orders in database permanently, only hide from customer view
-- ============================================================

-- 1. UNSCHEDULE the destructive cron job that deletes orders every 30 minutes
select cron.unschedule('dose-orders-cleanup');

-- 2. Ensure completed_at is set for existing completed/cancelled orders
update public.orders 
set completed_at = created_at 
where status in ('completed','cancelled') and completed_at is null;

-- 3. The get_my_data function already hides completed orders older than 2 days from customer view
--    (see notifications-plus.sql line 38: and not (o.status = 'completed' and o.created_at < now() - interval '2 days'))
--    This is the CORRECT behavior - hide from UI but keep in database

-- 4. Notifications are limited to 50 most recent in get_my_data (line 45-46)
--    This is also correct - old notifications are just not shown, not deleted

-- 5. Points are stored in customers table and points_transactions - they are NOT deleted by any cron

-- 6. For admin sales reports, use sales_daily table which aggregates daily totals
--    The admin_sales_report function already uses sales_daily for historical data

select 'Destructive cron job removed. Orders will be kept permanently in database.' as result;