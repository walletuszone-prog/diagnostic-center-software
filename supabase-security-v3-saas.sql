-- ============================================================
-- Diagnostic Center Software — SaaS v3
-- Platform Super Admin (product owner) + many clinics,
-- each clinic: own admin, monthly/permanent subscription,
-- expiry/suspend enforcement in RLS (not just UI).
--
-- RUN ORDER: supabase-setup.sql -> supabase-security-v2.sql
--            -> THIS FILE -> then upload new index.html.
-- Safe to re-run. Does not reset the one-time setup code.
-- ============================================================

-- ---------- 1) clinics + subscription payment history ----------
create table if not exists public.clinics (
  id            uuid primary key default gen_random_uuid(),
  name          text not null,
  slug          text not null unique,
  admin_email   text not null default '',
  admin_id      uuid references auth.users(id) on delete set null,
  plan          text not null default 'monthly'
                check (plan in ('trial','monthly','permanent')),
  status        text not null default 'active'
                check (status in ('active','suspended')),
  monthly_fee   numeric not null default 0,
  expires_at    timestamptz,
  payment_note  text not null default '',
  created_by    uuid references auth.users(id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
alter table public.clinics enable row level security;

create table if not exists public.subscription_payments (
  id          bigint generated always as identity primary key,
  clinic_id   uuid not null references public.clinics(id) on delete cascade,
  amount      numeric not null default 0,
  months      int not null default 0,
  note        text not null default '',
  recorded_by uuid references auth.users(id) on delete set null,
  paid_at     timestamptz not null default now()
);
alter table public.subscription_payments enable row level security;

-- ---------- 2) profiles: add clinic_id + clinic_admin role ----------
alter table public.profiles add column if not exists clinic_id uuid
  references public.clinics(id) on delete set null;
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check
  check (role in ('super_admin','clinic_admin','manager','reception','doctor','nurse','partner'));

-- ---------- 3) clinic_data: one row per clinic ----------
alter table public.clinic_data add column if not exists clinic_id uuid
  references public.clinics(id) on delete cascade;
create unique index if not exists clinic_data_clinic_id_key
  on public.clinic_data(clinic_id) where clinic_id is not null;
-- owner_id becomes legacy/optional (kept for v2 compatibility)
alter table public.clinic_data alter column owner_id drop not null;

-- Migrate existing single-clinic (v2) data: create a permanent
-- clinic for the claimed Super Admin and attach the old row.
do $$
declare v_super uuid; v_clinic uuid;
begin
  select id into v_super from public.profiles
   where is_super_admin order by created_at limit 1;
  if v_super is not null and not exists (select 1 from public.clinics) then
    insert into public.clinics(name,slug,admin_email,admin_id,plan,status,expires_at,created_by)
    select coalesce(nullif(p.clinic,''),'আমার ডায়াগনস্টিক সেন্টার'),
           'main-clinic', p.email, p.id, 'permanent','active', null, p.id
      from public.profiles p where p.id=v_super
    returning id into v_clinic;
    update public.clinic_data set clinic_id=v_clinic
     where owner_id=v_super and clinic_id is null;
    update public.profiles set clinic_id=v_clinic
     where clinic_id is null and approved and is_super_admin=false;
  end if;
end $$;

-- ---------- 4) helpers ----------
create or replace function public.is_platform_super_admin()
returns boolean language sql stable security definer set search_path=public as $$
  select public.is_super_admin() $$;

create or replace function public.my_clinic_id()
returns uuid language sql stable security definer set search_path=public as $$
  select clinic_id from public.profiles where id=auth.uid() $$;

create or replace function public.is_clinic_admin_of(p_clinic uuid)
returns boolean language sql stable security definer set search_path=public as $$
  select coalesce((select role='clinic_admin' and approved and active
                     and clinic_id=p_clinic
                   from public.profiles where id=auth.uid()),false) $$;

create or replace function public.clinic_is_active(p_clinic uuid)
returns boolean language sql stable security definer set search_path=public as $$
  select coalesce((select status='active'
                     and (plan='permanent' or expires_at is null or expires_at>now())
                   from public.clinics where id=p_clinic),false) $$;

-- Who may touch a clinic's patient data:
-- platform Super Admin always; otherwise approved+active member
-- of THAT clinic AND subscription active/not expired.
create or replace function public.can_access_clinic(p_clinic uuid)
returns boolean language sql stable security definer set search_path=public as $$
  select public.is_super_admin() or coalesce((
    select p.approved and p.active and p.clinic_id=p_clinic
           and public.clinic_is_active(p_clinic)
    from public.profiles p where p.id=auth.uid()),false) $$;

