import { useEffect, useRef, useState } from 'react';
import { rpc } from '../lib/supabase';

/* صفحة تتبع مستقلة للمالك — تراقب موقعه وترسل إشعاراً للزبائن عند الاقتراب من المحل.
   تعمل وحدها دون لوحة التحكم. يمكن تثبيتها كتطبيق PWA.
   ملاحظة: متصفحات الويب توقف التتبع عند إغلاق الصفحة/التطبيق. */

const SHOP = { lat: 0, lng: 0, radius: 0, message: '' };

function haversine(lat1: number, lng1: number, lat2: number, lng2: number) {
  const R = 6371000;
  const toRad = (d: number) => (d * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1);
  const dLng = toRad(lng2 - lng1);
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(a));
}

export default function OwnerTracker() {
  const [running, setRunning] = useState(false);
  const [status, setStatus] = useState('اضغط للبدء');
  const [near, setNear] = useState(false);
  const shopRef = useRef(SHOP);
  const watchRef = useRef<number | null>(null);
  const lastSentRef = useRef<number>(0);

  /* تحميل إعدادات المحل (عامة — لا تحتاج تسجيل دخول) */
  useEffect(() => {
    rpc<any>('get_catalog')
      .then((cat) => {
        const s = cat?.settings || {};
        shopRef.current = {
          lat: parseFloat(s.shop_lat || '') || 0,
          lng: parseFloat(s.shop_lng || '') || 0,
          radius: parseFloat(s.geo_radius || '0') || 0,
          message: (s.geo_message || '').trim(),
        };
      })
      .catch(() => {});
  }, []);

  const sendGeoPush = async (msg: string) => {
    try {
      await fetch('https://mqstsxuscqbxnyejhixk.supabase.co/functions/v1/push', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ all: true, tag: 'geo-shop', title: '☕ المالك في المحل الآن', body: msg }),
      });
    } catch {}
  };

  const start = () => {
    if (!navigator.geolocation) { setStatus('المتصفح لا يدعم تحديد الموقع'); return; }
    const shop = shopRef.current;
    if (!shop.message || !shop.lat || !shop.lng || shop.radius <= 0) {
      setStatus('لم تُضبط إعدادات الموقع (shop_lat/lng/radius/geo_message) بعد');
      return;
    }
    setRunning(true);
    setStatus('جارٍ التتبع…');
    watchRef.current = navigator.geolocation.watchPosition(
      (pos) => {
        const { latitude: lat, longitude: lng } = pos.coords;
        const dist = haversine(lat, lng, shop.lat, shop.lng);
        const isNear = dist <= shop.radius;
        setNear(isNear);
        setStatus(isNear ? `أنت قريب من المحل (${Math.round(dist)} م)` : `المسافة ${Math.round(dist)} م`);
        if (isNear) {
          const now = Date.now();
          if (now - lastSentRef.current > 1800000) { // كل 30 دقيقة كحد أقصى
            lastSentRef.current = now;
            void sendGeoPush(shop.message);
          }
        }
      },
      () => setStatus('تعذّر تحديد الموقع — تأكد من السماح بالوصول'),
      { enableHighAccuracy: true, timeout: 20000, maximumAge: 0 }
    );
  };

  const stop = () => {
    if (watchRef.current != null && navigator.geolocation) {
      navigator.geolocation.clearWatch(watchRef.current);
      watchRef.current = null;
    }
    setRunning(false);
    setNear(false);
    setStatus('متوقف');
  };

  useEffect(() => () => { if (watchRef.current != null && navigator.geolocation) navigator.geolocation.clearWatch(watchRef.current); }, []);

  return (
    <div className="min-h-full bg-[#F0F4E4] grid place-items-center p-6" dir="rtl">
      <div className="w-full max-w-sm rounded-3xl bg-white p-7 shadow-xl text-center">
        <div className="mx-auto grid size-20 place-items-center rounded-[1.6rem] bg-[#E3E9C8] text-4xl">📍</div>
        <h1 className="mt-4 text-lg font-black text-[#26301C]">متتبّع موقع المالك</h1>
        <p className="mt-2 text-xs leading-relaxed text-neutral-500">
          يراقب موقعك ويرسل إشعاراً للزبائن عندما تقترب من المحل. تعمل هذه الصفحة وحدها دون لوحة التحكم.
        </p>
        <p className={`mt-4 rounded-2xl px-3 py-2 text-sm font-extrabold ${near ? 'bg-green-50 text-green-700' : 'bg-[#FAF5EA] text-[#5C6B3C]'}`}>{status}</p>
        {!running ? (
          <button onClick={start} className="mt-5 w-full rounded-2xl bg-[#C9D3A8] py-3.5 text-base font-black text-[#26301C] shadow active:scale-[.98]">
            بدء التتبع
          </button>
        ) : (
          <button onClick={stop} className="mt-5 w-full rounded-2xl bg-[#C4482E] py-3.5 text-base font-black text-white shadow active:scale-[.98]">
            إيقاف
          </button>
        )}
        <p className="mt-4 text-[10px] leading-relaxed text-neutral-400">
          ملاحظة: يجب إبقاء الصفحة مفتوحة (أو تثبيتها كتطبيق). المتصفحات توقف التتبع عند إغلاق التطبيق تماماً.
        </p>
      </div>
    </div>
  );
}