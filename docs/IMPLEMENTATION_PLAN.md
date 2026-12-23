# Silver Wholesale Manufacturing Management System

## Implementation Plan, Requirements, Test Cases and Antigravity Master Prompt

**Document purpose:** This is the agreed implementation baseline for the
first usable version of the project. It is intended to be given to
Antigravity as the project specification.

**Project type:** College project designed with a path to real-world
commercial use\
**Platforms:** Windows desktop and Android\
**Business model:** Multi-shop / multi-business wholesale silver
manufacturing\
**Architecture:** Offline-first Flutter application with local SQLite
and optional Supabase cloud synchronization\
**Cost constraint:** Use free/open-source tooling and free service tiers
during development. Do not introduce paid dependencies or subscriptions
without explicit approval.

------------------------------------------------------------------------

# 1. Non-negotiable project rules

Antigravity must follow these rules throughout implementation.

1.  **Do not change the agreed business scope.** Do not turn this into a
    retail jewellery-shop POS or a generic ERP.
2.  **Do not add features just because an AI thinks they are useful.**
    Implement only the requirements in this document. Put genuinely
    useful extra ideas in a separate `FUTURE_ENHANCEMENTS.md` and do not
    implement them without approval.
3.  **Do not remove, rename, reinterpret or simplify a requirement
    without asking first.**
4.  **Do not replace Flutter/Dart.** The same Flutter codebase must
    support Windows and Android.
5.  **Offline-first is mandatory.** Core work must function without
    internet. The local database is the immediate source of truth for
    the device.
6.  **No paid plans or paid APIs for the first implementation.** Use
    free/open-source packages and free-tier services where possible. If
    a feature cannot be delivered reliably for free, implement a clearly
    labelled manual fallback and document the limitation. Do not
    silently sign up for, activate or depend on a paid service.
7.  **Cloud sync is optional while offline, not a requirement for using
    the application.** Supabase is the proposed cloud service, but local
    functionality must not break if Supabase is unavailable or the free
    project is paused.
8.  **Never lose or silently overwrite business data.** Use database
    transactions, stable UUIDs, sync queues, retry handling, audit
    history and explicit conflict handling.
9.  **Never silently change historical bills.** A bill must retain its
    original rate, markup, charges, tax inputs, totals and customer
    details as a snapshot.
10. **Never hardcode business assumptions** such as silver markup,
    touch/purity, deduction, making charges, GST settings, payment terms
    or rounding. Make them configurable where specified.
11. **Do not invent silver valuation rules.** Make calculation inputs
    configurable and show the formula. Have the business owner confirm
    the rules before treating them as final.
12. **Do not store money or weights as floating-point values.** Use
    integer minor currency units or fixed-precision decimal
    representations. Define and document precision and rounding rules.
13. **Do not use client-side UI checks as the only security.** Enforce
    shop membership and data isolation in the database/cloud layer as
    well.
14. **Do not mark a record as cloud-synced until the server confirms
    success.**
15. **Do not claim that WhatsApp delivery is automatic.** The first
    version shares a generated PDF using Android/Windows share
    capabilities or opens the user's chosen share target. It must not
    require WhatsApp Business API.
16. **Do not implement delivery tracking, transporter management, LR
    tracking, route planning or courier integrations.** At most, keep a
    simple order handover/completion status if needed.
17. **Do not start coding the entire system in one large step.** Work
    phase by phase, run tests after each phase and report what was
    changed.
18. Before editing an existing project, inspect its files and preserve
    working code. Do not overwrite or restructure files blindly.
19. If a requirement is ambiguous or conflicts with another requirement,
    stop and ask one clear question rather than guessing.
20. Keep code readable and explain important business logic. Do not hide
    core calculations in unexplained generated code.

------------------------------------------------------------------------

# 2. Product vision and business workflow

This software is for silver manufacturers/wholesalers who receive orders
from jewellery shops and other wholesale customers in different cities.

Example: - A wholesale customer in Jodhpur places an order for 5 kg of
silver rings. - The manufacturer records the order. - The karkhana
manufactures the required products. - Raw silver consumption,
touch/purity, production output and wastage can be recorded. - Finished
products are moved into available stock or allocated to the order. - The
products are packed. - The final bill is generated and shared with the
customer. - Payments, advances, outstanding amounts and fine silver
balances are tracked. - If goods or silver are returned, the return is
recorded and the stock/ledger is adjusted correctly.

**Simplified workflow:**

Customer → Order → Manufacturing / Stock allocation → Packing / Ready →
Bill → Payment / Outstanding → Return or replacement if applicable

Do not build a full logistics or delivery-management module.

------------------------------------------------------------------------

# 3. Platforms and technology

## 3.1 Required technology

  -----------------------------------------------------------------------
  Area                                Required choice
  ----------------------------------- -----------------------------------
  Application                         Flutter

  Language                            Dart

  Platforms                           Windows desktop and Android

  Local database                      SQLite

  Cloud database                      Supabase PostgreSQL (optional sync)

  Authentication                      Supabase Auth when cloud is
                                      configured; local demo/development
                                      mode must be documented

  State management                    Riverpod

  Navigation                          GoRouter or another lightweight,
                                      well-maintained Flutter router

  Local persistence                   SQLite package with migrations

  PDF                                 Flutter-compatible PDF generation
                                      package

  Sharing                             Flutter share capability / platform
                                      share sheet

  Charts                              Lightweight Flutter chart package,
                                      only where useful

  Version control                     Git
  -----------------------------------------------------------------------

Before adding packages, check maintenance, platform support and licence.
Avoid unnecessary dependencies.

## 3.2 Architecture

Use a feature-first structure and repository pattern:

``` text
lib/
  main.dart
  app/
    app.dart
    router/
    theme/
  core/
    database/
    sync/
    security/
    services/
    utils/
    widgets/
  features/
    auth/
    business_setup/
    dashboard/
    customers/
    suppliers/
    products/
    orders/
    manufacturing/
    inventory/
    packing/
    billing/
    returns/
    fine_silver/
    silver_rates/
    payments/
    ledger/
    reports/
    settings/
  shared/
    models/
    repositories/
```

