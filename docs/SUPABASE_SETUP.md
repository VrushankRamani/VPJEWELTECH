# Optional Supabase Cloud Sync Setup (Phase 7)

This project is **offline-first**: local SQLite is the primary source of truth. Supabase cloud sync is completely **optional** and can be left unconfigured for local owner mode, offline shops, or college demos.

> **Important:** Cloud sync is **not** a substitute for local backup. Free-tier Supabase projects can pause after inactivity and do not guarantee commercial backup retention. Always keep regular local backups (Phase 8).

---

## 1. Create a Free-Tier Supabase Project

1. Sign in at [https://supabase.com](https://supabase.com) and create a new project on the **Free** plan.
2. Open **Project Settings → API** and copy only:
   - **Project URL** (`https://<project-ref>.supabase.co`)
   - **`anon` public key**
3. **NEVER** copy or embed the `service_role` key in Flutter code, `--dart-define`, or Git commits.

---

## 2. Apply the SQL Schema & RLS Policies

Run `supabase/migrations/0001_initial_schema.sql` using either:

- **Supabase SQL Editor:** Paste the file contents and execute once.
- **Supabase CLI:**
  ```bash
  supabase link --project-ref <project-ref>
  supabase db push
  ```

Optional: verify Row Level Security tenant isolation by running `supabase/tests/rls_isolation_test.sql` in the SQL Editor (inside a transaction that rolls back cleanly).

### What Is Synced vs Device-Local

- **Synced / Cloud tables:** `businesses`, `profiles`, `business_members`, `business_settings`, `audit_logs`, `sync_conflicts`, `customers`, `suppliers`, `product_categories`, `products`, `orders`, `order_items`, `production_batches`, `production_inputs`, `production_outputs`, `stock_movements`, `packing_records`, `silver_rates`, `rate_rules`, `rate_locks`, `fine_silver_deposits`, `fine_silver_allocations`, `fine_silver_movements`, `invoices`, `invoice_items`, `payments`, `payment_allocations`, `ledger_entries`, `returns`, `return_items`, `credit_notes`.
- **Device-local ONLY (never synced):** `app_settings` (including `device_series_code`, `active_business_id`, `local_owner_profile_id`), `sync_outbox`, `document_sequences`, and `sync_cursors`.

---

## 3. Run / Build with `--dart-define`

Pass credentials only at build/run time. Do not commit `.env` files or keys.

### Local Mode (No Cloud Needed)
```bash
flutter run
flutter build apk --debug
```
Without `SUPABASE_URL` and `SUPABASE_ANON_KEY`, the app runs cleanly in **Local Mode (Supabase not configured)**.

### Cloud Sync Enabled
```bash
flutter run \
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<your-public-anon-key>

flutter build apk --debug \
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<your-public-anon-key>
```

---

## 4. Free-Tier Limitations & Behavior

- **Project pausing:** Supabase free-tier projects pause automatically after ~7 days of inactivity. While paused, the app's backend health probe fails gracefully, keeps local SQLite fully usable (`OFF-05`), and queues mutations with exponential backoff until the project resumes.
- **No silent overwrites:** Mutable master records (`customers`, `products`, `product_categories`, draft `orders`, `business_settings`) compare `version` numbers. If local has pending edits and the server diverged, a row is saved to `sync_conflicts` for manual review (`/settings/sync-conflicts`).
- **Idempotency:** Every pushed mutation carries a unique `idempotency_key` tracked server-side in `processed_idempotency_keys`, preventing duplicate invoices, payments, stock movements, or ledger entries on retry (`OFF-06`).
- **Offline invoice numbers:** Give each device its own `device_series_code` (e.g., `D1`, `D2`) in Settings so offline invoice prefixes never collide (`BILL-08`).
- **Local-to-cloud profile linking:** When signing in to Supabase after creating local-only records, local profile IDs (`is_local_only = 1`) are **never** silently mutated. Use the Settings → Cloud Account & Sync screen to bootstrap or explicitly link your business via the `bootstrap_business` RPC (creating an audited link entry).
