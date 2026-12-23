-- ============================================================
-- Diagnostic Center Software — SECURITY v2
-- Super Admin claim (one-time setup code) + staff approval
-- + ONE shared clinic_data row for all approved staff.
--
-- Run ONCE in Supabase Dashboard -> SQL Editor -> New query.
-- Run this BEFORE uploading the new index.html.
-- Safe to re-run: policies/functions are replaced, data is kept.
-- NOTE: re-running does NOT reset a used setup code (see below).
-- ============================================================

-- ---------- 1) profiles: who is who, who is approved ----------
create table if not exists public.profiles (
  id             uuid primary key references auth.users(id) on delete cascade,
  email          text not null default '',
  name           text not null default '',
  clinic         text not null default '',
  role           text not null default 'reception'
                 check (role in ('super_admin','manager','reception','doctor','nurse','partner')),
  approved       boolean not null default false,
  is_super_admin boolean not null default false,
  active         boolean not null default true,
  approved_by    uuid references auth.users(id) on delete set null,
  approved_at    timestamptz,
  created_at     timestamptz not null default now()
);
alter table public.profiles enable row level security;

-- ---------- 2) app_config: secrets, NO public access at all ----------
-- RLS on + zero policies = anon/authenticated can read/write NOTHING.
-- Only security-definer functions below can touch it.
create table if not exists public.app_config (
  key   text primary key,
  value text not null
);
alter table public.app_config enable row level security;
revoke all on public.app_config from anon, authenticated;

-- One-time setup code, stored ONLY as SHA-256 hash of the
-- normalised code (uppercase, dashes/spaces removed).
-- The plain code was given to the owner privately; it is not
-- in this file, index.html, README or git.
-- "do nothing" = re-running this file never revives a used code.
insert into public.app_config(key, value)
values ('setup_code_hash', '5323cea0f6bf14b370d21d01108b286d1b83651edee5b9d0158ac1a937fcc3c5')
on conflict (key) do nothing;

-- ---------- 3) helper functions (security definer, no RLS recursion) ----------
create or replace function public.is_super_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select p.is_super_admin and p.approved and p.active
                   from public.profiles p where p.id = auth.uid()), false)
$$;

create or replace function public.is_approved_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select p.approved and p.active
                   from public.profiles p where p.id = auth.uid()), false)
$$;

-- The single shared clinic row belongs to the Super Admin.
create or replace function public.clinic_owner_id()
returns uuid language sql stable security definer set search_path = public as $$
  select p.id from public.profiles p
  where p.is_super_admin and p.approved and p.active
  order by p.created_at limit 1
$$;

create or replace function public.super_admin_claimed()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where is_super_admin)
$$;

-- ---------- 4) auto-create a PENDING profile on every signup ----------
-- Public signup can never choose admin/super_admin: any such
-- metadata is downgraded to 'reception', approved stays false.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_role text := coalesce(new.raw_user_meta_data->>'role','reception');
begin
  if v_role not in ('manager','reception','doctor','nurse','partner') then
    v_role := 'reception';
  end if;
  insert into public.profiles(id, email, name, clinic, role, approved, is_super_admin, active)
  values (new.id, coalesce(new.email,''),
          coalesce(new.raw_user_meta_data->>'name',''),
          coalesce(new.raw_user_meta_data->>'clinic',''),
          v_role, false, false, true)
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Backfill: existing accounts (incl. any earlier "admin" signup)
-- become PENDING profiles. They keep NO access until approved,
-- and the real owner claims Super Admin with the setup code.
insert into public.profiles(id, email, name, clinic, role, approved, is_super_admin, active)
select u.id, coalesce(u.email,''),
       coalesce(u.raw_user_meta_data->>'name',''),
       coalesce(u.raw_user_meta_data->>'clinic',''),
       case when u.raw_user_meta_data->>'role' in ('manager','reception','doctor','nurse','partner')
            then u.raw_user_meta_data->>'role' else 'reception' end,
       false, false, true
from auth.users u
on conflict (id) do nothing;

-- ---------- 5) profiles RLS ----------
drop policy if exists "profiles: select own or super" on public.profiles;
drop policy if exists "profiles: insert own pending"  on public.profiles;
drop policy if exists "profiles: super updates"       on public.profiles;

-- See own profile; Super Admin sees everyone (approval panel).
create policy "profiles: select own or super" on public.profiles
  for select to authenticated
  using (id = auth.uid() or public.is_super_admin());

-- Self-insert only as pending, never approved, never super admin.
create policy "profiles: insert own pending" on public.profiles
  for insert to authenticated
  with check (id = auth.uid() and approved = false and is_super_admin = false
              and role in ('manager','reception','doctor','nurse','partner'));

-- Only Super Admin may update profiles directly (RPCs below are
-- the app's normal path and re-check this).
create policy "profiles: super updates" on public.profiles
  for update to authenticated
  using (public.is_super_admin())
  with check (public.is_super_admin());
-- No delete policy: nobody deletes profiles via the API.

-- ---------- 6) RPC: claim Super Admin with one-time setup code ----------
create or replace function public.claim_super_admin(p_code text)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v_norm text := upper(regexp_replace(coalesce(p_code,''), '[^A-Za-z0-9]', '', 'g'));
  v_hash text;