Each feature should separate presentation, application/business logic
and data access where practical. Widgets must not directly contain SQL
or Supabase query logic.

## 3.3 Offline-first data flow

``` text
Flutter UI
   |
Feature / application logic
   |
Repository interfaces
   |
Local SQLite database  <--- immediate read/write source
   |
Outbox / pending-sync queue
   |
Sync service (when online)
   |
Supabase PostgreSQL + Storage
```

Requirements: - Save a user's action locally first. - Use UUIDs
generated on the client for records. - Store `shop_id`, `created_at`,
`updated_at`, `created_by`, `updated_by`, `sync_status`, and
deletion/void metadata where appropriate. - Queue cloud operations in an
outbox table. - Retry failed operations safely with idempotency keys. -
Use exponential backoff or a similarly safe retry strategy. - Show
pending, synced and failed sync states to the user. - Do not block
normal local use because cloud sync fails. - Support manual "Sync
now". - Detect connectivity changes, but do not rely on connectivity
detection alone; a device can report internet access while the backend
is unavailable. - Keep a visible "last successful sync" time. - Never
resolve stock or financial conflicts by blindly choosing the newest
timestamp. - Use append-only records for stock movements, payments,
ledger entries and rate locks. Corrections should be represented by
reversal/adjustment entries. - Define how multi-device edits are
handled. For financial and stock operations, use unique transaction IDs
and server-side validation when syncing. - Cloud sync is not the same as
backup. Provide a local backup/export and restore function. Document
that a free Supabase tier is not a guaranteed production backup service.

**Important limitation:** Offline changes made independently on two
devices cannot always be reconciled safely without a conflict. The
application must show a conflict for review rather than silently merge
money, stock or fine-silver balances.

------------------------------------------------------------------------

# 4. Multi-business and user model

The product must support multiple independent businesses. Each business
has its own customers, products, stock, prices, bills and ledgers.

Minimum entities: - `businesses` / `shops` - `users` / `profiles` -
`business_members` - `roles` and permissions

Suggested roles: - Platform administrator (only if platform-level
administration is implemented) - Business owner - Manager - Employee

A user may belong to more than one business if permitted. The user must
select the active business. Every business-owned record must be scoped
to a business/shop ID.

Security: - Apply Supabase Row Level Security policies for cloud data. -
Do not put a Supabase service-role key in the Flutter app. - Test that
one business cannot read, update or delete another business's records. -
Local data must also be partitioned by business ID. - A business owner
can invite/add employees and assign roles in a later approved phase; for
the first MVP, a simple owner account and role foundation is sufficient.

------------------------------------------------------------------------

# 5. Functional requirements

## 5.1 Business setup and settings

The owner can configure: - Business name, address, phone, email and
logo. - GST details and invoice information. - Default currency: INR. -
Weight unit defaults: gram and kilogram. - Invoice prefix and numbering
settings. - Default silver markup percentage. - Default fine-silver
deduction/adjustment percentage, if used by that business. - Default
making-charge and wastage calculation methods, if used. - Default
rounding policy. - Customer payment terms and optional credit limit. -
Bill footer/terms. - GST and non-GST invoice configuration.

Do not assume all settings are the same for every business.

## 5.2 Dashboard

Create a useful business dashboard with configurable date range.

Show: - Today's sales and sales for selected period. - Total orders and
orders awaiting manufacturing/packing. - Total finished stock weight and
quantity. - Raw silver balance, if raw material tracking is enabled. -
Customer outstanding total. - Customers with overdue/pending balances. -
Payments received. - Returns awaiting inspection or resolution. - Recent
bills, orders and payments. - Last silver-rate update and whether the
rate is stale. - Sync status and last successful cloud sync.

Dashboard values must be derived from saved records, not manually
maintained totals that can drift.

## 5.3 Customer management

Customer is primarily a wholesale business/customer, not just a walk-in
retail buyer.

Fields: - Customer/business name. - Contact person. - Mobile and
alternate phone. - Email (optional). - GSTIN (optional, validated format
where practical). - Billing address. - Shipping/address for records
only; no delivery tracking. - City, state and PIN code. - Opening
financial balance. - Credit limit (optional). - Payment terms. - Notes
and active/inactive status.

Features: - Search and filter. - Customer detail page. - Order and
invoice history. - Payment history. - Financial ledger. - Fine-silver
deposit/usage balance and history. - Outstanding amount and ageing.

Do not delete a customer who has financial transactions. Allow
deactivation instead.

## 5.4 Product and category management

Fields: - Product code/SKU. - Product name. - Category. - Description. -
Product image (optional). - Default touch/purity, if applicable. -
Weight basis and unit. - Quantity tracking enabled/disabled. -
Active/inactive status.

Silver products may be managed by both quantity and weight. A product
line should support: - Quantity. - Per-piece weight (where
applicable). - Total gross weight. - Touch/purity. - Fine-weight
equivalent where relevant. - Rate basis. - Making charge and other
configurable charges.

Do not assume every product is priced identically. Support product-wise
or customer-specific negotiated prices where configured.

## 5.5 Customer orders

A customer order is not necessarily an invoice.

Fields: - Order number. - Customer. - Order date. - Requested
products. - Quantity and/or target weight. - Agreed rate rule or
rate-lock reference, if any. - Notes. - Expected completion date
(optional). - Status.

Suggested statuses: - Draft - Confirmed - In manufacturing - Partially
ready - Ready for packing - Packed - Completed / billed - Cancelled

Allow partial completion and partial billing if the business needs it.
Do not create a logistics workflow.

## 5.6 Manufacturing / karkhana

Support a practical production record: - Production/batch number. -
Related customer order (optional). - Product produced. - Raw
silver/material input weight. - Input touch/purity. - Fine silver input
equivalent. - Finished gross weight. - Finished touch/purity. - Quantity
produced. - Process loss/wastage weight. - Reusable scrap/remaining
material. - Production date. - Notes and responsible person.

