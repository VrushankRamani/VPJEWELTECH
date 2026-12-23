# College Project Explanation Guide — VP Silver Wholesale Management System

> **Purpose:** Simple, beginner-friendly notes to help explain each phase of the project clearly during college presentations and viva exams.

---

## Project Overview (In One Minute)

This is an **offline-first Flutter + SQLite application** for wholesale silver jewellery manufacturers (Windows desktop and Android). Instead of relying on internet connectivity, every business record is saved safely on the device in SQLite using **exact integer math** (never floating-point `double`) so rupee amounts and gram/milligram weights never suffer rounding errors.

- **Technology stack:** Flutter, Dart, Riverpod (state management), GoRouter (navigation), SQLite (`sqflite` + `sqflite_common_ffi`), and optional Supabase sync planned for Phase 7.
- **Visual design:** Ivory off-white workspace, deep navy sidebar/drawer, restrained champagne gold accents.

---

## Why We Store Money & Weights as Integers

In computers, decimal numbers (`double`) can introduce tiny errors (for example, `0.1 + 0.2 = 0.30000000000000004`). In a silver business dealing with lakhs of rupees, that is unacceptable.

| Real-World Value | Stored Integer Value | Scale |
| --- | --- | --- |
| `₹150,000.00` | `15000000` | Paise (`× 100`) |
| `₹153.00/g` | `153000000` | Micro-INR/g (`× 1,000,000`) |
| `925 g` | `925000` | Milligrams (`× 1,000`) |
| `925` touch (92.5% purity) | `92500` | Touch × 100 |
| `2%` markup | `20000` | Percent × 10,000 |

