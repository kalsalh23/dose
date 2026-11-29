-- إصلاح تاريخ صلاحية النقاط: تُحدد الصلاحية من تاريخ إنشاء الحساب (created_at) + أيام الإعدادات،
-- ولا تتغير عند منح نقاط جديدة — صلاحية كل حساب ثابتة على تاريخ إنشائه أول مرة
-- + حارس: الطلبات الهدية (مكافأة/كود نقاط) لا تمنح أي نقاط
create or replace function public._award_points(p_customer uuid, p_delta integer, p_order uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare d int; v_delta int := p_delta;
begin
  -- حارس: إذا كان الطلب هدية (reward code أو طلب كشك مجاني) لا نمنح نقاطاً
  if p_order is not null and exists (
    select 1 from public.orders o2
    where o2.id = p_order
      and (
        case when (to_jsonb(o2) ? 'reward_code')
          then (to_jsonb(o2)->>'reward_code') is not null else false end
        or (o2.total_cents = 0 and o2.source = 'kiosk')
      )
  ) then
    v_delta := 0;
  end if;

  select coalesce(nullif(value,'')::int, 15) into d from public.settings where key='points_expire_days';
  if d is null then d := 15; end if;
  update public.customers
    set points = points + v_delta,
        points_expires_at = case
          when v_delta > 0 and points_expires_at is null then created_at + (d || ' days')::interval
          else points_expires_at
        end
  where id = p_customer;
  insert into public.points_transactions (customer_id, order_id, delta, reason)
  values (p_customer, p_order, v_delta, p_reason);
end $$;
grant execute on function public._award_points(uuid, integer, uuid, text) to anon;

select 1;