Do not assume that all difference between input and output is loss. Let
the business record and classify: - Recoverable scrap/remaining
material. - Process loss/wastage. - Other adjustment.

The system should show a material reconciliation:
`Input weight = finished output + recoverable scrap + recorded process loss + other explained difference`
where the business's chosen measurement method supports this.

Manufacturing calculations must be transparent and editable only with
appropriate permissions. Never automatically post unexplained
differences.

## 5.7 Inventory / stock management

Track separately where applicable: - Raw silver/material. - Work in
progress (if enabled). - Finished products. - Recoverable scrap. -
Customer-owned fine silver held by the business.

Stock changes must be recorded as movements, not direct unexplained
edits.

Movement types: - Opening stock. - Purchase/receipt. - Manufacturing
consumption. - Manufacturing output. - Sale/billing. - Customer return
accepted into stock. - Scrap/recovery. - Adjustment. - Reversal.

Each movement records date, item/material, quantity, weight,
touch/purity where relevant, source reference, business ID and user.

Do not allow negative stock by default. If the business needs an
override, require permission and an audit reason.

## 5.8 Packing / ready status

Keep this simple. It is not delivery management.

Allow the user to: - Mark an order or its line items as ready. - Record
packed quantity and weight. - Record number of packets/boxes
(optional). - Add packing notes. - Mark packing completed.

No transporter, LR, courier, GPS, delivery route or shipment tracking.

## 5.9 Billing and invoice sharing

Create GST and non-GST invoice modes, configurable to the business's
requirements.

Invoice line items should support: - Product. - Quantity. - Weight. -
Touch/purity, where relevant. - Silver rate used. - Markup or
customer-specific rate rule used. - Making charges. - Wastage/other
charges where applicable. - Discount, if applicable. - Taxable value and
GST components where applicable. - Line total.

Invoice header: - Business details. - Customer details. - Invoice
number/date. - Payment terms. - Subtotal, discount, tax and final
total. - Amount paid. - Balance due. - Notes/terms.

Requirements: - Generate a readable PDF. - Save the invoice snapshot
locally. - Allow print on Windows and PDF sharing on Android/Windows. -
Add a "Share invoice" action that opens the native share sheet where
supported. The user can choose WhatsApp or another app. - Allow
saving/exporting the PDF. - Do not require WhatsApp Business API. - Do
not claim a message was sent unless the chosen platform confirms it. -
Reprint/re-share old invoices without recalculating their original
values. - Invoice numbering must be unique within the business and safe
across multiple devices. Reserve/assign numbers safely; do not use a
simple local counter that can collide. - Do not silently delete issued
invoices. Use cancellation/credit-note/reversal workflows. - GST rules
and invoice formats must be confirmed by the business/accountant before
production use. Do not claim legal/tax compliance merely because a GST
field exists.

## 5.10 Silver market rate and configurable markup

Rate engine: - Support an external provider adapter, but do not hardcode
one website or scrape pages. - For the free MVP, implement manual rate
entry and a provider interface. Integrate a free, permitted source only
after checking its licence, freshness, units, purity basis and API
limits. - Store rate source, fetched time, effective date, unit,
purity/benchmark basis, and status. - Validate that rates are positive
and plausibly formatted. - If provider is unavailable, show the last
known rate and its timestamp, clearly marked stale, and allow authorized
manual entry. - Never silently present an old rate as live. - Let each
business configure a percentage markup over the base rate. - Example:
base ₹150,000/kg and markup 2% gives ₹153,000/kg. - Support different
markup rules for customer/product/category only if enabled in
settings. - Support manual override with reason and audit log. - Save
the exact base rate, percentage, resulting rate, source and timestamp
used on every order/rate lock/invoice. - A rate change must never alter
historical bills.

Formula:
`selling_rate = base_market_rate × (1 + markup_percentage / 100)`

Use consistent units. If the source rate is per kilogram, convert to per
gram using `/ 1000`. Document rounding.

## 5.11 Rate locking

Support a rate lock record that can be attached to an order or
fine-silver deposit.

A lock must store: - Customer. - Lock ID. - Metal and purity basis. -
Locked rate and unit. - Rate source/reference (if applicable). - Lock
date/time. - Weight or value covered. - Percentage/adjustment agreed, if
any. - Status: available, partially used, fully used,
cancelled/reversed. - Remaining locked weight/value. - Notes and user.

The user can choose the applicable business rule for each order: - Rate
at order confirmation. - Rate at final billing. - Owner manually
chooses/locks a rate.

Never update an existing lock when the market rate changes. Partial use
must preserve the original rate and show remaining balance.

## 5.12 Fine silver / customer silver account

Customers may give silver of different touch/purity. The system must not
assume all deposits are 999.

For every deposit, record: - Customer. - Date/time received. - Gross
weight in grams. - Touch/fineness (per 1000, e.g. 999, 925, 900). -
Testing/assay note and optional verified result. - Calculated fine
weight. - Agreed market rate per gram or kg and rate basis. - Locked
rate. - Any agreed deduction/adjustment percentage or amount. - Final
agreed value. - Receipt number. - Notes and operator.

Basic formula: `fine_weight_g = gross_weight_g × touch_per_1000 / 1000`

Illustration only: 1,000 g at 925 touch = 925 g fine silver equivalent.

Valuation illustration:
`gross_fine_value = fine_weight_g × agreed_rate_per_gram`

If a business applies a deduction:
`accepted_value = gross_fine_value × (1 - deduction_percentage / 100)`

Important: - The deduction is not the same as the selling markup. Keep
separate settings and labels. - A business may instead agree on a direct
locked rate/value. Support recording the agreed result rather than
forcing one universal formula. - Do not invent deductions or
purity-testing methods. - Show the calculation breakdown and allow
authorized correction with audit history. - Record the locked rate at
the time the customer and business agree to it, not automatically assume
it is the rate at physical receipt. - A later market-rate change must
not change the deposit's locked value. - Customer fine silver is a
separate metal liability/account and must not be mixed with the normal
cash ledger. - Keep deposit lots separate because each can have a
different touch, weight and locked rate. - When silver is used against
an order, record exactly which deposit lot(s) and how much fine
weight/value was consumed. - Show remaining fine weight/value by lot and
in total. - Provide a fine-silver receipt PDF.

