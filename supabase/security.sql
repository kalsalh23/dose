-- دوال تغيير كلمة المرور والحساب للوحة الإدارة
-- شغّل هذا السكربت في Supabase Dashboard → SQL Editor

-- تأكد من تفعيل pgcrypto للدوال التشفيرية (sha256)
create extension if not exists pgcrypto;

-- جداول المسؤولين والجلسات (تُنشأ إن لم تكن موجودة)
create table if not exists public.admin_users (
  id            serial primary key,
  username      text not null unique,
  password_hash text not null,
  role          text not null default 'owner',
  created_at    timestamptz not null default now()
);

create table if not exists public.admin_sessions (
  id         serial primary key,
  admin_id   integer not null references public.admin_users(id) on delete cascade,
  token      uuid not null unique default gen_random_uuid(),
  created_at timestamptz not null default now()
);

-- دالة التحقق من صحة جلسة المسؤول (صالحة خلال 12 ساعة)
create or replace function public._valid_admin(p_token uuid)
returns boolean
language sql
stable security definer
set search_path to public
as $function$
  select coalesce((
    select true
    from public.admin_sessions s
    join public.admin_users u on u.id = s.admin_id
    where s.token = p_token
      and s.created_at > now() - interval '12 hours'
  ), false);
$function$;

-- دالة تغيير كلمة المرور — تحدّث جدار password_hash في public.admin_users
create or replace function public.admin_change_password(
  p_token uuid,
  p_current_password text,
  p_new_password text
)
returns jsonb
language plpgsql
security definer
set search_path to public
as $$
declare
  a public.admin_users;
begin
  if not public._valid_admin(p_token) then raise exception 'unauthorized'; end if;
  select u.* into a from public.admin_users u
  join public.admin_sessions s on s.admin_id = u.id
  where s.token = p_token and s.created_at > now() - interval '12 hours';
  if a.id is null then raise exception 'unauthorized'; end if;
  if a.password_hash <> encode(extensions.digest('dose:' || p_current_password, 'sha256'), 'hex') then
    raise exception 'bad_credentials';
  end if;
  update public.admin_users
  set password_hash = encode(extensions.digest('dose:' || p_new_password, 'sha256'), 'hex')
  where id = a.id;
  return jsonb_build_object('ok', true);
end $$;

-- دالة تحديث اسم الحساب
create or replace function public.admin_update_account(
  p_token uuid,
  p_account_name text
)
returns jsonb
language plpgsql
security definer
set search_path to public
as $$
begin
  if not public._valid_admin(p_token) then raise exception 'unauthorized'; end if;
  update public.admin_users
  set username = btrim(p_account_name)
  where id = (
    select u.id from public.admin_users u
    join public.admin_sessions s on s.admin_id = u.id
    where s.token = p_token and s.created_at > now() - interval '12 hours'
  );
  return jsonb_build_object('ok', true);
end $$;

-- دالة تسجيل الخروج
create or replace function public.admin_logout(p_token uuid)
returns jsonb
language plpgsql
security definer
set search_path to public
as $$
begin
  if not public._valid_admin(p_token) then raise exception 'unauthorized'; end if;
  delete from public.admin_sessions where token = p_token;
  return jsonb_build_object('ok', true);
end $$;

-- دالة تسجيل الدخول — تزامن مع النظام الحقيقي
create or replace function public.admin_login(p_username text, p_password text)
returns jsonb
language plpgsql
security definer
set search_path to public
as $$
declare a public.admin_users; tok uuid;
begin
  select * into a from public.admin_users where username = btrim(p_username);
  if a is null or a.password_hash <> encode(extensions.digest('dose:' || p_password, 'sha256'), 'hex') then
    raise exception 'bad_credentials';
  end if;
  insert into public.admin_sessions (admin_id) values (a.id) returning token into tok;
  return jsonb_build_object('token', tok, 'username', a.username, 'role', a.role);
end $$;

grant execute on function public.admin_change_password(uuid, text, text) to anon, authenticated;
grant execute on function public.admin_update_account(uuid, text) to anon, authenticated;
grant execute on function public.admin_logout(uuid) to anon, authenticated;
grant execute on function public.admin_login(text, text) to anon, authenticated;