See: [precision_values.dart](file:///d:/VPJEWELTECH/lib/shared/models/precision_values.dart)

---

## Phase 1 — Foundation, Database & Multi-Business Setup

1. **What was built:** Responsive Windows/Android app shell, Riverpod + GoRouter navigation, fixed-precision integer classes, SQLite Migration `v1`, local business setup, device-prefixed document numbering, and append-only `audit_logs`.
2. **Why it is needed:** A manufacturer may manage more than one firm, and two offline devices (e.g., PC `W1` and phone `A1`) must never generate duplicate bill or order numbers.
3. **Key Dart files:** `lib/core/database/app_database.dart`, `lib/core/database/migrations/migration_v1.dart`, `lib/shared/models/precision_values.dart`, `lib/core/database/repositories/sqlite_sequence_repository.dart`, `lib/features/business_setup/data/sqlite_business_repository.dart`.
4. **How SQLite protects data:**
   - `PRAGMA foreign_keys = ON` enforces tenant-safe composite foreign keys `(business_id, id)` so Business A can never link to Business B's data.
   - Triggers prevent deleting or editing business columns of `audit_logs`.

---

## Phase 2 — Customers, Products & Editable Business Settings

1. **What was built:**
   - Wholesale customer directory with search, filter, sort, duplicate phone/GSTIN warning, deactivation, and opening balance ledger entries.
   - Silver product & category management with normalized SKU uniqueness, touch (`0–1000`), unit (`g`/`kg`/`pcs`), and pricing basis.
   - Editable business settings (profile + logo file picker, invoice prefix/FY preview, silver selling markup %, **separate** fine silver deduction %, rounding mode, making charges & wastage defaults).
2. **Why opening balance uses `ledger_entries`:** Saving an opening balance directly inside `ledger_entries` (and reversing it on edit instead of overwriting) ensures we **never double-count** opening balances when invoices and payments are added in later phases.
3. **Key Dart files:** `lib/core/database/migrations/migration_v2.dart`, `lib/features/customers/`, `lib/features/products/`, `lib/features/settings/presentation/settings_screen.dart`.
4. **Key example:**
   - Fine weight of `1,000 g` at `925` touch = `1,000 × 925 / 1,000 = 925 g`.
   - Value at `₹150/g` = `₹138,750.00`.
   - Less `2%` fine-silver deduction (`₹2,775.00`) = **`₹135,975.00`**.

---

## Phase 3 — Silver Rate Management & Wholesale Order Management

1. **What was built:**
   - **Silver Rates:** Manual market-rate entry (works completely offline), automatic selling rate calculation using business markup, **separate** fine-silver valuation rate, stale-rate warning, immutable rate history, and explicit rate correction with reason.
   - **External Rate Provider Interface:** `SilverRateProvider` with `ManualOnlyRateProvider` default — we do **not** scrape random websites or use fake live rates.
   - **Wholesale Orders:** Draft creation with multiple products (weight-based `per_gram`/`per_kg` and quantity-based `per_piece`), rate selection & manual override with mandatory reason, transactional order numbering (`ORD-2627-W1-0001`), **order confirmation with rate locking** (`RLK-ORD-2627-W1-0001`), cancellation with mandatory reason, and append-only status history.
2. **Why rate locking matters (great viva example!):**
   - Suppose today's silver market rate is **`₹150,000/kg`** and markup is **`2%`**.
   - Selling rate = `₹150,000 × 1.02 = ₹153,000/kg`.
   - Customer confirms an order for **5 kg** of silver rings → Order Total = **`₹7,65,000.00`**, and this rate snapshot is **locked in `orders` and `rate_locks`**.
   - Tomorrow, market rate rises to **`₹200,000/kg`** and markup changes to **`3%`** (new selling rate = `₹206,000/kg`).
   - Opening yesterday's order **still shows `₹153,000/kg`, `2%` markup, and `₹7,65,000.00`**, protected both in Dart and by SQLite triggers!
3. **Key Dart files:**
   - `lib/core/database/migrations/migration_v3.dart`
   - `lib/features/silver_rates/domain/rate_calculator.dart`
   - `lib/features/silver_rates/data/sqlite_silver_rate_repository.dart`
   - `lib/features/orders/domain/order_calculator.dart`
   - `lib/features/orders/data/sqlite_order_repository.dart`
   - `lib/features/silver_rates/presentation/silver_rates_screen.dart`
   - `lib/features/orders/presentation/` (`orders_list_screen.dart`, `order_form_screen.dart`, `order_detail_screen.dart`)
4. **How to demonstrate Phase 3 to your professor:**
   1. Open **Settings** → confirm markup is `2%`.
   2. Open **Silver Rates** → enter `150000` (`₹/kg`) → point out selling rate **`₹1,53,000.00/kg`** and separate fine silver valuation.
   3. Open **Orders → New Order** → pick a customer, add 5,000 g (`5 kg`) of a silver ring → click **Confirm & Lock Rate** → show order number `ORD-2627-W1-0001`, lock `RLK-ORD-2627-W1-0001`, and total **`₹7,65,000.00`**.
   4. Return to **Silver Rates** → enter `200000` (`₹/kg`), then change markup to `3%` in **Settings**.
   5. Reopen the confirmed order → show it is **completely unchanged** at `₹1,53,000.00/kg` and `₹7,65,000.00`!
   6. Open **Rate History** → show both old (`superseded`) and new (`active`) rates preserved.

---

## Phase 4 — Manufacturing, Inventory & Packing

1. **What was built:**
   - **Inventory Management:** Business-owned silver stock in 4 buckets (`raw_silver`, `wip`, `finished_goods`, `recoverable_scrap`). Current stock is **always calculated by adding up append-only `stock_movements` rows** (`SUM`), never by directly editing a balance number. Negative stock is blocked for staff and requires an explicit **owner-only override + audit reason**.
   - **Manufacturing Management:** Production batches (`BAT-2627-W1-0001`) linked to a **confirmed** order or created for general stock. Records raw/scrap inputs, finished product outputs, recoverable scrap, explicit process loss / adjustments, and **material reconciliation**. Completing a batch runs in **one atomic SQLite transaction** (either everything updates or everything rolls back). Completed batches are protected by SQLite triggers so they cannot be tampered with.
   - **Packing Management:** Simple internal readiness tracking (`pending`, `in_progress`, `completed`) with partial packing support (`PK-BAT-...-01`, `PK-BAT-...-02`). **No courier, LR number, transporter, or delivery tracking.** Packing **never changes physical silver stock** because manufacturing completion already added the finished goods to Inventory.
2. **Why manufacturing reconciliation matters (best viva example!):**
   Suppose a karigar (craftsman) uses **1,000 g** of raw silver at **925 touch**:
   - **Input fine silver:** `1,000 × 925 / 1,000` = **`925.0 g`**
   - **Finished rings:** `970 g` at `950` touch → `970 × 950 / 1,000` = **`921.5 g`** fine silver
   - **Recoverable scrap:** `3 g` at `900` touch → `3 × 900 / 1,000` = **`2.7 g`** fine silver
   - **Unexplained fine difference:** `925.0 - 921.5 - 2.7` = **`0.8 g`** (`800 mg`)
   - Notice: Our system **shows `0.8 g` as an unexplained difference** instead of silently assuming it was lost. Only an authorized user can click **Classify**, enter the reason (e.g., *"Verified melting & filing loss"*), and record it as confirmed process loss!
   - Also note: Recoverable scrap (`3 g @ 900` touch = `2.7 g` fine) automatically becomes a reusable stock item in **Inventory**, so it can be added as an input in a future batch without ever being counted twice.
3. **Key Dart files:**
   - `lib/core/database/migrations/migration_v4.dart`
   - `lib/features/inventory/data/sqlite_inventory_repository.dart`
   - `lib/features/inventory/presentation/inventory_screen.dart`
   - `lib/features/manufacturing/domain/manufacturing_calculator.dart`
   - `lib/features/manufacturing/data/sqlite_manufacturing_repository.dart`
   - `lib/features/manufacturing/presentation/manufacturing_screen.dart`
   - `lib/features/manufacturing/presentation/batch_detail_screen.dart`
   - `lib/features/packing/data/sqlite_packing_repository.dart`
   - `lib/features/packing/presentation/packing_screen.dart`
4. **How to demonstrate Phase 4 to your professor:**
   1. Open **Inventory → Add Stock Item** → add `RAW-925` (`Silver Granules 925`), `1000 g` opening stock, touch `925` → show `925 g` fine weight.
   2. Open **Manufacturing → New Batch** → create a batch for `Silver Ring 925` → click **Start Batch**.
   3. Click **Add Input** → `1000 g` of `RAW-925` at `925` touch.
   4. Click **Add Output** → Finished Goods: `100 pcs`, `970 g`, touch `950`.
   5. Click **Add Output** → Recoverable Scrap: `3 g`, touch `900`.
   6. Point at the **Material Reconciliation** card showing **`Unexplained Difference: Fine: 0.8 g`** (highlighted in amber — not auto-posted as loss!).
   7. Click **Classify** → enter `27` g gross loss / `0.8` g fine loss + reason → unexplained drops to `0 g`.
   8. Click **Complete Batch** → check **Inventory** to show raw silver dropped to `0 g`, finished goods added (`100 pcs / 970 g`), and recoverable scrap (`3 g`) ready for reuse!
   9. Open **Packing** → click **Pack** → enter `60 pcs` (`582 g`) → show **Remaining: 40 pcs**! Try packing `41 pcs` to prove overpacking is blocked!

---

## Phase 5 — Billing, GST/Non-GST Invoices, Payments & Customer Ledger

1. **What was built:**
   - **Billing & Invoicing:** Draft → Finalized lifecycle from confirmed wholesale orders (supporting partial invoicing and blocking overbilling). Drafts use `DRAFT-...`; official sequential numbers (`INV-2627-W1-0001`) are assigned **atomically only on finalization** so abandoned drafts never leave gaps in GST invoice numbering.
   - **GST & Non-GST Invoices:** Supports `CGST + SGST` (intra-state, odd paisa handled cleanly so `cgst + sgst == totalTax`) and `IGST` (inter-state), plus Non-GST invoices that explicitly display zero GST.
   - **Immutable PDF Invoices:** Built using `pdf` and `printing` strictly from the frozen `document_snapshot_json` captured at finalization — editing customer names/GSTIN later **never changes old invoices**. Supports print preview, Windows printing, and Android native PDF sharing.
   - **Payments & Customer Dues:** Cash, UPI, Bank Transfer, Cheque, partial/full payments, multi-invoice allocation, unallocated advances, and reversal (never deletion).
   - **Append-Only Ledger (NO double subtraction):** Every payment writes **one** `payment_credit` row in `ledger_entries`. `payment_allocations` only track which invoice is settled for overdue/ageing displays — allocations are **never subtracted a second time**.
   - **Credit Notes:** Financial credit only (`CN-2627-W1-0001`) capped at remaining creditable invoice total; **never alters physical silver stock** (physical returns belong to Phase 6 inspection workflow).
2. **Complete numerical invoice & ledger example (great for viva!):**
   - **Invoice Line Calculation (`100 g` ring @ locked `₹153/g`):**
     - Silver value: `100 g × ₹153/g` = **`₹15,300.00`**
     - Making charge (`₹10/g`): `100 × ₹10` = **`₹1,000.00`**
     - Wastage (`1%` of silver value): **`₹153.00`**
     - Discount: **`− ₹53.00`**
     - Taxable value: **`₹16,400.00`**
     - GST (`3%` split as `1.5% CGST + 1.5% SGST`): `₹246.00 + ₹246.00` = **`₹492.00`**
     - **Grand Total: `₹16,892.00`**
   - **Customer Ledger Balance Rule:**
     - Opening balance: **`₹15,000.00` (Dr)**
     - Finalized invoice: **`+ ₹3,000.00` (Dr)**
     - Payment received & allocated to that invoice: **`− ₹2,000.00` (Cr)**
     - **Closing Outstanding = `₹15,000 + ₹3,000 − ₹2,000` = `₹16,000.00`** (invoice still shows `₹1,000.00` balance due; overall balance is NOT double-subtracted to `₹14,000.00`!).
3. **Important GST disclaimer:** This app provides configurable GST fields and integer calculations for educational/MVP use. Before commercial GST filing, a qualified Indian CA/GST consultant must validate HSN codes, tax rates, place-of-supply rules, e-invoicing thresholds, and credit-note regulations.
4. **Key Dart files:**
   - `lib/core/database/migrations/migration_v5.dart`
   - `lib/features/billing/domain/invoice_calculator.dart`
   - `lib/features/billing/domain/amount_in_words.dart`
   - `lib/features/billing/data/sqlite_billing_repository.dart`
   - `lib/features/billing/data/invoice_pdf_service.dart`
   - `lib/features/payments/data/sqlite_payment_repository.dart`
   - `lib/features/billing/presentation/` (`billing_screen.dart`, `invoice_form_screen.dart`, `invoice_detail_screen.dart`)
   - `lib/features/payments/presentation/` (`payments_screen.dart`, `customer_dues_screen.dart`)

---

## Phase 6 — Sales Returns, Fine Silver Metal Accounts, Reports & Backup/Restore

1. **Sales Returns & Why Inspection Happens First:**
   - A sales return happens when a wholesale customer brings back silver items from a **finalized invoice** (`RET-2627-W1-0001`).
   - We do **NOT** immediately add returned items back to saleable stock, because they might be damaged or fake or need melting!
   - First an authorized person records an **Inspection Decision** (`Restock`, `Repair`, `Rework`, `Recoverable Scrap`, `Reject`, `Replace`, or `Credit Only`). Only `Restock` and `Scrap` create `stock_movements`. Physical return and financial credit note stay completely separate!
2. **Fine Silver & Touch Calculation:**
   - A customer can deposit silver of varying purity (**touch** = purity out of `1,000`).
   - Example (`FINE-03`):
     - Gross weight = `1,000 g`, tested touch = `925` (`92.5%`) → Fine weight = **`925 g`**.
     - At `₹150/g` → Gross value = **`₹138,750.00`**.
     - Less `2%` deduction (`₹2,775.00`) → Accepted value = **`₹135,975.00`**.
   - We always distinguish **declared touch** (what the customer said) from **tested touch** (what we verified).
3. **Why Customer-Owned Silver Is Separate from Business Stock & Cash Dues:**
   - **Mode A (`Customer-Owned`)**: The metal still belongs to the customer! We never mix it into our business `stock_items` and never subtract it from rupee cash dues. Partial usage (`300 g` used out of `925 g` → `625 g` left) is tracked in append-only `fine_silver_movements`.
   - **Mode B (`Outright Purchase`)**: The business buys the metal explicitly, posting a cash credit to `ledger_entries` and optionally adding `raw_silver` to business inventory.
4. **Reports & Export:**
   - All **10 reports** (Sales, Customer-Wise Sales, Dues, Overdue Ageing, Payment Collection, Inventory, Fine Silver, Manufacturing, Returns, Rate History) query live SQLite records with date filters, zero double-counting, and CSV/PDF export.
5. **Safe Local Backup & Restore:**
   - **Backup** uses SQLite `VACUUM INTO` to write a clean snapshot even during WAL mode, then checks SQLite magic header bytes, `PRAGMA integrity_check`, `PRAGMA foreign_key_check`, and `schema_migrations`.
   - **Restore** validates the selected file, creates a **safety backup** of your current database first, swaps cleanly, and re-verifies integrity.
   - *Important:* Cloud sync (Phase 7) is NOT a substitute for backups!
6. **Key Dart files:**
   - `lib/core/database/migrations/migration_v6.dart`
   - `lib/core/services/backup_service.dart`
   - `lib/features/returns/` (`sqlite_return_repository.dart`, `returns_screen.dart`)
   - `lib/features/fine_silver/` (`fine_silver_calculator.dart`, `sqlite_fine_silver_repository.dart`, `fine_silver_screen.dart`)
   - `lib/features/reports/` (`sqlite_reports_service.dart`, `reports_screen.dart`)
7. **Quick Viva Questions & Answers:**
   - **Q: Why don't you use `double` for rupees and grams?**
     *A: Floating-point `double` creates tiny rounding errors (e.g., `0.1 + 0.2 != 0.3`). We store integer paise, milligrams, touch × 100, and percent × 10,000, using Dart `BigInt` for intermediate calculations.*
   - **Q: Why is `payment_allocations` not subtracted from the customer ledger?**
     *A: The payment itself already created one `payment_credit` row in `ledger_entries`. Subtracting allocations again would double-count the payment!*
   - **Q: How do you protect historical invoices if a customer changes their name or the silver rate jumps tomorrow?**
     *A: When an invoice or order is finalized, we freeze a complete snapshot inside SQLite protected by `BEFORE UPDATE` and `BEFORE DELETE` triggers.*
   - **Q: Why is a returned product not added back to stock immediately?**
     *A: It must pass inspection first (`Restock` vs `Scrap` vs `Reject`) so damaged items never corrupt saleable inventory.*
   - **Q: Can two offline devices create duplicate invoice numbers?**
     *A: No! Every device has a unique `device_code` (like `W1` for Windows and `A1` for Android), producing `INV-2627-W1-0001` and `INV-2627-A1-0001` from `document_sequences` inside a SQLite transaction.*

---

## Phase 7 — Supabase Authentication, Cloud Sync & Conflict Resolution

1. **Offline-First Design:**
   - Every sale, invoice, payment, and stock move **always saves to local SQLite first** AND writes an event to `sync_outbox` inside the **same transaction**.
   - Even if internet disappears, the app keeps working normally! When internet returns, `SyncEngine` uploads pending events and pulls new cloud changes using a safe cursor.
2. **Why We Never Put `service_role` in Flutter:**
   - The `service_role` key bypasses all security! Anyone who decompiles a mobile APK could steal it. Flutter only ever receives the public `anon` key via `--dart-define`, and `SupabaseConfig.validate()` actively refuses to start if a `service_role` token is accidentally passed.
3. **Row Level Security (RLS) in Simple Words:**
   - Every row in PostgreSQL belongs to a `business_id`.
   - RLS acts like a security guard inside the database: it checks `auth.uid()` against `business_members`. User A can **never** read User B's rows even if they guess User B's `business_id`!
   - A `viewer` can only read (`SELECT`); `employee` (Staff) cannot edit settings or promote themselves to `owner`.
4. **Idempotency & Conflict Resolution:**
   - Every outbox event carries a unique `idempotency_key` UUID. If the app crashes mid-upload and retries, Supabase checks `processed_sync_operations` and returns `duplicate_ack` — **no duplicate invoices or payments!**
   - Immutable financial records (`invoices`, `payments`, `ledger_entries`, `stock_movements`, `fine_silver_movements`) can **never** be silently overwritten; conflicts are saved in `sync_conflicts` for human review.
5. **Key files:**
   - `supabase/migrations/202612220001_phase7_schema.sql`
   - `supabase/migrations/202612220002_phase7_rls_and_rpcs.sql`
   - `lib/core/config/supabase_config.dart`
   - `lib/core/security/secure_local_storage.dart`
   - `lib/core/sync/sync_engine.dart`
   - `lib/features/auth/application/auth_controller.dart`
   - `lib/features/auth/presentation/cloud_sync_settings_card.dart`
6. **Quick Viva Questions & Answers:**
   - **Q: Is cloud sync the same as a backup?**
     *A: No! If someone deletes or corrupts data, sync copies the mistake too. Free-tier Supabase projects can also pause. Always keep verified local SQLite backups.*
   - **Q: What prevents infinite loops when downloading cloud records?**
     *A: Downloaded records are written directly to SQLite inside a transaction WITHOUT adding a new row to `sync_outbox`.*
   - **Q: What happens when two devices share the same `server_updated_at` timestamp?**
     *A: Our `sync_cursors` table uses a composite cursor `(last_server_updated_at, last_entity_id)` so rows with identical timestamps are never skipped.*

---

## Phase 8 — Live Dashboard, PDFs, Hardened Backup/Restore & Release Readiness

1. **What was built:**
   - **Live Business Dashboard:** Replaced the Phase 1 foundation card with real SQLite KPIs (`Today` / `7 Days` / `30 Days` / `This FY`): today's & period sales, customer outstanding & overdue count, payments received, orders awaiting manufacturing/packing, business-owned finished goods & raw silver, **separate** customer-owned fine silver balance, pending returns, sync status, and recent orders/invoices/payments.
   - **Customer Orders Tab & PDFs:** Replaced the last placeholder tab on **Customer Detail** with real wholesale orders, and added **Customer Statement PDF** (INR ledger running balance) and **Fine-Silver Deposit Receipt PDF** (touch, fine weight, locked rate, deduction, accepted value).
   - **Hardened Local Backup & Restore (`crypto` SHA-256):**
     - Every backup writes a `.manifest.json` file containing its exact **SHA-256 fingerprint**, schema version, business count, and backup type (`auto`, `manual`, or `safety`).
     - If someone modifies even **one byte** of a backup file, the SHA-256 check catches it and blocks restoring!
     - On app startup, a **daily automatic backup** runs and keeps the **last 7 successful auto backups** — while **never deleting** manual backups or pre-restore safety backups!
     - Restoring creates a verified **safety backup first**, closes SQLite safely, swaps the file, re-verifies SHA-256 + integrity + foreign keys, and **reopens the database live** (with a clear restart/recovery message if reopening fails).
   - **Release & UAT Docs:** Added `docs/BACKUP_AND_RECOVERY.md`, `docs/RELEASE_AND_PACKAGING.md` (Windows portable folder + Android signing guide), and `docs/UAT_CHECKLIST.md`.
2. **Key Dart files:**
   - `lib/features/dashboard/data/sqlite_dashboard_repository.dart`
   - `lib/features/dashboard/presentation/dashboard_screen.dart`
   - `lib/core/services/statement_pdf_service.dart`
   - `lib/core/services/backup_service.dart`
   - `lib/core/database/app_database.dart` (`reopen()`)
3. **Quick Viva Questions & Answers:**
   - **Q: How does SHA-256 protect backups?**
     *A: SHA-256 produces a unique digital fingerprint of the `.db` file. Even a single flipped byte completely changes the hash, so tampered or corrupted backups are rejected before overwriting live data.*
   - **Q: Does automatic backup retention ever delete my manual backups?**
     *A: No! Retention pruning strictly filters for `auto_vp_silver_backup_*.db` with manifest `kind = 'auto'`. Manual exports and `safety_before_restore_*.db` files are never auto-deleted.*
   - **Q: Why is the Windows release distributed as a portable folder instead of a single `.exe`?**
     *A: Flutter desktop apps depend on `flutter_windows.dll`, `sqlite3.dll`, plugin DLLs, and the `data/` asset folder. Keeping them together in one folder lets the app run cleanly on any Windows 10/11 PC with zero installer tools.*

---

## Targeted UX Polish Pass — Shop-Friendly Wholesale Interface

1. **Always-Visible Top Bar:** Shows active business name, live **Silver Rate (`₹/kg` and `₹/g`) + Update button**, **Global Search** (customers, SKUs, orders, invoices — strictly scoped by `business_id`), and sync status.
2. **Simplified 4-KPI Dashboard:** Focuses immediately on **Today's Sales**, **Outstanding Dues**, **Stock / Customer Metal** (explicitly separated!), and **Orders in Queue**, paired with **Quick Actions** (*New Order, New Bill, Record Payment, Update Rate*) and a live **Needs Attention** list (stale rate, overdue customers, unexplained manufacturing loss gaps, pending returns, sync conflicts).
3. **Grouped Sidebar & Drawer:** Organizes modules into *Overview*, *Sales & Billing*, *Karkhana & Stock*, *Accounts & Fine Silver*, and *System*.
4. **Desktop Master-Detail Side Panels:** Clicking a row in Customers, Orders, or Billing opens a summary side panel on wide Windows screens without losing your list position or search filters; Android keeps clean full-page navigation.
5. **First-Time Silver Rate Setup Step:** Right after creating a business, users are prompted to enter today's silver market rate (`per kg` or `per gram`), with a safe Skip option for offline setup.
6. **Keyboard-First Billing & Fine-Weight Formula:** Uses `OrderedTraversalPolicy` + `TextInputAction.next` with a desktop side-by-side **Live Price Breakdown** panel, showing `Fine = Gross × Touch / 1000` on both billing lines and invoice PDFs. *(Note: no `net_weight_mg` database migration was added yet; stone/tare separation stays deferred until required.)*
7. **No Universal GST Hardcoding:** GST rates remain configurable per business/product with clear reminders to confirm applicability with a qualified CA.