## 5.13 Returns and replacements

Allow return against an existing invoice/order: - Select original
invoice and line item. - Returned quantity and weight. - Touch/purity
where applicable. - Reason (defect, wrong item, excess, other). -
Inspection status. - Outcome: restock, repair, send for rework,
scrap/reject, replace, or credit note. - Record accepted/rejected
quantity and weight separately. - Link replacement to original return. -
Create appropriate stock movement. - Create appropriate credit
note/ledger adjustment where applicable. - Do not automatically refund
cash or add returned goods to saleable stock. - Preserve audit trail and
original invoice.

## 5.14 Payments, dues and customer ledger

This is a high-priority feature.

Provide a dedicated **Customer Dues / Outstanding** page.

It should show: - Customer name. - Phone/contact. - Total billed
amount. - Total payments received. - Credit notes/adjustments. - Current
outstanding. - Due date / payment terms. - Days overdue. - Last payment
date. - Status: clear, due, overdue, advance/credit.

Features: - Search customers. - Filter by due/overdue/clear. - Sort
highest outstanding and oldest due. - Select date range. - Open customer
detail and full ledger. - Record full or partial payment. - Allocate
payment against one or more invoices, or keep it as customer
advance/unallocated credit. - Record payment method (cash, bank
transfer, UPI, cheque, other). - Add reference/transaction ID and
notes. - Print/export customer statement. - Share customer statement PDF
through native share sheet.

Ledger should be based on immutable/append-only financial entries: -
Invoice debit. - Payment credit. - Credit note. - Debit note. - Opening
balance. - Adjustment/reversal.

Formula for a simple balance:
`outstanding = opening_balance + invoice_debits + debit_notes - payments - credit_notes - allocated_credits`

Do not count fine-silver deposits as cash payments unless the business
explicitly records a valid settlement/adjustment between the metal
account and invoice.

The dues page must be configurable by date range and business. Show
totals that reconcile with customer ledgers.

## 5.15 Reports

Initial reports: - Sales by day/month/date range. - Customer-wise
sales. - Outstanding / ageing report. - Payment collection report. -
Product stock report. - Raw silver and fine silver balance reports. -
Manufacturing input/output/wastage report. - Returns report. - Rate-lock
and fine-silver usage report.

Export PDF/CSV where practical. Avoid implementing complex
accounting/tax reports until the business rules are confirmed.

## 5.16 Backup and restore

Local: - Provide manual backup export. - Provide automatic local backup
where supported and configurable. - Backup must include database data
and required metadata. - Validate backup integrity. - Provide restore
with a confirmation screen and pre-restore backup. - Never overwrite the
only copy without warning. - Keep a documented backup location for
Windows and Android.

Cloud: - Sync business data to Supabase when online. - Document Supabase
free-tier limitations and project pausing/backup limitations. - Provide
a clear cloud sync status. - Do not call synchronization a guaranteed
backup. - Do not assume free-tier cloud backups meet commercial
retention requirements.

------------------------------------------------------------------------

# 6. Initial navigation / screens

Recommended main navigation:

1.  Dashboard
2.  Customers
3.  Orders
4.  Manufacturing
5.  Inventory
6.  Packing
7.  Billing
8.  Returns
9.  Fine Silver
10. Silver Rates
11. Customer Dues
12. Payments
13. Reports
14. Settings

Windows: - Responsive desktop layout with sidebar navigation and data
tables. - Keyboard-friendly forms and search.

Android: - Responsive navigation rail/drawer/bottom navigation as
appropriate. - Touch-friendly controls. - Avoid overcrowded tables; use
cards or responsive lists.

Both platforms must use the same business logic and data model.

------------------------------------------------------------------------

# 7. Suggested database model

The final schema must be designed and reviewed before implementation.
This is a starting point, not permission to omit needed fields.

Core tables: - businesses - profiles - business_members -
business_settings - customers - suppliers - product_categories -
products - orders - order_items - production_batches -
production_inputs - production_outputs - stock_movements -
packing_records - invoices - invoice_items - payments -
payment_allocations - ledger_entries - returns - return_items -
credit_notes - silver_rates - rate_rules - rate_locks -
fine_silver_deposits - fine_silver_allocations - fine_silver_movements -
sync_outbox - sync_conflicts - audit_logs - app_settings

Use foreign keys, indexes, constraints, migrations and appropriate
decimal/integer precision. Every business-owned table must include a
business/shop ID. Use soft-delete or reversal workflows for financial
records rather than destructive deletion.

------------------------------------------------------------------------

# 8. Implementation phases

Do not skip phases. Each phase must be tested and reviewed before moving
forward.

## Phase 0 --- Project inspection and design

1.  Inspect the current repository and existing code.
2.  Confirm Flutter SDK and Windows/Android targets.
3.  Create `docs/` and put this plan there.
4.  Prepare architecture diagram and ERD.
5.  Propose database schema and migrations.
6.  List packages and confirm platform/licence compatibility.
7.  Identify unresolved business decisions.
8.  Do not implement large features yet.

Deliverables: - `docs/IMPLEMENTATION_PLAN.md` - `docs/ARCHITECTURE.md` -
`docs/DATABASE_SCHEMA.md` - `docs/OPEN_QUESTIONS.md`

## Phase 1 --- Flutter foundation and local database

1.  Create app shell and responsive Windows/Android navigation.
2.  Add theme and reusable form/table components.
3.  Add Riverpod and routing.
4.  Create SQLite database layer and migrations.
5.  Add business context and local business setup.
6.  Add repository interfaces.
7.  Add database tests and migration tests.

Acceptance: - App launches on Windows and Android. - Business data can
be created and read locally. - Core screens remain usable with internet
disabled.

## Phase 2 --- Customers, products and settings

1.  Business profile/settings.
2.  Customer CRUD and search.
3.  Product/category CRUD.
4.  Product quantity/weight/touch fields.
5.  Customer detail page and history placeholders.
6.  Tests for validation, persistence and business isolation.

