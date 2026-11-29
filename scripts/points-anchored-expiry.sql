-- ============================================================
-- صلاحية النقاط مرتبطة بتاريخ إنشاء حساب كل مستخدم
-- كل مستخدم: points_expires_at = created_at + points_expire_days
-- مثال: قصي سجّل اليوم (صلاحية 10 أيام) ، عدي سجّل بعد 5 أيام (صلاحية 10 أيام له)
--        لكن قصي بقي له 5 أيام فقط.
-- يُنفَّذ عبر Supabase Management API (أو SQL Editor).
-- ============================================================

-- 1) منح النقاط: يُثبّت تاريخ الصلاحية على تاريخ إنشاء الحساب لا على وقت المنح
--    + حارس: الطلبات الهدية (مكافأة/كود نقاط) لا تمنح أي نقاط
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

-- 2) عند تغيير مدة الصلاحية من الإعدادات: لا تُغيّر صلاحية الحسابات القائمة
--    (صلاحية كل حساب ثابتة على تاريخ إنشائه ولا يطرأ عليها تغيير)
create or replace function public.admin_save_settings(p_token uuid, p_settings jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare k text; v text;
begin
  if not public._valid_admin(p_token) then raise exception 'unauthorized'; end if;
  for k, v in select * from jsonb_each_text(p_settings) loop
    insert into public.settings (key, value) values (k, v)
    on conflict (key) do update set value = excluded.value;
  end loop;
  -- لا نعيد حساب صلاحية النقاط للحسابات القائمة — تبقى ثابتة على تاريخ الإنشاء
  return jsonb_build_object('ok', true);
end $$;

-- 3) تعبئة لمرة واحدة: تثبيت صلاحية الحسابات التي ليس لها صلاحية مضبوطة على تاريخ إنشائها
--    (الحسابات التي لها صلاحية مضبوطة تبقى كما هي — لا يطرأ عليها تغيير)
update public.customers
set points_expires_at = created_at + (
  coalesce((select nullif(value,'')::int from public.settings where key='points_expire_days'), 15) || ' days'
)::interval
where points > 0 and points_expires_at is null;

grant execute on function public._award_points(uuid, integer, uuid, text) to anon;
grant execute on function public.admin_save_settings(uuid, jsonb) to anon;

select 1;