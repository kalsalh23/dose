-- إصلاح: حذف نسخ الدوال القديمة (p_token text) المكررة التي تسبب تعارضاً في PostgREST
-- شغّل هذا السكربت في Supabase Dashboard → SQL Editor
-- السبب: توجد دالتان بنفس الاسم بتوقيعين (text و uuid) فلا يستطيع PostgREST الاختيار بينهما

DROP FUNCTION IF EXISTS public.admin_update_account(text, text);
DROP FUNCTION IF EXISTS public.admin_change_password(text, text, text);

-- بعد التشغيل تبقى نسخ (p_token uuid) فقط، وتعمل دوال تغيير كلمة المرور والحساب من الواجهة.