## Phase 3 --- Orders, manufacturing and stock

1.  Create customer orders.
2.  Order status transitions.
3.  Manufacturing batch records.
4.  Material input/output/wastage calculations.
5.  Stock movement ledger.
6.  Finished stock and order allocation.
7.  Packing-ready status.
8.  Tests for partial production, stock movement and reconciliation.

## Phase 4 --- Silver rate and fine silver

1.  Manual market-rate entry first.
2.  Rate provider interface.
3.  Rate history and stale-rate indicator.
4.  Configurable markup rules.
5.  Rate locking.
6.  Fine silver deposit lots and touch calculation.
7.  Fine silver account and lot allocation.
8.  Tests for formulas, precision, locked rates and partial use.

Do not connect an unverified free API or scrape a website. Provider
integration requires a separate licence/availability check.

## Phase 5 --- Billing, PDF and sharing

1.  Invoice creation.
2.  Invoice snapshots and unique numbering.
3.  GST/non-GST configurable templates.
4.  PDF generation.
5.  Print on Windows.
6.  Share PDF using native share capability.
7.  Tests for totals, rounding, old invoice immutability and PDF
    generation.

## Phase 6 --- Payments, dues, ledger and returns

1.  Payment entry and allocation.
2.  Customer ledger.
3.  Customer dues dashboard.
4.  Overdue filters and ageing.
5.  Return inspection and resolution.
6.  Replacement and credit-note workflow.
7.  Tests for balance reconciliation, partial payment and return
    effects.

## Phase 7 --- Cloud sync and security

1.  Configure Supabase.
2.  Create cloud schema/migrations.
3.  Implement authentication and business membership.
4.  Add RLS policies.
5.  Implement outbox sync, retry and idempotency.
6.  Implement conflict review.
7.  Test offline-to-online sync and multi-device behavior.
8.  Test cross-business data isolation.
9.  Test cloud unavailability and local continuity.

## Phase 8 --- Backup, reports and production hardening

1.  Local backup/restore.
2.  Cloud backup documentation.
3.  Reports and exports.
4.  Performance and accessibility checks.
5.  Windows packaging.
6.  Android build.
7.  Full regression tests.
8.  User acceptance testing with sample wholesale workflows.

------------------------------------------------------------------------

# 9. Test plan and test cases

All tests must use sample/demo data and must not rely on a paid API.

## 9.1 Platform and offline tests

  -----------------------------------------------------------------------
  ID                      Test                    Expected result
  ----------------------- ----------------------- -----------------------
  PLAT-01                 Launch Windows build    App opens without
                                                  errors

  PLAT-02                 Launch Android build    App opens without
                                                  errors

  OFF-01                  Disable internet and    Customer saves locally
                          create customer         

  OFF-02                  Disable internet and    Order saves locally
                          create order            with pending sync

  OFF-03                  Close/reopen app        Saved data remains
                          offline                 available

  OFF-04                  Reconnect internet      Pending data syncs once

  OFF-05                  Backend unavailable     App continues local
                                                  operation

  OFF-06                  Sync request retried    No duplicate
                                                  bill/payment/stock
                                                  movement

  OFF-07                  Two devices edit        Conflict is detected;
                          conflicting stock       no silent overwrite
  -----------------------------------------------------------------------

## 9.2 Business isolation tests

  ID       Test                                              Expected result
  -------- ------------------------------------------------- -----------------------------------
  SEC-01   Business A reads its records                      Allowed
  SEC-02   Business A attempts to read Business B records    Denied
  SEC-03   Business A attempts to update Business B record   Denied
  SEC-04   User without membership accesses a business       Denied
  SEC-05   Switch active business                            Only selected business data shown

## 9.3 Silver rate and fine silver tests

  -----------------------------------------------------------------------
  ID                Test              Input             Expected result
  ----------------- ----------------- ----------------- -----------------
  RATE-01           Apply 2% markup   ₹150,000/kg       ₹153,000/kg

  RATE-02           Apply 2% markup   ₹200,000/kg       ₹204,000/kg

  RATE-03           Change markup to  ₹100,000/kg       ₹103,000/kg
                    3%                                  

  RATE-04           Convert kg to     ₹153,000/kg       ₹153/g
                    gram                                

  RATE-05           Market rate       Old invoice has   Old invoice
                    changes after     locked rate       unchanged
                    invoice                             

  RATE-06           API/source        Last known rate   Show stale
                    unavailable       exists            timestamp and
                                                        manual fallback

  RATE-07           Invalid negative  -100              Reject
                    rate                                

  FINE-01           Calculate fine    1,000 g at 925    925 g
                    weight            touch             

  FINE-02           Calculate fine    500 g at 999      499.5 g
                    weight            touch             

  FINE-03           Apply 2%          Fine value        ₹135,975.00
                    deduction         ₹138,750          (Confirmed OQ-SPEC-01)

  FINE-04           Rate lock then    Lock ₹150/g;      Original lock
                    market rises      later ₹155/g      remains ₹150/g

  FINE-05           Partial fine      Deposit 1,000     700 fine g
                    silver use        fine g; use 300 g remains

  FINE-06           Different deposit Different         Lots retain
                    lots              touches/rates     separate values

  FINE-07           Touch outside     1,001 or negative Reject
                    allowed range                       
  -----------------------------------------------------------------------

All calculations must use the defined precision and rounding policy.
Expected values above are examples; final rounding policy must be
documented.

## 9.4 Orders, manufacturing and stock tests

  -----------------------------------------------------------------------
  ID                      Test                    Expected result
  ----------------------- ----------------------- -----------------------
  ORD-01                  Create wholesale order  Order saved
                          for customer            

  ORD-02                  Edit draft order        Changes saved

  ORD-03                  Confirm order           Correct status
                                                  transition

  ORD-04                  Partially manufacture   Produced
                          order                   quantity/weight
                                                  recorded

  MFG-01                  Record raw input and    Material reconciliation
                          finished output         displayed

  MFG-02                  Record recoverable      Scrap tracked
                          scrap                   separately

  MFG-03                  Record process loss     Loss visible and
                                                  explained

  STOCK-01                Manufacture finished    Finished stock
                          goods                   increases

  STOCK-02                Consume raw silver      Raw stock decreases

  STOCK-03                Bill finished goods     Saleable stock
                                                  decreases

  STOCK-04                Return accepted into    Stock increases only
                          stock                   after acceptance

  STOCK-05                Attempt negative stock  Blocked unless
                                                  authorized override
  -----------------------------------------------------------------------

