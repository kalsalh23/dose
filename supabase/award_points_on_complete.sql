-- supabase/award_points_on_complete.sql
-- تشغيل في Supabase Dashboard → SQL Editor
-- يمنح نقاط الطلب لرصيد الزبون فقط عند تحويل حالة الطلب إلى 'completed' (تم التسليم)
-- افتراضياً حسب إعداد points_award_mode = on_complete

create extension if not exists pgcrypto;

-- الدالة التي تمنح النقاط لطلب واحد إذا استوفت الشروط
create or replace function public.award_order_points(p_order_id uuid)
returns void
language plpgsql
as $$
declare
  v_order_status text;
  v_customer_id uuid;
  v_points int;
  v_awarded boolean;
  v_mode text;
begin
  -- قراءة حالة الطلب والعميل والنقاط وما إذا كانت منحت سابقاً
  select status, customer_id, total_points, coalesce(points_awarded, false)
  into v_order_status, v_customer_id, v_points, v_awarded
  from public.orders
  where id = p_order_id;

  if not found then
    return;
  end if;

  -- تُمنح النقاط فقط عند الإكمال ولم تُمنح سابقاً
  if v_order_status <> 'completed' or v_awarded then
    return;
  end if;

  -- قراءة نمط المنح من الإعدادات (الافتراضي on_complete)
  select value into v_mode
  from public.settings
  where key = 'points_award_mode';

  if v_mode is null or v_mode = 'on_complete' then
    -- إضافة النقاط لرصيد الزبون وتعليم الطلب بأنه منحت نقاطه وتاريخ الإكمال
    update public.customers
    set points = coalesce(points, 0) + v_points,
        points_expires_at = case
          when (select value from public.settings where key = 'points_expire_days')::int > 0
          then now() + ((select value from public.settings where key = 'points_expire_days')::int * interval '1 day')
          else points_expires_at
        end
    where id = v_customer_id;

    update public.orders
    set points_awarded = true,
        completed_at = coalesce(completed_at, now())
    where id = p_order_id;
  end if;
end;
$$;

-- منح النقاط للطلبات المكتملة التي لم تُمنح نقاطها بعد (تنفيذ一次ي للطلبات الموجودة)
do $$
declare
  r record;
begin
  for r in select id from public.orders where status = 'completed' and coalesce(points_awarded, false) = false loop
    perform public.award_order_points(r.id);
  end loop;
end $$;

-- دالة المشغل التي تُستدعى عند تحديث حالة الطلب
create or replace function public.trg_award_points_on_order_complete()
returns trigger
language plpgsql
as $$
begin
  perform public.award_order_points(new.id);
  return new;
end;
$$;

-- مشغل يُنفّذ المنح تلقائياً عند تحديث حالة الطلب إلى completed
drop trigger if exists trg_award_points_on_order_complete on public.orders;
create trigger trg_award_points_on_order_complete
after update of status on public.orders
for each row
when (new.status = 'completed' and old.status is distinct from new.status)
execute function public.trg_award_points_on_order_complete();

-- تصريح التنفيذ للدور المجهول والمصادق (يُستدعى من دوال RPC الإدارية)
grant execute on function public.award_order_points(uuid) to anon, authenticated;

comment on function public.award_order_points(uuid) is 'يمنح نقاط الطلب لرصيد الزبون عند اكتمال الطلب (حالة completed)';
