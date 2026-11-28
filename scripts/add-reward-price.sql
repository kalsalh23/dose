-- Add price_cents column to rewards table (for admin accounting/inventory purposes)
-- This price is NOT shown to customers, only used for sales reporting and inventory

-- BLOCK 1: Add price_cents column to rewards table
alter table public.rewards add column if not exists price_cents integer default 0;
comment on column public.rewards.price_cents is 'سعر المكافأة للجرد والمحاسبة (لا يظهر للزبون)';

-- BLOCK 2: Update admin_save_reward function to handle price_cents
drop function if exists public.admin_save_reward(uuid, jsonb);
create or replace function public.admin_save_reward(p_token uuid, p_reward jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id int := (p_reward->>'id')::int;
  v_expires timestamptz;
  v_days int;
  v_price int;
begin
  if not public._valid_admin(p_token) then raise exception 'unauthorized'; end if;
  if not public._is_owner(p_token) then raise exception 'unauthorized'; end if;

  -- تاريخ صلاحية المكافأة (اختياري)
  if p_reward->>'expires_at' is not null and btrim(p_reward->>'expires_at') <> '' then
    v_expires := (p_reward->>'expires_at')::timestamptz;
  else
    v_expires := null;
  end if;

  -- عدد أيام الاستبدال (Optional, default 7)
  if p_reward->>'redemption_days' is not null and btrim(p_reward->>'redemption_days') <> '' then
    v_days := greatest(1, (p_reward->>'redemption_days')::int);
  else
    v_days := 7;
  end if;

  -- سعر المكافأة للجرد (اختياري، افتراضي 0)
  if p_reward->>'price_cents' is not null and btrim(p_reward->>'price_cents') <> '' then
    v_price := greatest(0, (p_reward->>'price_cents')::int);
  else
    v_price := 0;
  end if;

  if v_id > 0 then
    update public.rewards set
      name_ar = p_reward->>'name_ar',
      name_en = coalesce(p_reward->>'name_en',''),
      image_url = coalesce(p_reward->>'image_url',''),
      points_cost = greatest(1,(p_reward->>'points_cost')::int),
      is_active = coalesce((p_reward->>'is_active')::boolean, true),
      sort_order = coalesce((p_reward->>'sort_order')::int, 0),
      expires_at = v_expires,
      redemption_days = v_days,
      price_cents = v_price
    where id = v_id;
  else
    insert into public.rewards (name_ar, name_en, image_url, points_cost, is_active, sort_order, expires_at, redemption_days, price_cents)
    values (p_reward->>'name_ar', coalesce(p_reward->>'name_en',''), coalesce(p_reward->>'image_url',''),
            greatest(1,(p_reward->>'points_cost')::int), coalesce((p_reward->>'is_active')::boolean,true),
            coalesce((p_reward->>'sort_order')::int,0), v_expires, v_days, v_price);
    v_id := lastval();
  end if;

  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
grant execute on function public.admin_save_reward(uuid, jsonb) to anon;

-- BLOCK 3: Update admin_list_rewards to include price_cents
drop function if exists public.admin_list_rewards(uuid);
create or replace function public.admin_list_rewards(p_token uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x.sort_order, x.id), '[]'::jsonb) from (
    select r.*, (select count(*) from public.reward_redemptions x2 where x2.reward_id = r.id) as redemptions_count
    from public.rewards r
  ) x where public._valid_admin(p_token);
$$;
grant execute on function public.admin_list_rewards(uuid) to anon;