-- ---------- 5) signup trigger: clinic-code join + admin invite ----------
-- metadata: role (never admin), clinic_code (slug, optional).
-- If the email is a clinic's invited admin_email and that clinic
-- has no admin yet -> becomes its clinic_admin, approved.
-- Else if clinic_code matches -> pending member of that clinic,
-- waiting for that clinic's admin approval.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path=public as $$
declare
  v_role text := coalesce(new.raw_user_meta_data->>'role','reception');
  v_code text := lower(trim(coalesce(new.raw_user_meta_data->>'clinic_code','')));
  v_clinic public.clinics%rowtype;
begin
  if v_role not in ('manager','reception','doctor','nurse','partner') then
    v_role := 'reception';
  end if;
  select * into v_clinic from public.clinics
   where lower(admin_email)=lower(coalesce(new.email,''))
     and admin_id is null
   order by created_at limit 1;
  if found then
    insert into public.profiles(id,email,name,clinic,role,approved,is_super_admin,active,clinic_id,approved_at)
    values (new.id,coalesce(new.email,''),
            coalesce(new.raw_user_meta_data->>'name',''),v_clinic.name,
            'clinic_admin',true,false,true,v_clinic.id,now())
    on conflict (id) do update set role='clinic_admin',approved=true,
            clinic_id=v_clinic.id,clinic=v_clinic.name,approved_at=now();
    update public.clinics set admin_id=new.id,updated_at=now() where id=v_clinic.id;
    return new;
  end if;
  select * into v_clinic from public.clinics where slug=v_code limit 1;
  insert into public.profiles(id,email,name,clinic,role,approved,is_super_admin,active,clinic_id)
  values (new.id,coalesce(new.email,''),
          coalesce(new.raw_user_meta_data->>'name',''),
          coalesce(new.raw_user_meta_data->>'clinic',''),
          v_role,false,false,true,v_clinic.id)
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------- 6) RLS: clinics / payments / profiles / clinic_data ----------
drop policy if exists "clinics: super all" on public.clinics;
drop policy if exists "clinics: member select" on public.clinics;
create policy "clinics: super all" on public.clinics
  for all to authenticated
  using (public.is_super_admin()) with check (public.is_super_admin());
create policy "clinics: member select" on public.clinics
  for select to authenticated
  using (id = public.my_clinic_id());

drop policy if exists "payments: super all" on public.subscription_payments;
drop policy if exists "payments: clinic admin select" on public.subscription_payments;
create policy "payments: super all" on public.subscription_payments
  for all to authenticated
  using (public.is_super_admin()) with check (public.is_super_admin());
create policy "payments: clinic admin select" on public.subscription_payments
  for select to authenticated
  using (public.is_clinic_admin_of(clinic_id));

drop policy if exists "profiles: select own or super" on public.profiles;
drop policy if exists "profiles: insert own pending" on public.profiles;
drop policy if exists "profiles: super updates" on public.profiles;
drop policy if exists "profiles: select scoped" on public.profiles;
drop policy if exists "profiles: super or clinic admin updates" on public.profiles;
-- own profile; platform super sees all; clinic admin sees own clinic only
create policy "profiles: select scoped" on public.profiles
  for select to authenticated
  using (id=auth.uid() or public.is_super_admin()
         or (clinic_id is not null and public.is_clinic_admin_of(clinic_id)));
create policy "profiles: insert own pending" on public.profiles
  for insert to authenticated
  with check (id=auth.uid() and approved=false and is_super_admin=false
              and role in ('manager','reception','doctor','nurse','partner'));
create policy "profiles: super or clinic admin updates" on public.profiles
  for update to authenticated
  using (public.is_super_admin()
         or (clinic_id is not null and public.is_clinic_admin_of(clinic_id)
             and is_super_admin=false))
  with check (public.is_super_admin()
         or (clinic_id is not null and public.is_clinic_admin_of(clinic_id)
             and is_super_admin=false and role<>'clinic_admin'));

drop policy if exists "clinic: approved select" on public.clinic_data;
drop policy if exists "clinic: approved insert" on public.clinic_data;
drop policy if exists "clinic: approved update" on public.clinic_data;
drop policy if exists "clinic: super delete" on public.clinic_data;
drop policy if exists "saas: clinic select" on public.clinic_data;
drop policy if exists "saas: clinic insert" on public.clinic_data;
drop policy if exists "saas: clinic update" on public.clinic_data;
drop policy if exists "saas: super delete" on public.clinic_data;
create policy "saas: clinic select" on public.clinic_data
  for select to authenticated using (public.can_access_clinic(clinic_id));
