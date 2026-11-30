// إشعارات Dose Cafe — يدعم الإرسال الفردي والجماعي (لكل الزبائن)
import webpush from 'npm:web-push@3.6.7';

const PUB = Deno.env.get('VAPID_PUBLIC_KEY')!;
const PRIV = Deno.env.get('VAPID_PRIVATE_KEY')!;
webpush.setVapidDetails('mailto:cafe@dose.app', PUB, PRIV);

const SB_URL = Deno.env.get('SUPABASE_URL')!;
const SR_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });

Deno.serve(async (req) => {
  // preflight
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'method' }, 405);

  const payload = await req.json().catch(() => ({} as any));
  const { customer_id, all, admin, title, body, tag } = payload;
  if (!title) return json({ error: 'bad request' }, 400);

  // منع التكرار الذرّي عبر الأجهزة/التبويبات: claim في جدول settings بمفتاح فريد لكل (tag + نافذة 30 ثانية)
  // يفوز طلب واحد فقط بالـ claim، والباقي يتخطّى الإرسال
  const claimKey = `pushclaim_${(tag || title).toString().replace(/[^a-zA-Z0-9]/g, '_')}_${Math.floor(Date.now() / 30000)}`;
  const claim = await fetch(`${SB_URL}/rest/v1/settings?on_conflict=key`, {
    method: 'POST',
    headers: {
      apikey: SR_KEY,
      Authorization: `Bearer ${SR_KEY}`,
      'Content-Type': 'application/json',
      Prefer: 'resolution=ignore-duplicates,return=representation',
    },
    body: JSON.stringify({ key: claimKey, value: String(Date.now()) }),
  });
  const claimed = await claim.json().catch(() => []);
  // إذا لم يُرجَع صف (مفتاح موجود مسبقاً) → تم الإرسال من مصدر آخر خلال النافذة → تخطّى
  if (!Array.isArray(claimed) || claimed.length === 0) return json({ sent: 0, deduped: true });

  // الإدارة: أجهزة لوحة التحكم | الجماعي: كل أجهزة الزبائن | الفردي: أجهزة عميل محدد
  const url = admin
    ? `${SB_URL}/rest/v1/device_tokens?select=token,customer_id,created_at&is_admin=eq.true&order=created_at.desc`
    : all
    ? `${SB_URL}/rest/v1/device_tokens?select=token,customer_id,created_at&is_admin=eq.false&order=created_at.desc`
    : `${SB_URL}/rest/v1/device_tokens?customer_id=eq.${customer_id}&select=token,customer_id,created_at&is_admin=eq.false&order=created_at.desc`;
  const res = await fetch(url, { headers: { apikey: SR_KEY, Authorization: `Bearer ${SR_KEY}` } });
  const rows = await res.json().catch(() => []);
  if (!Array.isArray(rows) || rows.length === 0) return json({ sent: 0 });

  // إزالة التكرار: الإشعارات الإدارية تذهب لتوكن واحد فقط (الأحدث)
  // الإشعارات العادية تذهب لأحدث توكن لكل customer_id
  const uniqueRows = rows.filter((r: any, idx: number) => {
    if (admin) return idx === 0; // توكن واحد فقط للإدارة
    const key = r.customer_id || r.token;
    return idx === rows.findIndex((x: any) => (x.customer_id || x.token) === key);
  });

  let sent = 0;
  const dead: string[] = [];
  for (const r of uniqueRows) {
    try {
      await webpush.sendNotification(JSON.parse(r.token), JSON.stringify({ title, body: body || '', tag }));
      sent++;
    } catch (e: any) {
      if (e?.statusCode === 404 || e?.statusCode === 410) dead.push(r.token);
    }
  }

  for (const t of dead) {
    await fetch(`${SB_URL}/rest/v1/device_tokens?token=eq.${encodeURIComponent(t)}`, {
      method: 'DELETE',
      headers: { apikey: SR_KEY, Authorization: `Bearer ${SR_KEY}` },
    }).catch(() => {});
  }

  return json({ sent });
});