## 9.5 Billing and sharing tests

  --------------------------------------------------------------------------------
  ID                      Test                    Expected result
  ----------------------- ----------------------- --------------------------------
  BILL-01                 Create invoice          Invoice saved

  BILL-02                 Calculate quantity and  Correct line totals
                          weight                  

  BILL-03                 Apply configured markup Correct rate used

  BILL-04                 Generate PDF            PDF contains correct
                                                  business/customer/items/totals

  BILL-05                 Share invoice           Native share target opens where
                                                  supported

  BILL-06                 Reopen old invoice      Original values unchanged
                          after rate change       

  BILL-07                 Cancel issued invoice   Reversal/cancellation recorded;
                                                  no silent deletion

  BILL-08                 Create invoices on two  No duplicate invoice numbers
                          devices offline         after sync
  --------------------------------------------------------------------------------

## 9.6 Dues and ledger tests

  -----------------------------------------------------------------------
  ID                Test              Input             Expected result
  ----------------- ----------------- ----------------- -----------------
  LED-01            Opening balance + ₹5,000 + ₹10,000  ₹15,000 due
                    invoice                             

  LED-02            Record partial    ₹8,000            ₹7,000 due
                    payment                             

  LED-03            Record full       Remaining ₹7,000  Zero due
                    payment                             

  LED-04            Record advance    Payment exceeds   Advance/credit
                    payment           invoices          shown

  LED-05            Issue credit note ₹1,000            Outstanding
                                                        reduced by ₹1,000

  LED-06            Filter overdue    Due date passed   Correct customers
                    customers                           shown

  LED-07            Open customer     Customer selected Entries and
                    statement                           running balance
                                                        reconcile

  LED-08            Fine silver       Customer deposits Metal ledger
                    deposit           fine silver       changes; cash
                                                        ledger does not
                                                        change
                                                        automatically
  -----------------------------------------------------------------------

## 9.7 Returns tests

  -----------------------------------------------------------------------
  ID                      Test                    Expected result
  ----------------------- ----------------------- -----------------------
  RET-01                  Return against original Original reference
                          invoice                 retained

  RET-02                  Return 10 of 100 units  Accepted return
                                                  quantity is 10

  RET-03                  Inspect and restock     Stock increases only
                          return                  after acceptance

  RET-04                  Mark returned item for  Not added to saleable
                          repair                  stock

  RET-05                  Issue credit note       Customer balance
                                                  adjusted

  RET-06                  Create replacement      Replacement linked to
                                                  original return

  RET-07                  Return quantity exceeds Reject or require
                          invoiced quantity       authorized correction
  -----------------------------------------------------------------------

## 9.8 Backup and restore tests

  -----------------------------------------------------------------------
  ID                      Test                    Expected result
  ----------------------- ----------------------- -----------------------
  BK-01                   Create local backup     Backup file created

  BK-02                   Restore valid backup    Data restored and
                                                  verified

  BK-03                   Restore corrupt backup  Restore rejected with
                                                  clear message

  BK-04                   Restore over existing   User warned;
                          data                    pre-restore backup
                                                  created

  BK-05                   Cloud sync disabled     Local backup remains
                                                  usable
  -----------------------------------------------------------------------

------------------------------------------------------------------------

# 10. Acceptance criteria for the first usable release

The first usable release is accepted only when:

1.  Windows and Android builds launch successfully.
2.  Customer, product and business data can be saved offline.
3.  Customer orders can be created and tracked through manufacturing and
    packing-ready status.
4.  Raw material and finished stock movements are recorded correctly.
5.  Silver rate can be entered manually and markup calculated correctly.
6.  Fine silver deposits support different touches and separate rate
    locks.
7.  Bills can be generated as PDFs and shared through the native share
    interface.
8.  Customer payments and outstanding balances reconcile.
9.  The dues page shows correct customer-wise outstanding amounts.
10. Returns and replacements update stock and ledger correctly.
11. Cloud sync can resume after internet returns without duplicate
    transactions.
12. Business data is isolated.
13. Local backup and restore work.
14. All critical tests pass.
15. No paid service is required for the local demonstration.

------------------------------------------------------------------------

# 11. Unresolved business decisions --- do not guess

The following items must remain configurable or be confirmed with the
business owner:

-   Exact source/provider for live silver rates and its licence.
-   Whether a source rate is 999, 995 or another benchmark.
-   Whether markup applies before/after any purity adjustment.
-   Whether customer-specific pricing overrides default markup.
-   Fine silver touch-testing and acceptance procedure.
-   Whether deductions are applied to fine weight, rate or final value.
-   Whether fine silver is held as customer-owned metal or purchased
    outright in each transaction type.
-   When a rate is locked: deposit time, explicit agreement time, order
    confirmation or final bill.
-   Making-charge and wastage methods.
-   GST treatment and invoice format.
-   Invoice numbering rules across multiple offline devices.
-   Whether a return is restocked, repaired, reworked, rejected or
    credited.
-   Payment allocation rules and customer advance handling.

Do not invent answers. Build flexible fields and ask the project owner
when a decision is necessary.

------------------------------------------------------------------------

# 12. Antigravity master prompt

Copy the entire prompt below into Antigravity. Keep this document in the
repository as the source of truth.

------------------------------------------------------------------------

## MASTER PROMPT --- BUILD THE SILVER WHOLESALE MANAGEMENT SYSTEM

You are acting as a senior Flutter/Dart engineer, software architect,
database designer and QA engineer.

Build the **Silver Wholesale Manufacturing Management System** strictly
according to the attached `IMPLEMENTATION_PLAN.md`.

