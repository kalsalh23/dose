-- ============================================================
-- COMPREHENSIVE FIX: Orders, Notifications, Points
-- Run this in Supabase Dashboard → SQL Editor
-- ============================================================

-- 1. STOP THE DESTRUCTIVE CRON that deletes orders every 30 minutes
select cron.unschedule('dose-orders-cleanup');

-- 2. Ensure completed_at is set for existing orders
update public.orders 
set completed_at = created_at 
where status in ('completed','cancelled') and completed_at is null;

-- 3. FIX POINTS RESET LOGIC
-- Remove the automatic points reset in get_my_data (it was zeroing points on every app open!)
-- Points should only expire based on business logic, not on every login
drop function if exists public.get_my_data(uuid);

create or replace function public.get_my_data(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare cid uuid;
begin
  select customer_id into cid from public.customer_sessions where token = p_token;
  
  -- REMOVED: Automatic points reset on every get_my_data call
  -- Points expiration should be handled by a separate scheduled job, not on every login
  
  return (select jsonb_build_object(
    'customer', (select jsonb_build_object('id', c.id, 'full_name', c.full_name, 'phone', c.phone,
                 'points', c.points, 'orders_count', c.orders_count, 'avatar_url', c.avatar_url,
                 'points_expires_at', c.points_expires_at)
                 from public.customers c where c.id = cid),
    'favorites', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
        select p.id, p.name_ar, p.name_en, p.description_ar, p.price_cents, p.points, p.image_url, p.options, f.created_at
        from public.favorites f
        join public.products p on p.id = f.product_id
        join public.customer_sessions s2 on s2.customer_id = f.customer_id
        where s2.token = p_token) x),
    'orders', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
        select o.id, o.order_number, o.status, o.fulfillment_type, o.total_cents, o.total_points, o.created_at,
               (select coalesce(jsonb_agg(jsonb_build_object('name_ar', i.name_ar, 'qty', i.qty, 'unit_price_cents', i.unit_price_cents, 'options', i.options)), '[]'::jsonb)
                from public.order_items i where i.order_id = o.id) as items
        from public.orders o join public.customer_sessions s3 on s3.customer_id = o.customer_id
        where s3.token = p_token
          and not (o.status = 'completed' and o.created_at < now() - interval '2 days')) x),
    'redemptions', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
        select r.code, r.reward_name, r.points_cost, r.status, r.expires_at, r.created_at
        from public.reward_redemptions r join public.customer_sessions s4 on s4.customer_id = r.customer_id
        where s4.token = p_token) x),
    'notifications', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
        select n.id, n.title, n.body, n.kind, n.is_read, n.created_at
        from public.notifications n join public.customer_sessions s5 on s5.customer_id = n.customer_id
        where s5.token = p_token order by n.created_at desc limit 50) x)
  ));
end $$;

grant execute on function public.get_my_data(uuid) to anon;

-- 4. NOTIFICATIONS: They are NOT being deleted automatically
-- Only the get_my_data limits to 50 most recent for performance
-- No action needed - this is correct behavior

-- 5. POINTS: Fix the _award_points to not set expiration on negative deltas (cancellations)
-- The current logic only sets expiration on positive deltas (earning), which is correct

-- 6. VERIFY: Check current state
select 'Orders count' as check, count(*) from public.orders
union all
select 'Notifications count', count(*) from public.notifications
union all
select 'Points transactions count', count(*) from public.points_transactions
union all
select 'Customers with points', count(*) from public.customers where points > 0;

select 'Destructive cron stopped. Points reset removed from get_my_data. Data preserved.' as result;