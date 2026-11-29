-- دوال تغيير كلمة المرور والحساب للوحة الإدارة
-- شغّل هذا السكربت في Supabase Dashboard → SQL Editor

CREATE OR REPLACE FUNCTION admin_change_password(
  p_token text,
  p_current_password text,
  p_new_password text
)
RETURNS void AS $$
DECLARE
  v_admin_id uuid;
BEGIN
  -- التحقق من صلاحية التوكن
  SELECT id INTO v_admin_id
  FROM admin_sessions
  WHERE token = p_token
    AND expires_at > now()
    AND is_active = true;

  IF v_admin_id IS NULL THEN
    RAISE EXCEPTION 'جلسة غير صالحة أو منتهية';
  END IF;

  -- التحقق من كلمة المرور الحالية
  IF NOT EXISTS (
    SELECT 1 FROM admin_accounts
    WHERE id = v_admin_id
      AND password = crypt(p_current_password, password)
  ) THEN
    RAISE EXCEPTION 'كلمة المرور الحالية غير صحيحة';
  END IF;

  -- تحديث كلمة المرور
  UPDATE admin_accounts
  SET password = crypt(p_new_password, gen_salt('bf')),
      updated_at = now()
  WHERE id = v_admin_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

CREATE OR REPLACE FUNCTION admin_update_account(
  p_token text,
  p_account_name text
)
RETURNS void AS $$
DECLARE
  v_admin_id uuid;
BEGIN
  -- التحقق من صلاحية التوكن
  SELECT id INTO v_admin_id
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