### A. Follow the specification

-   Read the complete implementation plan before coding.
-   Treat it as the authoritative source of truth.
-   Do not change the business model, feature scope, technology choices
    or non-negotiable rules.
-   Do not add features based on your own assumptions.
-   Do not omit requirements because they appear complicated.
-   If something is ambiguous, record it in `docs/OPEN_QUESTIONS.md` and
    ask for clarification.
-   Put optional ideas in `docs/FUTURE_ENHANCEMENTS.md`; do not
    implement them without approval.

### B. Project constraints

-   Flutter and Dart only for the application.
-   Windows desktop and Android must be supported.
-   Offline-first with SQLite as the local working database.
-   Supabase PostgreSQL is the proposed cloud backend for
    synchronization.
-   No paid APIs, subscriptions or paid plans during the first
    implementation.
-   Manual silver-rate entry must work even if no free rate API is
    available.
-   Use free/open-source dependencies with suitable licences.
-   Do not use a service-role secret in the client application.
-   Do not scrape websites for silver prices.
-   Do not make the application dependent on internet access.
-   Do not implement delivery tracking or transporter management.

### C. Engineering requirements

1.  Inspect the existing repository before changing files.
2.  Report the current project structure and identify existing reusable
    code.
3.  Use a feature-first architecture and repository pattern.
4.  Separate UI, business logic and persistence.
5.  Use Riverpod for state management unless an existing approved
    architecture already uses another compatible approach; if so,
    explain before changing it.
6.  Use database migrations.
7.  Use stable UUIDs for records.
8.  Use safe numeric precision for money, silver weight and rates.
9.  Use database transactions for related local operations.
10. Keep an audit history for important financial, rate and stock
    changes.
11. Implement an outbox-based sync mechanism with retry and idempotency.
12. Never silently overwrite conflicting stock, money or fine-silver
    transactions.
13. Apply cloud-side business isolation with Supabase RLS.
14. Keep old invoices and rate locks immutable.
15. Add unit, widget and integration tests.
16. Keep Windows and Android behavior consistent.
17. Use clear error messages and loading/empty states.
18. Do not leave fake buttons or non-functional screens. If a screen is
    not implemented yet, label it clearly as planned/disabled.
19. Do not claim a feature is complete until its tests pass.
20. Document setup, environment variables and build commands without
    exposing secrets.

### D. Development method

Work in small, reviewable phases.

**Step 1 --- Inspect and plan** - Inspect repository. - Check
Flutter/Dart versions and enabled platforms. - Read this implementation
plan. - Produce architecture and ERD. - Propose local SQLite and
Supabase schemas. - List dependencies with reasons and licence/platform
compatibility. - Identify unresolved questions. - Do not start all
modules at once.

**Step 2 --- Present the plan** Before substantial coding, show: -
Proposed folder structure. - Database tables and relationships. - Sync
design. - Security design. - Phase-by-phase tasks. - Risks and open
questions.

Wait for approval if any decision changes the agreed specification.

**Step 3 --- Implement one phase at a time** For each phase: - State the
exact tasks. - Implement only that phase. - Run formatter and static
analysis. - Run relevant automated tests. - Fix failures. - Summarize
files changed. - Explain how to run and verify the feature. - Update
project documentation. - Do not proceed to the next phase until the
current phase is reviewed.

**Step 4 --- Verify** - Run Windows build. - Run Android build. - Run
offline tests. - Run database and calculation tests. - Run security and
tenant-isolation tests. - Run sync/retry/duplicate tests. - Run
backup/restore tests. - Report any unavailable test environment
honestly.

### E. Business logic that must not be altered

-   The software is for wholesale silver manufacturing, not retail POS.
-   A customer can place an order for products/weight.
-   Manufacturing is recorded in the karkhana.
-   Raw material, finished goods, scrap and wastage must be
    distinguishable.
-   Packing is a simple readiness/packing step, not logistics tracking.
-   Bills can be exported as PDF and shared using the native share
    interface.
-   The application must include customer-wise outstanding dues and a
    detailed ledger.
-   Returns must link to original invoices/orders and support
    inspection, restock, repair, rework, rejection, replacement and
    credit-note outcomes.
-   Silver rate markup is percentage-based and configurable.
-   Historical bills must preserve their original rate and calculations.
-   Fine silver must support different touches/purities.
-   Fine weight formula: `gross_weight × touch / 1000`.
-   Fine silver deposits must have separate lots and locked rates.
-   Fine silver account and cash/customer financial ledger must remain
    separate unless an explicit settlement is recorded.
-   Customer/business data must be isolated by business ID.
-   Offline use must continue when cloud services are unavailable.

### F. UI expectations

Create a professional, modern, practical business application: - Clear
dashboard. - Fast customer and product search. - Efficient billing
forms. - Readable data tables on Windows. - Touch-friendly screens on
Android. - Consistent navigation. - Clear sync status. - Clear stale
silver-rate warning. - Clear customer outstanding indicators. - Do not
sacrifice business usability for decorative animations.

### G. First task

Do not immediately generate the entire application.

Start with **Phase 0: Project Inspection and Design**.

Read the complete plan, inspect the repository and return: 1. Current
repository assessment. 2. Proposed architecture. 3. Proposed database
schema and ERD. 4. Offline-first sync design. 5. Security and
multi-business isolation design. 6. Package/dependency list with
reasons. 7. Open business questions. 8. Phase 1 implementation plan. 9.
Risks and testing strategy.

Do not begin Phase 1 until the project owner reviews and approves the
Phase 0 design.

**The implementation plan is the authority. Do not reinterpret it or
replace it with your own product idea.**

------------------------------------------------------------------------

# 13. How to use this document

1.  Create/open the Flutter project in Antigravity.
2.  Add this file to the project as `docs/IMPLEMENTATION_PLAN.md`.
3.  Copy the **Master Prompt** section into Antigravity.
4.  Ask Antigravity to complete Phase 0 only.
5.  Review the architecture, database schema and open questions.
6.  Approve Phase 1 only after the plan matches the business
    requirements.
