drop function if exists public.admin_set_order_status(uuid, uuid, text);
drop function if exists public.admin_set_order_status(uuid, uuid, text, integer);

-- تأكد من وجود الأعمدة المطلوبة في جدول الطلبات (لتفادي خطأ "column does not exist")
alter table public.orders add column if not exists completed_at timestamptz;
alter table public.orders add column if not exists points_awarded boolean default false;
alter table public.orders add column if not exists reward_code text;
alter table public.orders add column if not exists total_cents bigint default 0;
alter table public.orders add column if not exists total_points integer default 0;

create or replace function public.admin_set_order_status(p_token uuid, p_order_id uuid, p_status text)
returns jsonb language plpgsql security definer set search_path = public as $$

declare
  o public.orders; bal integer; was_completed boolean;
  v_is_reward boolean;
  titles jsonb := jsonb_build_object(
    'confirmed','✅ تم تأكيد طلبك','preparing','👨‍🍳 طلبك قيد التحضير',
    'ready','☕ طلبك جاهز','out_for_delivery','🛵 طلبك في الطريق إليك','completed','✅ تم إكمال طلبك','cancelled','❌ تم إلغاء طلبك');
begin
  if not public._valid_admin(p_token) then raise exception 'unauthorized'; end if;
  if p_status not in ('pending','confirmed','preparing','ready','out_for_delivery','completed','cancelled') then raise exception 'invalid_status'; end if;
  select * into o from public.orders where id = p_order_id;
  if o is null then raise exception 'not_found'; end if;
  if o.status = p_status then return jsonb_build_object('ok', true); end if;

  update public.orders set status = p_status where id = o.id returning * into o;

  was_completed := o.completed_at is not null;
  if p_status in ('completed','cancelled') and o.completed_at is null then
    update public.orders set completed_at = now() where id = o.id returning * into o;
  end if;
  if p_status = 'completed' and not was_completed then
    begin perform public._record_sales(o.id, true); exception when others then null; end;
  elsif p_status = 'cancelled' and was_completed then
    begin perform public._record_sales(o.id, false); exception when others then null; end;
  end if;

  v_is_reward := (
    case when (to_jsonb(o) ? 'reward_code')
      then (to_jsonb(o)->>'reward_code') is not null else false end
  ) or (o.total_cents = 0 and o.source = 'kiosk');

  if p_status = 'completed' and not o.points_awarded then
    begin perform public._award_points(o.customer_id, o.total_points, o.id, 'order#' || o.order_number); exception when others then null; end;
    update public.orders set points_awarded = true where id = o.id;
    select points into bal from public.customers where id = o.customer_id;
    if v_is_reward then
      -- طلب هدية (مكافأة): إشعار بدون ذكر النقاط
      perform public._notify(o.customer_id, '✅ تم إكمال طلبك',
        'طلب رقم #' || o.order_number || ' — شكرًا لطلبك', 'order');
      begin
        perform net.http_post(
          url := 'https://mqstsxuscqbxnyejhixk.supabase.co/functions/v1/push',
          headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer anon'),
          body := jsonb_build_object('customer_id', o.customer_id, 'title', '✅ تم إكمال طلبك',
            'body', 'طلب رقم #' || o.order_number || ' — شكرًا لطلبك'));
      exception when others then null;
      end;
    else
      perform public._notify(o.customer_id, '✅ تم إكمال طلبك',
        '⭐ حصلت على ' || o.total_points || ' نقطة — رصيدك الحالي: ' || bal || ' نقطة', 'order');
      begin
        perform net.http_post(
          url := 'https://mqstsxuscqbxnyejhixk.supabase.co/functions/v1/push',
          headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer anon'),
          body := jsonb_build_object('customer_id', o.customer_id, 'title', '✅ تم إكمال طلبك',
            'body', '⭐ حصلت على ' || o.total_points || ' نقطة — رصيدك الحالي: ' || bal || ' نقطة'));
      exception when others then null;
      end;
    end if;
  elsif p_status = 'cancelled' and o.points_awarded then
    begin perform public._award_points(o.customer_id, -o.total_points, o.id, 'cancel#' || o.order_number); exception when others then null; end;
    update public.orders set points_awarded = false where id = o.id;
    perform public._notify(o.customer_id, '❌ تم إلغاء طلبك', 'طلب رقم #' || o.order_number, 'order');
    begin
      perform net.http_post(
        url := 'https://mqstsxuscqbxnyejhixk.supabase.co/functions/v1/push',
        headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer anon'),
        body := jsonb_build_object('customer_id', o.customer_id, 'title', '❌ تم إلغاء طلبك', 'body', 'طلب رقم #' || o.order_number));
    exception when others then null;
    end;
  elsif titles ? p_status then
    perform public._notify(o.customer_id, titles->>p_status, 'طلب رقم #' || o.order_number, 'order');
    begin
      perform net.http_post(
        url := 'https://mqstsxuscqbxnyejhixk.supabase.co/functions/v1/push',
        headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer anon'),
        body := jsonb_build_object('customer_id', o.customer_id, 'title', titles->>p_status, 'body', 'طلب رقم #' || o.order_number));
    exception when others then null;
    end;
  end if;

  return jsonb_build_object('ok', true);
end 
$$;
grant execute on function public.admin_set_order_status(uuid, uuid, text) to anon;