begin
  if auth.uid() is null then raise exception 'login required'; end if;
  if exists (select 1 from public.profiles where is_super_admin) then
    raise exception 'super admin already claimed';
  end if;
  select value into v_hash from public.app_config where key = 'setup_code_hash';
  if v_hash is null or v_hash = 'USED' then
    raise exception 'setup code already used';
  end if;
  if encode(sha256(convert_to(v_norm,'UTF8')),'hex') <> v_hash then
    raise exception 'wrong setup code';
  end if;
  -- Make sure a profile row exists, then promote THIS user only.
  insert into public.profiles(id, email, role, approved, is_super_admin, active)
  select u.id, coalesce(u.email,''), 'super_admin', true, true, true
  from auth.users u where u.id = auth.uid()
  on conflict (id) do update
    set role = 'super_admin', approved = true, is_super_admin = true,
        active = true, approved_by = auth.uid(), approved_at = now();
  -- Burn the code forever.
  update public.app_config set value = 'USED' where key = 'setup_code_hash';
  return true;
end $$;

-- ---------- 7) RPCs: Super Admin approves / rejects / deactivates ----------
create or replace function public.approve_user(p_user uuid, p_role text, p_approved boolean)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'only super admin'; end if;
  if p_role not in ('manager','reception','doctor','nurse','partner') then
    raise exception 'invalid role';
  end if;
  update public.profiles
     set role = p_role, approved = p_approved,
         approved_by = auth.uid(),
         approved_at = case when p_approved then now() else null end
   where id = p_user and is_super_admin = false;
  if not found then raise exception 'user not found or is super admin'; end if;
  return true;
end $$;

create or replace function public.set_user_active(p_user uuid, p_active boolean)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'only super admin'; end if;
  update public.profiles set active = p_active
   where id = p_user and is_super_admin = false;
  if not found then raise exception 'user not found or is super admin'; end if;
  return true;
end $$;

-- RPCs: authenticated only, never anon/public.
revoke execute on function public.claim_super_admin(text)        from public, anon;
revoke execute on function public.approve_user(uuid,text,boolean) from public, anon;
revoke execute on function public.set_user_active(uuid,boolean)   from public, anon;
revoke execute on function public.super_admin_claimed()           from public, anon;
revoke execute on function public.clinic_owner_id()               from public, anon;
grant execute on function public.claim_super_admin(text)          to authenticated;
grant execute on function public.approve_user(uuid,text,boolean)  to authenticated;
grant execute on function public.set_user_active(uuid,boolean)    to authenticated;
grant execute on function public.super_admin_claimed()            to authenticated;
grant execute on function public.clinic_owner_id()                to authenticated;

-- ---------- 8) clinic_data: ONE shared row, approved staff only ----------
-- (table created by supabase-setup.sql; created here too if missing)
create table if not exists public.clinic_data (
  id         bigint generated always as identity primary key,
  owner_id   uuid not null unique references auth.users(id) on delete cascade,
  data       jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.clinic_data enable row level security;

-- Drop v1 per-user policies and any previous v2 policies.
drop policy if exists "own data: select" on public.clinic_data;
drop policy if exists "own data: insert" on public.clinic_data;
drop policy if exists "own data: update" on public.clinic_data;
drop policy if exists "own data: delete" on public.clinic_data;
drop policy if exists "clinic: approved select" on public.clinic_data;
drop policy if exists "clinic: approved insert" on public.clinic_data;
drop policy if exists "clinic: approved update" on public.clinic_data;
drop policy if exists "clinic: super delete"    on public.clinic_data;

-- Approved staff read the Super Admin's row — and only that row.
-- A pending/rejected/deactivated account reads nothing, even
-- though it can log in. A stranger's own row is never visible.
create policy "clinic: approved select" on public.clinic_data
  for select to authenticated
  using (public.is_approved_staff() and owner_id = public.clinic_owner_id());

create policy "clinic: approved insert" on public.clinic_data
  for insert to authenticated
  with check (public.is_approved_staff() and owner_id = public.clinic_owner_id());

create policy "clinic: approved update" on public.clinic_data
  for update to authenticated
  using      (public.is_approved_staff() and owner_id = public.clinic_owner_id())
  with check (public.is_approved_staff() and owner_id = public.clinic_owner_id());

create policy "clinic: super delete" on public.clinic_data
  for delete to authenticated
  using (public.is_super_admin() and owner_id = auth.uid());

-- Realtime for the shared row (ignore error if already added).
do $$ begin
  alter publication supabase_realtime add table public.clinic_data;
exception when duplicate_object then null;
end $$;

-- ============================================================
-- After running:
--  1) Upload new index.html to GitHub.
--  2) Owner signs up / logs in -> "Super Admin setup" screen ->
--     enter the private one-time setup code -> becomes the only
--     Super Admin. Code is then permanently disabled.
--  3) Staff sign up (manager/reception/doctor/nurse/partner),
--     stay PENDING, owner approves them in the Users tab.
--  4) Keep Authentication -> Email -> "Confirm email" ON.
-- ============================================================
