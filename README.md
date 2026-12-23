# Diagnostic Center Software — ডায়াগনস্টিক সেন্টার সফটওয়্যার

Single-file Bengali diagnostic center / clinic management software with
**signup/login, role-based access, Supabase database sync and security layers**,
hosted free on GitHub Pages.

## Features
- **Login / Signup** (Bengali): email + password, name, role
  (admin / manager / reception / doctor / nurse / partner), clinic name.
  Role অনুযায়ী শুধু দরকারি ট্যাব দেখা যায়।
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
- 🗄️ Supabase Row Level Security: each user can only access their own
  clinic's data, even though the anon key is in the page
- ⚠️ Never put the Supabase `service_role` key in `index.html`

## Full database version — Supabase setup (free, ~5 minutes)
1. https://supabase.com → **Start your project** → sign up (free) →
   **New project** (name: `diagnostic-center`, set a strong DB password,
   region: Singapore / Mumbai).
2. **SQL Editor → New query** → paste all of
   [`supabase-setup.sql`](supabase-setup.sql) → **Run**.
   This creates the `clinic_data` table, RLS policies and realtime.
3. **Authentication → Providers → Email** → turn **Confirm email ON**
   (new users must verify their email before first login).
4. **Authentication → URL Configuration**:
   - Site URL: `https://<username>.github.io/<repo>/`
   - Redirect URLs: add the same URL (needed for password-reset links).
5. **Settings → API** → copy **Project URL** and **anon public** key.
6. Open `index.html`, find `const CONFIG={...}` at the top of the script,
   paste the URL and anon key, save, and upload to GitHub.
7. Open the live site, create the first account (role: admin),
   confirm the email, log in. Data now syncs to the database and
   updates live across devices (reception → doctor → nurse → partner).

> Note: each login account owns its own clinic data row. For one clinic
> shared by the whole team, either share the clinic account, or ask for
> the multi-staff clinic-sharing upgrade (clinic_id + staff invitations).

## Demo mode
If `CONFIG` is left empty, the app runs in demo mode: signup/login works
locally and data stays in that one browser (localStorage) — a yellow
banner says so. Do not enter real patient data in demo mode.

## Deploy on GitHub Pages
1. Create a GitHub repository.
2. Upload `index.html` (and this README + `supabase-setup.sql`) to the root.
3. Settings → Pages → Source: Deploy from a branch → `main` / `(root)` → Save.
4. Live link: `https://<username>.github.io/<repo>/`
