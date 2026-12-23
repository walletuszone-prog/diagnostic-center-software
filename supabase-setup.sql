-- ============================================================
-- Diagnostic Center Software — Supabase database setup
-- Supabase Dashboard → SQL Editor → New query → এই পুরো ফাইল
-- পেস্ট করে Run করুন। একবারই চালাতে হবে।
-- ============================================================

-- ১) ক্লিনিকের সব ডেটা (JSON) রাখার টেবিল
create table if not exists public.clinic_data (
  id         bigint generated always as identity primary key,
  owner_id   uuid not null unique references auth.users (id) on delete cascade,
  data       jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

-- ২) Row Level Security চালু — এটাই আসল সুরক্ষা
alter table public.clinic_data enable row level security;

-- ৩) Policy: প্রতিটি ইউজার শুধু নিজের ক্লিনিকের ডেটাই
--    দেখতে / যোগ করতে / বদলাতে / মুছতে পারবে।
--    অন্য কারো ডেটা কেউ দেখতে পারবে না — anon key জানলেও না।
drop policy if exists "own data: select" on public.clinic_data;
drop policy if exists "own data: insert" on public.clinic_data;
drop policy if exists "own data: update" on public.clinic_data;
drop policy if exists "own data: delete" on public.clinic_data;

create policy "own data: select" on public.clinic_data
  for select to authenticated using (auth.uid() = owner_id);

create policy "own data: insert" on public.clinic_data
  for insert to authenticated with check (auth.uid() = owner_id);

create policy "own data: update" on public.clinic_data
  for update to authenticated
  using (auth.uid() = owner_id) with check (auth.uid() = owner_id);

create policy "own data: delete" on public.clinic_data
  for delete to authenticated using (auth.uid() = owner_id);

-- ৪) Realtime: অন্য ফোন/ডিভাইসে ডেটা বদলালে সাথে সাথে আপডেট
--    (ইমার্জেন্সি টোকেন ডাক্তারের ফোনে পৌঁছানোর জন্য জরুরি)
alter publication supabase_realtime add table public.clinic_data;

-- ============================================================
-- এরপর Dashboard-এ আরও যা চালু করবেন (README-তে বিস্তারিত):
--  • Authentication → Providers → Email → "Confirm email" ON
--  • Authentication → URL Configuration → Site URL ও
--    Redirect URLs-এ আপনার GitHub Pages লিংক বসান
--    (পাসওয়ার্ড রিসেট লিংকের জন্য দরকার)
--  • Authentication → Rate Limits / Bot Protection (hCaptcha)
--    চাইলে চালু করুন — অ্যাপে নিজস্ব বট চেকও আছে
-- ============================================================

-- ============================================================
-- ⚠️ SECURITY v2 (super admin + staff approval) চালাতে এরপর
-- supabase-security-v2.sql ফাইলটাও SQL Editor-এ চালান।
-- নতুন index.html আপলোডের আগেই v2 চালানো জরুরি।
-- ============================================================
