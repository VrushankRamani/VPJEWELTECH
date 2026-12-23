# Supabase Project Setup Guide — VP Silver Wholesale

> **Security Rule:** NEVER paste your `service_role` key into Flutter code, `.env` files committed to Git, or client builds. Only use the **Project URL** and the **publishable / `anon` key**.

---

## 1. Create a Free Supabase Project
1. Go to https://supabase.com and sign in.
2. Create a new organization & project (free tier is fine for college/MVP testing).
3. Wait for PostgreSQL provisioning to complete.

## 2. Apply the Versioned SQL Migrations
Open **SQL Editor** in the Supabase Dashboard (or use the Supabase CLI) and run these files in exact order:
1. `supabase/migrations/202612220001_phase7_schema.sql`
2. `supabase/migrations/202612220002_phase7_rls_and_rpcs.sql`

Confirm **every** business-owned table shows **RLS enabled** under **Table Editor / Policies**.

## 3. Configure Authentication
1. Go to **Authentication → Providers → Email**.
2. Enable Email/Password sign-in.
3. For quick local testing, optionally disable email confirmation in **dev projects only** (re-enable before production!).
4. Under **Authentication → URL Configuration**, add your redirect URLs if testing password reset deep links.

## 4. Run the Flutter App with Build-Time Credentials
Copy `.env.example` to your local untracked setup (do NOT commit real keys), then run with `--dart-define`:

### Windows Desktop
```powershell
flutter run -d windows `
  --dart-define=SUPABASE_URL=https://YOUR-PROJECT.supabase.co `
  --dart-define=SUPABASE_ANON_KEY=YOUR_PUBLIC_ANON_KEY
```

### Android
```powershell
flutter run -d android `
  --dart-define=SUPABASE_URL=https://YOUR-PROJECT.supabase.co `
  --dart-define=SUPABASE_ANON_KEY=YOUR_PUBLIC_ANON_KEY
```

### Local-Only Mode (No Cloud Needed)
Simply run `flutter run` without `--dart-define`. The app detects missing Supabase config and stays fully functional offline using local SQLite.

## 5. Free-Tier Limitations & Backup Warning
- Supabase free projects may **pause after inactivity** and have database size / egress quotas.
- Cloud sync is **NOT a guaranteed backup service**. Always keep verified local backups using **Settings → Local Backup & Restore**.
