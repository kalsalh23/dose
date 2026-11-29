-- ============================================================
-- إصلاح نهائي: تغيير حالة الطلب يقبل «تم التسليم» (completed)
-- لكل الطلبات — المكافآت والعادية — ويزيل تعارض الدوال المتعددة.
--
-- السبب الجذري: وجود نسختين متعارضتين من الدالة (3 وسائط و4 وسائط)
-- يجعل PostgREST يرفض النداء (PGRST203) فترجع الحالة وكأنها لم تُقبل.
-- الحل: حذف كل النسخ ثم إنشاء نسخة واحدة فقط، مع عزل كل عملية
-- جانبية (مبيعات/نقاط/إشعار) حتى لا تُرجع تغيير الحالة عند أي خطأ.
-- ============================================================

-- 1) حذف جميع النسخ الموجودة (3 و4 وسائط) لإزالة التعارض
DROP FUNCTION IF EXISTS public.admin_set_order_status(uuid, uuid, text);
DROP FUNCTION IF EXISTS public.admin_set_order_status(uuid, uuid, text, integer);

-- 2) نسخة واحدة فقط (الوسيط الرابع اختياري DEFAULT NULL ليقبل نداء الـ3 وسائط)
CREATE OR REPLACE FUNCTION public.admin_set_order_status(
  p_token uuid,
  p_order_id uuid,
  p_status text,
  p_eta_minutes integer DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
declare
  o public.orders;
  bal integer;
  v_is_reward boolean;
  v_eta timestamp with time zone;
  titles jsonb := jsonb_build_object(
    'confirmed','✅ تم تأكيد طلبك',
    'preparing','👨‍🍳 طلبك قيد التحضير',
    'ready','✅ اكتمل طلبك',
    'out_for_delivery','🛵 طلبك في الطريق إليك!',
    'completed','✅ تم إكمال طلبك',
    'cancelled','❌ تم إلغاء طلبك');
begin
  if not public._valid_admin(p_token) then
    raise exception 'unauthorized';
  end if;

  if p_status not in ('pending','confirmed','preparing','ready','out_for_delivery','completed','cancelled') then
    raise exception 'invalid_status';
  end if;

  select * into o from public.orders where id = p_order_id;
  if o.id is null then
    raise exception 'not_found';
  end if;

  -- لا شيء إن كانت الحالة نفسها
  if o.status = p_status then
    return jsonb_build_object('ok', true, 'status', o.status,
      'estimated_delivery_at', o.estimated_delivery_at,
      'eta_minutes', o.eta_minutes, 'points_awarded', o.points_awarded);
  end if;

  -- تحديث الحالة (+ ETA عند «قيد التحضير») — هذا هو التغيير الجوهري الذي يجب أن ينجح دائمًا
  if p_status = 'preparing' and p_eta_minutes is not null and p_eta_minutes > 0 then
    v_eta := now() + (p_eta_minutes || ' minutes')::interval;
    update public.orders
      set status = p_status, estimated_delivery_at = v_eta, eta_minutes = p_eta_minutes
      where id = o.id returning * into o;
  else
    update public.orders set status = p_status where id = o.id returning * into o;
  end if;

  -- كشف طلب المكافأة بأمان (عمود reward_code قد لا يكون موجودًا)
  v_is_reward := (
    case when (to_jsonb(o) ? 'reward_code')
      then (to_jsonb(o)->>'reward_code') is not null else false end
  ) or (o.total_cents = 0 and o.source = 'kiosk');

  -- ============================ الإكمال / التسليم ============================
  if p_status in ('ready','completed') then
    if o.completed_at is null then
      update public.orders set completed_at = now() where id = o.id returning * into o;
    end if;

    -- تسجيل المبيعات مرة واحدة (معزول)
    if not o.sales_recorded then
      begin perform public._record_sales(o.id, true); exception when others then null; end;
      update public.orders set sales_recorded = true where id = o.id;
    end if;

    -- منح النقاط مرة واحدة (معزول)
    if not o.points_awarded then
      begin perform public._award_points(o.customer_id, o.total_points, o.id, 'order#' || o.order_number); exception when others then null; end;
      update public.orders set points_awarded = true where id = o.id;
      begin select points into bal from public.customers where id = o.customer_id; exception when others then bal := null; end;

      if v_is_reward then
        -- طلب مكافأة: إشعار دون ذكر النقاط
        begin perform public._notify(o.customer_id, '✅ تم إكمال طلبك', 'طلب رقم #' || o.order_number || ' — شكرًا لطلبك', 'order'); exception when others then null; end;
        begin
          perform net.http_post(
            url := 'https://mqstsxuscqbxnyejhixk.supabase.co/functions/v1/push',
            headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer anon'),
            body := jsonb_build_object('customer_id', o.customer_id, 'title', '✅ تم إكمال طلبك',
              'body', 'طلب رقم #' || o.order_number || ' — شكرًا لطلبك'));
        exception when others then null;
        end;
      else
        begin perform public._notify(o.customer_id, '✅ تم إكمال طلبك', '⭐ حصلت على ' || o.total_points || ' نقطة — رصيدك الحالي: ' || coalesce(bal,0) || ' نقطة', 'order'); exception when others then null; end;
        begin
          perform net.http_post(
            url := 'https://mqstsxuscqbxnyejhixk.supabase.co/functions/v1/push',
            headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer anon'),
            body := jsonb_build_object('customer_id', o.customer_id, 'title', '✅ تم إكمال طلبك',
              'body', '⭐ حصلت على ' || o.total_points || ' نقطة — رصيدك الحالي: ' || coalesce(bal,0) || ' نقطة'));
        exception when others then null;
        end;
      end if;
    elsif titles ? p_status then
      -- النقاط مُنحت سابقًا (مثلاً ready ثم completed): إشعار الحالة فقط
      begin perform public._notify(o.customer_id, titles->>p_status, 'طلب رقم #' || o.order_number, 'order'); exception when others then null; end;
      begin
        perform net.http_post(
          url := 'https://mqstsxuscqbxnyejhixk.supabase.co/functions/v1/push',
          headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer anon'),
          body := jsonb_build_object('customer_id', o.customer_id, 'title', titles->>p_status, 'body', 'طلب رقم #' || o.order_number));
      exception when others then null;
      end;
    end if;

  -- ============================ الإلغاء ============================
  elsif p_status = 'cancelled' then
    if o.sales_recorded then
      begin perform public._record_sales(o.id, false); exception when others then null; end;
      update public.orders set sales_recorded = false where id = o.id;
    end if;
    if o.points_awarded then
      begin perform public._award_points(o.customer_id, -o.total_points, o.id, 'cancel#' || o.order_number); exception when others then null; end;
      update public.orders set points_awarded = false where id = o.id;
      begin perform public._notify(o.customer_id, '❌ تم إلغاء طلبك', 'طلب رقم #' || o.order_number, 'order'); exception when others then null; end;
    elsif titles ? p_status then
      begin perform public._notify(o.customer_id, titles->>p_status, 'طلب رقم #' || o.order_number, 'order'); exception when others then null; end;
    end if;

  -- ============================ بقية الحالات: إشعار فقط ============================
  elsif titles ? p_status then
    begin perform public._notify(o.customer_id, titles->>p_status, 'طلب رقم #' || o.order_number, 'order'); exception when others then null; end;
    begin
      perform net.http_post(
        url := 'https://mqstsxuscqbxnyejhixk.supabase.co/functions/v1/push',
        headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer anon'),
        body := jsonb_build_object('customer_id', o.customer_id, 'title', titles->>p_status, 'body', 'طلب رقم #' || o.order_number));
    exception when others then null;
    end;
  end if;

  return jsonb_build_object('ok', true, 'status', o.status,
    'estimated_delivery_at', o.estimated_delivery_at,
    'eta_minutes', o.eta_minutes, 'points_awarded', o.points_awarded);
end
$function$;

-- 3) الصلاحيات
GRANT EXECUTE ON FUNCTION public.admin_set_order_status(uuid, uuid, text, integer) TO anon, authenticated;