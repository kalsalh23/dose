-- دوال تغيير كلمة المرور والحساب للوحة الإدارة
-- شغّل هذا السكربت في Supabase Dashboard → SQL Editor
-- تأكد من وجود جداول admin_accounts و admin_sessions قبل التشغيل

-- إنشاء جدول الحسابات الإدارية إذا لم يكن موجوداً
CREATE TABLE IF NOT EXISTS admin_accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  username text UNIQUE NOT NULL,
  password text NOT NULL,
  account_name text,
  role text DEFAULT 'owner',
  is_active boolean DEFAULT true,
  created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now()
);

-- إنشاء جدول جلسات المشرفين إذا لم يكن موجوداً
CREATE TABLE IF NOT EXISTS admin_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_id uuid REFERENCES admin_accounts(id) ON DELETE CASCADE,
  token text UNIQUE NOT NULL,
  expires_at timestamptz NOT NULL,
  is_active boolean DEFAULT true,
  created_at timestamptz DEFAULT now()
);

-- دالة تغيير كلمة المرور (يدعم bcrypt والنص العادي)
CREATE OR REPLACE FUNCTION admin_change_password(
  p_token text,
  p_current_password text,
  p_new_password text
)
RETURNS void AS $$
DECLARE
  v_admin_id uuid;
  v_stored_password text;
BEGIN
  -- التحقق من صلاحية التوكن
  SELECT admin_id INTO v_admin_id
  FROM admin_sessions
  WHERE token = p_token
    AND expires_at > now()
    AND is_active = true;

  IF v_admin_id IS NULL THEN
    RAISE EXCEPTION 'جلسة غير صالحة أو منتهية';
  END IF;

  -- جلب كلمة المرور المخزنة
  SELECT password INTO v_stored_password
  FROM admin_accounts
  WHERE id = v_admin_id;

  IF v_stored_password IS NULL THEN
    RAISE EXCEPTION 'الحساب غير موجود';
  END IF;

  -- التحقق من كلمة المرور الحالية (يدعم bcrypt والنص العادي)
  IF NOT (
    v_stored_password = p_current_password OR
    v_stored_password = crypt(p_current_password, v_stored_password)
  ) THEN
    RAISE EXCEPTION 'كلمة المرور الحالية غير صحيحة';
  END IF;

  -- تحديث كلمة المرور (تخزين مشفرة بـ bcrypt)
  UPDATE admin_accounts
  SET password = crypt(p_new_password, gen_salt('bf')),
      updated_at = now()
  WHERE id = v_admin_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- دالة تحديث اسم الحساب
CREATE OR REPLACE FUNCTION admin_update_account(
  p_token text,
  p_account_name text
)
RETURNS void AS $$
DECLARE
  v_admin_id uuid;
BEGIN
  -- التحقق من صلاحية التوكن
  SELECT admin_id INTO v_admin_id
  FROM admin_sessions
  WHERE token = p_token
    AND expires_at > now()
    AND is_active = true;

  IF v_admin_id IS NULL THEN
    RAISE EXCEPTION 'جلسة غير صالحة أو منتهية';
  END IF;

  -- تحديث اسم الحساب
  UPDATE admin_accounts
  SET account_name = p_account_name,
      updated_at = now()
  WHERE id = v_admin_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- منح صلاحية التنفيذ للدوال
GRANT EXECUTE ON FUNCTION admin_change_password(text, text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION admin_update_account(text, text) TO anon, authenticated;

-- دالة تسجيل الخروج
CREATE OR REPLACE FUNCTION admin_logout(
  p_token text
)
RETURNS void AS $$
BEGIN
  UPDATE admin_sessions
  SET is_active = false
  WHERE token = p_token;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

GRANT EXECUTE ON FUNCTION admin_logout(text) TO anon, authenticated;