create policy "saas: clinic insert" on public.clinic_data
  for insert to authenticated with check (public.can_access_clinic(clinic_id));
create policy "saas: clinic update" on public.clinic_data
  for update to authenticated
  using (public.can_access_clinic(clinic_id))
  with check (public.can_access_clinic(clinic_id));
create policy "saas: super delete" on public.clinic_data
  for delete to authenticated using (public.is_super_admin());

-- ---------- 7) RPCs: platform Super Admin clinic management ----------
create or replace function public.create_clinic(
  p_name text, p_slug text, p_admin_email text, p_plan text,
  p_months int, p_fee numeric, p_note text)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_id uuid; v_admin uuid; v_exp timestamptz;
begin
  if not public.is_super_admin() then raise exception 'only platform super admin'; end if;
  if p_plan not in ('trial','monthly','permanent') then raise exception 'invalid plan'; end if;
  v_exp := case when p_plan='permanent' then null
                else now() + make_interval(months=>greatest(coalesce(p_months,1),1)) end;
  insert into public.clinics(name,slug,admin_email,plan,status,monthly_fee,expires_at,payment_note,created_by)
  values (trim(p_name), lower(regexp_replace(trim(p_slug),'[^a-z0-9-]+','-','g')),
          lower(trim(coalesce(p_admin_email,''))), p_plan,'active',
          coalesce(p_fee,0), v_exp, coalesce(p_note,''), auth.uid())
  returning id into v_id;
  if coalesce(p_fee,0)>0 or coalesce(p_months,0)>0 then
    insert into public.subscription_payments(clinic_id,amount,months,note,recorded_by)
    values (v_id, coalesce(p_fee,0)*greatest(coalesce(p_months,0),0),
            coalesce(p_months,0), coalesce(p_note,''), auth.uid());
  end if;
  -- admin already signed up? grant immediately; else invite by email
  select id into v_admin from public.profiles
   where lower(email)=lower(trim(coalesce(p_admin_email,'')))
     and is_super_admin=false limit 1;
  if v_admin is not null then
    update public.profiles set role='clinic_admin',approved=true,active=true,
           clinic_id=v_id,clinic=trim(p_name),approved_by=auth.uid(),approved_at=now()
     where id=v_admin;
    update public.clinics set admin_id=v_admin where id=v_id;
  end if;
  return v_id;
end $$;

-- Extend / renew / suspend / permanent / fee / note (super only).
-- p_months>0 extends from max(now, current expiry).
create or replace function public.update_clinic_subscription(
  p_clinic uuid, p_plan text, p_months int, p_status text,
  p_fee numeric, p_note text)
returns boolean language plpgsql security definer set search_path=public as $$
declare v public.clinics%rowtype;
begin
  if not public.is_super_admin() then raise exception 'only platform super admin'; end if;
  select * into v from public.clinics where id=p_clinic;
  if not found then raise exception 'clinic not found'; end if;
  update public.clinics set
    plan=coalesce(nullif(p_plan,''),plan),
    status=coalesce(nullif(p_status,''),status),
    monthly_fee=coalesce(p_fee,monthly_fee),
    payment_note=coalesce(p_note,payment_note),
    expires_at=case
      when coalesce(nullif(p_plan,''),plan)='permanent' then null
      when coalesce(p_months,0)>0 then
        greatest(now(),coalesce(expires_at,now())) + make_interval(months=>p_months)
      else expires_at end,
    updated_at=now()
  where id=p_clinic;
  if coalesce(p_months,0)>0 then
    insert into public.subscription_payments(clinic_id,amount,months,note,recorded_by)
    values (p_clinic, coalesce(p_fee,v.monthly_fee)*p_months, p_months,
            coalesce(p_note,''), auth.uid());
  end if;
  return true;
end $$;

