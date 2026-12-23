# RLS Security Testing & Two-User Isolation Verification

> **Important:** Automated Flutter unit tests use **mocked** cloud transport. You **must** execute the real PostgreSQL verification below against your Supabase project before claiming cloud security is verified.

---

## 1. Automated SQL Verification Script
Run `supabase/tests/rls_isolation_test.sql` inside your **test/dev** Supabase project SQL Editor (NEVER on production data).

## 2. Manual Two-User Isolation Checklist
1. Register **User A** (`owner-a@example.com`) and **User B** (`owner-b@example.com`).
2. User A creates **Business A** and adds Customer `Alpha Jewellers`, an Invoice, a Payment, and a Fine Silver deposit.
3. User B creates **Business B** and logs in on a second device/session.
4. Confirm:
   - User B's `SELECT` on `customers`, `invoices`, `payments`, `stock_movements`, `fine_silver_deposits`, `ledger_entries`, `audit_logs` returns **0 rows** from Business A.
   - User B calling `apply_sync_operation` with `p_business_id = <Business A ID>` fails with **403 / unauthorized**.
   - User B cannot insert a row into `business_members` to add themselves as `owner` of Business A.
5. Invite **User C** to Business A with role **`viewer`**:
   - Confirm User C can read Business A data.
   - Confirm User C receives a permission error on `INSERT`, `UPDATE`, `DELETE`, and `apply_sync_operation`.
6. Change User C to **`employee`** (Staff):
   - Confirm User C cannot change `business_settings`, cannot manage `business_members`, and cannot override negative stock or cancel finalized invoices.
7. Verify **zero** occurrence of `service_role` anywhere in `lib/` or `android/` or `windows/`.

## 3. Recording Your Test Result
Record date, Supabase project ref (never keys!), and pass/fail status for each check above before deploying to real users.
