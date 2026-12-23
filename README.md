# Diagnostic Center Software — ডায়াগনস্টিক সেন্টার সফটওয়্যার

Single-file Bengali diagnostic center / clinic management software with
**signup/login, role-based access, Supabase database sync and security layers**,
hosted free on GitHub Pages.

## Features
- **Login / Signup** (Bengali): email + password, name, role
  (manager / reception / doctor / nurse / partner), clinic name.
  Role অনুযায়ী শুধু দরকারি ট্যাব দেখা যায়।
- **👑 Super Admin + staff approval**: কেউ admin হিসেবে সাইনআপ করতে
  পারে না। মালিক একবারের গোপন সেটআপ কোড দিয়ে একমাত্র Super Admin
  হন; বাকি সব অ্যাকাউন্ট **Pending** থাকে — মালিক 👑 ইউজার অনুমোদন
  ট্যাব থেকে অনুমোদন না দিলে কোনো রোগীর ডেটা দেখা যায় না।
- **Forgot password**: "পাসওয়ার্ড ভুলে গেছেন?" → ইমেইলে রিসেট লিংক →
  নতুন পাসওয়ার্ড সেট করার স্ক্রিন।
- Dashboard: today's patients, income, expense, profit, follow-ups, partner share
- Reception: patient entry, per-doctor token serial, multi-test select
  (blood + X-Ray + USG together), bill/due, test catalogue with price & costing
- Doctor: visiting schedule, digital prescription history, test orders, follow-up
- Nurse: duty log from phone — visit, medicine, injection, advice, vitals
- Report: result entry, print / PDF
- Billing: patient A-to-Z voucher, advance/partial/final payments
  (cash / bKash / Nagad / bank / card), discharge
- Accounts: daily income/expense ledger
- Partner: share % profit split, commission, referred-patient discount
- Emergency token: warning banner on every dashboard until resolved
- Audit log: logins and important actions recorded (Partner tab)
- JSON backup download/restore (Partner tab)

## Security layers
- 🤖 Bot check: honeypot field + math captcha + minimum form-fill time
- 🔒 Login rate limit: 5 failed attempts = 5-minute lockout
- 🔑 Password: minimum 8 characters, letters + numbers, strength meter
- 🛡️ XSS: all user input is HTML-escaped before display
- ⏰ Session timeout: auto-logout after 30 minutes of inactivity
- 🗄️ Supabase Row Level Security: only **approved** staff can read/write
  the one shared clinic row (owned by the Super Admin); pending,
  rejected or deactivated accounts get nothing, even with the anon key
- 👑 One-time Super Admin setup code: only its SHA-256 hash is in the
  database (`app_config`, no public read); a successful claim burns it
- ⚠️ Never put the Supabase `service_role` key in `index.html`

## Full database version — Supabase setup (free, ~5 minutes)
1. https://supabase.com → **Start your project** → sign up (free) →
   **New project** (name: `diagnostic-center`, set a strong DB password,
   region: Singapore / Mumbai).
2. **SQL Editor → New query** → paste all of
   [`supabase-setup.sql`](supabase-setup.sql) → **Run**, then paste all of
   [`supabase-security-v2.sql`](supabase-security-v2.sql) → **Run**
   (profiles, approval, Super Admin claim, shared-row policies).
   ⚠️ Run the v2 SQL **before** uploading the new `index.html`.
3. **Authentication → Providers → Email** → turn **Confirm email ON**
   (new users must verify their email before first login).
4. **Authentication → URL Configuration**:
   - Site URL: `https://<username>.github.io/<repo>/`
   - Redirect URLs: add the same URL (needed for password-reset links).
5. **Settings → API** → copy **Project URL** and **anon public** key.
6. Open `index.html`, find `const CONFIG={...}` at the top of the script,
   paste the URL and anon key, save, and upload to GitHub.
7. Owner: sign up on the live site, confirm email, log in → the
   **Super Admin setup** screen appears → enter the private one-time
   setup code (kept outside git, never in this repo). You become the
   only Super Admin; the code is permanently disabled.
8. Staff sign up with their own email/role and stay **Pending**.
   Owner approves them in the **👑 ইউজার অনুমোদন** tab (change role,
   reject, or deactivate anytime). Approved staff share the same
   clinic data live across devices (reception → doctor → nurse →
   partner); pending accounts see no patient data at all.

## Demo mode
If `CONFIG` is left empty, the app runs in demo mode: signup/login works
locally and data stays in that one browser (localStorage) — a yellow
banner says so. Do not enter real patient data in demo mode.

## Deploy on GitHub Pages
1. Create a GitHub repository.
2. Upload `index.html` (and this README + `supabase-setup.sql`) to the root.
3. Settings → Pages → Source: Deploy from a branch → `main` / `(root)` → Save.
4. Live link: `https://<username>.github.io/<repo>/`

## 👑 SaaS mode — Platform Super Admin (v3)
The product owner (Sanns) is the **Platform Super Admin** (claimed once
with the private v2 setup code — unchanged). Only he sees the
**👑 SaaS Admin** tab and can sell/control access per clinic:

- **Create clinic**: name, clinic code (slug), Clinic Admin email,
  plan (**monthly** with months + monthly fee, **permanent/lifetime**,
  or trial), payment note (bKash/bank/txn).
  - Admin email already signed up → access granted instantly.
  - Not yet → invite stored; signing up with that email automatically
    becomes that clinic's **Clinic Admin** (approved, own clinic only).
- **Staff**: sign up with the **clinic code** → Pending in that clinic →
  the Clinic Admin approves them in 👑 ইউজার অনুমোদন (clinic admins
  cannot grant admin roles or see other clinics).
- **Dashboard**: total/active/expired clinics, expiring within 7 days,
  estimated monthly revenue (MRR), permanent count.
- **Control per clinic**: open/view its data, extend +1 month / +1 year
  (renewal extends from current expiry), switch monthly ⇄ permanent,
  suspend/activate, change Clinic Admin email. Every paid extension is
  recorded in `subscription_payments`.
- **Enforcement (RLS, not just UI)**: expired or suspended clinic →
  its admin/staff cannot read/write any patient data and see a renewal
  screen; data is never deleted. Platform Super Admin always bypasses.

### SQL run order (Supabase SQL Editor, each once, in order)
1. `supabase-setup.sql`
2. `supabase-security-v2.sql` (profiles, approval, setup-code claim)
3. `supabase-security-v3-saas.sql` (clinics, subscriptions, clinic_id,
   scoped approval, expiry/suspend RLS)
4. Then upload the new `index.html`.

Existing v2 single-clinic data is migrated automatically: a permanent
`main-clinic` is created for the claimed Super Admin and the old shared
row/staff are attached to it.