7.  Continue phase by phase and run the listed tests.

**Do not ask Antigravity to build the entire project in one prompt.** A
phased implementation will be easier to understand, debug, test and
maintain.

------------------------------------------------------------------------

## Implementation Progress Log

- **Phase 0:** Completed and approved with review corrections (baseline commit `354d4b8`).
- **Phase 1:** Completed — Flutter Windows/Android scaffold, Riverpod, GoRouter responsive shell, fixed-precision integer value objects, SQLite Migration `v1`, local business setup/switching, repository interfaces, tests, and debug builds.
- **Phase 2:** Implemented (pending owner review) — Migration `v2` (`customers`, `suppliers` schema-only, `product_categories`, `products`, append-only `ledger_entries`, additive `business_settings` defaults), Customer Management, Product & Category Management, and Editable Business Settings (with `file_picker` logo storage). Verified with `dart format`, `flutter analyze` (0 issues), `flutter test --timeout 30s` (34/34 passed), and debug builds.
- **Phase 3 (Silver Rates & Wholesale Orders):** Implemented (pending owner review) — Migration `v3` (`silver_rates`, `rate_locks`, `orders`, `order_items`, `order_status_history` with immutability triggers), Silver Rate Management (manual entry, markup & separate fine silver valuation snapshots, stale indicator, immutable history, explicit correction workflow, `ManualOnlyRateProvider` interface), Wholesale Order Management (`draft`/`confirmed`/`cancelled` lifecycle, multi-product weight/piece pricing, rate locking, manual override with mandatory reason, transactional numbering, status history), luxury ivory/navy/champagne-gold UI theme, and `docs/COLLEGE_PROJECT_EXPLANATION.md`.
- **Phase 4 (Manufacturing, Inventory & Packing):** Implemented (pending owner review) — Migration `v4` (`stock_items`, append-only `stock_movements`, `production_batches` with completed/cancelled immutability triggers, `production_inputs`, `production_outputs`, `packing_records`), Manufacturing Management (batch lifecycle, order-linked & stock batches, raw/scrap inputs, finished/scrap outputs, separate gross/fine reconciliation keeping unexplained difference visible and never auto-posting loss, atomic completion & scrap reuse, cancel with reason), Inventory Management (raw/WIP/finished/scrap balances derived from append-only movements, owner-only negative-stock override with audit reason, movement history, customer-owned fine silver excluded), and Packing Management (internal partial/full packing allocations `PK-<batch>-<seq>` with no courier/LR/delivery tracking and zero `stock_movements` mutation). Verified with `dart format`, `flutter analyze` (0 issues), and `flutter test --timeout 30s` (50/50 passed).
- **Phase 5 (Billing, GST/Non-GST Invoices, PDF, Payments, Customer Dues & Ledger):** Implemented (pending owner review) — Migration `v5` (`invoices`, `invoice_items`, `payments`, append-only `payment_allocations`, `credit_notes`, `credit_note_items`, plus additive `require_packing_before_billing` flag), reusing `ledger_entries` (`v2`) and `document_sequences` (`v1`). Includes pure BigInt `InvoiceCalculator`, GST (`CGST+SGST` / `IGST`) & Non-GST PDF generation via `pdf` + `printing` (preview, Windows print, Android native share), partial invoicing & overbilling prevention, immutable invoice snapshots, payments + multi-invoice allocation + unallocated advances + reversals (no double subtraction), Customer Dues dashboard, and financial-only credit notes (never modifies physical inventory).
- **Phase 6 (Sales Returns & Inspection, Fine Silver Metal Accounts, 10 Live Reports & Safe Local Backup/Restore):** Implemented (pending owner review) — Migration `v6` (`sales_returns`, `sales_return_items`, `fine_silver_deposits`, append-only `fine_silver_movements`, plus additive `business_settings.default_fine_ownership_mode` defaulting to `'ask'`) and Migration `v7` (direct manufacturing batch UI picker for customer-owned fine silver lots). Features inspection-gated returns, explicit fine-silver ownership, `FINE-03 = ₹135,975.00`, 10 SQLite reports with CSV/PDF export, and verified local `VACUUM INTO` backup & safety-backup restore.
- **Phase 7 (Supabase Auth, Multi-Business Cloud Sync & Conflict Resolution):** Local client architecture, SQLite Migration `v8` (`sync_outbox` extensions + `sync_cursors`), `SupabaseConfig` (rejecting `service_role`), `SecureSupabaseStorage`, `CloudAuthController`, `SyncEngine` (dependency ordering, idempotency, backoff retry, pull cursors, conflict review UI), and PostgreSQL SQL migrations + RLS verification script implemented. **Mocked tests passed; real live Supabase cloud RLS & two-user tests remain PENDING until the user creates a Supabase project and supplies `--dart-define` credentials.**
- **Phase 8 (Live Dashboard, PDFs, Hardened Backup/Restore, Docs & Release Verification):** Replaced the Phase 1 Dashboard placeholder with a live SQLite-derived Business Dashboard (`Today`/`7 Days`/`30 Days`/`This FY`, zero double-counting, separate customer-owned metal vs business stock); wired real **Customer Detail → Orders** tab; added **Customer Statement PDF** & **Fine-Silver Deposit Receipt PDF**; upgraded `BackupService` with `crypto` SHA-256 JSON manifests, daily automatic backup (`auto_vp_silver_backup_*.db`, retaining last `7` successful auto-backups while never pruning manual or safety backups), strict checksum/integrity/FK/schema restore validation, and safe live DB reopen with fallback; audited all 10 reports & composite indexes (no `MigrationV9` needed); and added [BACKUP_AND_RECOVERY.md](BACKUP_AND_RECOVERY.md), [RELEASE_AND_PACKAGING.md](RELEASE_AND_PACKAGING.md), and [UAT_CHECKLIST.md](UAT_CHECKLIST.md). **Live Supabase cloud RLS (`OQ-P7-01`), CA GST validation (`OQ-P5-03`), SQLCipher (`OQ-TECH-05`), and private Android release signing remain pending before commercial deployment.**
