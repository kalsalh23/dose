-- إحصائيات لوحة الإدارة اليومية (تُصفّر تلقائياً مع بداية كل يوم بتوقيت دمشق)
-- يُنفّذ في Supabase Dashboard → SQL Editor

-- دالة الإحصائيات اليومية للوحة التحكم
drop function if exists public.admin_stats(uuid);

create or replace function public.admin_stats(p_token uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_today date;
  v_active int := 0;
  v_completed int := 0;
  v_total int := 0;
  v_redemptions int := 0;
  v_customers int := 0;
  v_products int := 0;
  v_points_outstanding int := 0;
  v_sales_cents bigint := 0;
begin
  if not public._valid_admin(p_token) then raise exception 'unauthorized'; end if;

  -- تاريخ اليوم بتوقيت دمشق
  v_today := (now() at time zone 'Asia/Damascus')::date;

  -- طلبات حالية (غير مكتملة وغير ملغاة)
  select count(*) into v_active
  from public.orders
  where status in ('pending', 'preparing', 'ready', 'out_for_delivery');

  -- طلبات مكتملة اليوم
  select count(*) into v_completed
  from public.orders
  where status in ('completed', 'cancelled')
    and completed_at is not null
    and (completed_at at time zone 'Asia/Damascus')::date = v_today;

  -- إجمالي الطلبات اليوم
  select count(*) into v_total
  from public.orders
  where (coalesce(completed_at, created_at) at time zone 'Asia/Damascus')::date = v_today;

  -- استبدالات اليوم (استخدام أكواد المكافآت)
  select count(*) into v_redemptions
  from public.reward_redemptions
  where status = 'used'
    and (used_at at time zone 'Asia/Damascus')::date = v_today;

  -- العملاء النشطين
  select count(*) into v_customers
  from public.customers
  where is_active = true;

  -- المنتجات النشطة
  select count(*) into v_products
  from public.products
  where is_active = true;

  -- النقاط المعلقة (مجموع النقاط الحالية للعملاء)
  select coalesce(sum(points), 0) into v_points_outstanding
  from public.customers;

  -- مبيعات اليوم
  select coalesce(sum(total_cents), 0) into v_sales_cents
  from public.orders
  where status in ('ready', 'completed')
    and (coalesce(completed_at, created_at) at time zone 'Asia/Damascus')::date = v_today;

  return jsonb_build_object(
    'active_orders', v_active,
    'completed_orders', v_completed,
    'orders', v_total,
    'redemptions', v_redemptions,
    'customers', v_customers,
    'products', v_products,
    'points_outstanding', v_points_outstanding,
    'sales_cents', v_sales_cents,
    'date', v_today::text
  );
end $$;

grant execute on function public.admin_stats(uuid) to anon;

-- إشعار بالتطبيق
select 'admin_stats daily function created successfully' as result;
