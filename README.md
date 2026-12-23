# Diagnostic Center Software

Single-file Bengali diagnostic center / clinic management software for GitHub Pages.

## Features
- Dashboard: today's patients, income, expense, profit, follow-ups, partner share
- Reception: patient entry, serial, bill/due, test catalogue (Blood, Pathology, X-Ray, USG, ECG) with price & costing in BDT
- Doctor: visiting schedule, test orders, follow-up date, call/WhatsApp
- Nurse: daily shift updates & vitals from phone
- Report: result entry, print / PDF download
- Accounts: daily income/expense ledger
- Partner: share % profit split (daily/monthly), JSON backup download/restore

Data is stored in browser localStorage. Use Partner tab backup regularly.

## Deploy on GitHub Pages
1. Create a GitHub repository.
2. Upload `index.html` to the repository root.
3. Settings → Pages → Source: Deploy from a branch → `main` / `(root)` → Save.
4. Live link: `https://<username>.github.io/<repo>/`