create or replace function public.assign_clinic_admin(p_clinic uuid, p_email text)
returns boolean language plpgsql security definer set search_path=public as $$
declare v_admin uuid; v_name text;
begin
  if not public.is_super_admin() then raise exception 'only platform super admin'; end if;
  select name into v_name from public.clinics where id=p_clinic;
  if v_name is null then raise exception 'clinic not found'; end if;
  update public.clinics set admin_email=lower(trim(p_email)),updated_at=now()
   where id=p_clinic;
  select id into v_admin from public.profiles
   where lower(email)=lower(trim(p_email)) and is_super_admin=false limit 1;
  if v_admin is not null then
    update public.profiles set role='clinic_admin',approved=true,active=true,
           clinic_id=p_clinic,clinic=v_name,approved_by=auth.uid(),approved_at=now()
     where id=v_admin;
    update public.clinics set admin_id=v_admin where id=p_clinic;
    return true;
  end if;
  return false; -- invited: auto-granted on that email's signup
end $$;

-- ---------- 8) RPCs: approval scoped to clinic ----------
-- Platform super: any user, any staff role incl clinic_admin.
-- Clinic admin: only own-clinic staff, never clinic_admin/super.
create or replace function public.approve_user(p_user uuid, p_role text, p_approved boolean)
returns boolean language plpgsql security definer set search_path=public as $$
declare v_clinic uuid;
begin
  select clinic_id into v_clinic from public.profiles where id=p_user;
  if public.is_super_admin() then
    if p_role not in ('clinic_admin','manager','reception','doctor','nurse','partner') then
      raise exception 'invalid role'; end if;
  elsif v_clinic is not null and public.is_clinic_admin_of(v_clinic) then
    if p_role not in ('manager','reception','doctor','nurse','partner') then
      raise exception 'clinic admin cannot grant admin role'; end if;
  else raise exception 'not allowed'; end if;
  update public.profiles set role=p_role,approved=p_approved,
         approved_by=auth.uid(),
         approved_at=case when p_approved then now() else null end
   where id=p_user and is_super_admin=false;
  if not found then raise exception 'user not found or is super admin'; end if;
  return true;
end $$;

create or replace function public.set_user_active(p_user uuid, p_active boolean)
returns boolean language plpgsql security definer set search_path=public as $$
declare v_clinic uuid;
begin
  select clinic_id into v_clinic from public.profiles where id=p_user;
  if not (public.is_super_admin()
          or (v_clinic is not null and public.is_clinic_admin_of(v_clinic))) then
    raise exception 'not allowed'; end if;
  update public.profiles set active=p_active
   where id=p_user and is_super_admin=false;
  if not found then raise exception 'user not found or is super admin'; end if;
  return true;
end $$;

-- Super assigns an unassigned/pending user to a clinic.
create or replace function public.assign_user_clinic(p_user uuid, p_clinic uuid)
returns boolean language plpgsql security definer set search_path=public as $$
begin
  if not public.is_super_admin() then raise exception 'only platform super admin'; end if;
  update public.profiles p set clinic_id=p_clinic,
         clinic=(select name from public.clinics where id=p_clinic)
   where p.id=p_user and p.is_super_admin=false;
  if not found then raise exception 'user not found'; end if;
  return true;
end $$;

revoke execute on function public.create_clinic(text,text,text,text,int,numeric,text) from public,anon;
revoke execute on function public.update_clinic_subscription(uuid,text,int,text,numeric,text) from public,anon;
revoke execute on function public.assign_clinic_admin(uuid,text) from public,anon;
revoke execute on function public.assign_user_clinic(uuid,uuid) from public,anon;
grant execute on function public.create_clinic(text,text,text,text,int,numeric,text) to authenticated;
grant execute on function public.update_clinic_subscription(uuid,text,int,text,numeric,text) to authenticated;
grant execute on function public.assign_clinic_admin(uuid,text) to authenticated;
grant execute on function public.assign_user_clinic(uuid,uuid) to authenticated;

do $$ begin
  alter publication supabase_realtime add table public.clinic_data;
exception when duplicate_object then null; end $$;

-- ============================================================
-- HOW IT WORKS
-- 1) Sanns claims Platform Super Admin with the v2 one-time
--    setup code (unchanged). Only he sees the SaaS panel.
-- 2) SaaS panel -> create clinic (name, code/slug, admin email,
--    monthly months+fee OR permanent, payment note).
--    - Admin email already signed up: granted instantly.
--    - Not yet: invite stored; that email's signup auto-becomes
--      clinic_admin (approved) of only that clinic.
-- 3) Staff sign up with the clinic code -> pending in that
--    clinic -> clinic admin approves in Users tab.
-- 4) Expired/suspended clinic: RLS blocks all patient data for
--    its staff/admin (renewal screen in app); Super Admin bypass.
-- ============================================================
