import 'package:sqflite_common/sqlite_api.dart';

import 'migration.dart';

/// Phase 5 schema migration (`v5`):
/// Billing, GST/Non-GST Invoices, Payments, Allocations & Credit Notes.
///
/// Design invariants:
/// - Forward-only; never modifies `MigrationV1`–`MigrationV4`.
/// - Reuses `ledger_entries` (Migration `v2`) as the single source of truth
///   for customer balances so payments are NEVER subtracted twice.
/// - Reuses `document_sequences` (Migration `v1`) for `invoice`, `payment`,
///   and `credit_note` numbering.
/// - All finalized invoices, invoice items, payments, allocations, and credit
///   notes are protected by SQLite immutability/append-only triggers while
///   still allowing sync metadata updates (`sync_status`, `server_updated_at`).
/// - Credit notes adjust financial ledger/dues ONLY and never modify
///   physical inventory (`stock_movements`).
final class MigrationV5 implements DatabaseMigration {
  const MigrationV5();

  @override
  int get version => 5;

  @override
  String get name => 'phase5_billing_payments_credit_notes';

  @override
  Future<void> up(DatabaseExecutor db) async {
    // Optional business policy: allow billing before packing (default 0).
    await db.execute('''
      ALTER TABLE business_settings
      ADD COLUMN require_packing_before_billing INTEGER NOT NULL DEFAULT 0
        CHECK (require_packing_before_billing IN (0, 1));
    ''');

    // -------------------------------------------------------------------------
    // 1. Invoices (draft editable; finalized/cancelled snapshot immutable)
    // -------------------------------------------------------------------------
    await db.execute('''
      CREATE TABLE invoices (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        invoice_number TEXT NOT NULL,
        order_id TEXT,
        order_number_snapshot TEXT,
        customer_id TEXT NOT NULL,
        invoice_type TEXT NOT NULL CHECK (invoice_type IN ('gst', 'non_gst')),
        status TEXT NOT NULL DEFAULT 'draft'
          CHECK (status IN ('draft', 'finalized', 'partially_paid', 'paid', 'overdue', 'cancelled')),
        tax_mode TEXT NOT NULL DEFAULT 'none'
          CHECK (tax_mode IN ('none', 'cgst_sgst', 'igst')),
        place_of_supply TEXT,
        invoice_date TEXT NOT NULL,
        due_date TEXT NOT NULL,
        payment_terms_days INTEGER NOT NULL DEFAULT 0 CHECK (payment_terms_days >= 0),
        -- Frozen business snapshot
        business_name_snapshot TEXT NOT NULL,
        business_gstin_snapshot TEXT,
        business_address_snapshot TEXT,
        -- Frozen customer snapshot
        customer_name_snapshot TEXT NOT NULL,
        customer_gstin_snapshot TEXT,
        customer_address_snapshot TEXT,
        customer_state_snapshot TEXT,
        -- Rounding policy snapshot
        rounding_mode TEXT NOT NULL DEFAULT 'half_up'
          CHECK (rounding_mode IN ('half_up', 'half_even', 'floor', 'ceil')),
        invoice_total_rounding TEXT NOT NULL DEFAULT 'none'
          CHECK (invoice_total_rounding IN ('none', 'nearest_rupee')),
        -- Integer totals (paise / mg)
        total_quantity INTEGER NOT NULL DEFAULT 0 CHECK (total_quantity >= 0),
        total_gross_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_gross_weight_mg >= 0),
        total_fine_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_fine_weight_mg >= 0),
        silver_subtotal_paise INTEGER NOT NULL DEFAULT 0 CHECK (silver_subtotal_paise >= 0),
        making_charges_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (making_charges_total_paise >= 0),
        wastage_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (wastage_total_paise >= 0),
        discount_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (discount_total_paise >= 0),
        taxable_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (taxable_total_paise >= 0),
        cgst_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (cgst_total_paise >= 0),
        sgst_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (sgst_total_paise >= 0),
        igst_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (igst_total_paise >= 0),
        tax_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (tax_total_paise >= 0),
        round_off_paise INTEGER NOT NULL DEFAULT 0,
        grand_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (grand_total_paise >= 0),
        amount_in_words TEXT NOT NULL DEFAULT '',
        terms_and_conditions TEXT,
        notes TEXT,
        -- Complete immutable JSON snapshot captured at finalization for PDF
        document_snapshot_json TEXT,
        ledger_entry_id TEXT,
        finalized_at TEXT,
        finalized_by TEXT REFERENCES profiles(id),
        cancelled_at TEXT,
        cancelled_by TEXT REFERENCES profiles(id),
        cancellation_reason TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        row_version INTEGER NOT NULL DEFAULT 1,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        UNIQUE (business_id, invoice_number),
        FOREIGN KEY (business_id, order_id)
          REFERENCES orders(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, customer_id)
          REFERENCES customers(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, ledger_entry_id)
          REFERENCES ledger_entries(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // -------------------------------------------------------------------------
    // 2. Invoice Items
    // -------------------------------------------------------------------------
    await db.execute('''
      CREATE TABLE invoice_items (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        invoice_id TEXT NOT NULL,
        order_item_id TEXT,
        product_id TEXT NOT NULL,
        product_name_snapshot TEXT NOT NULL,
        sku_snapshot TEXT NOT NULL,
        hsn_code_snapshot TEXT,
        description TEXT,
        quantity INTEGER NOT NULL DEFAULT 0 CHECK (quantity >= 0),
        gross_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (gross_weight_mg >= 0),
        touch_x100 INTEGER
          CHECK (touch_x100 IS NULL OR (touch_x100 >= 0 AND touch_x100 <= 100000)),
        fine_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (fine_weight_mg >= 0),
        pricing_basis TEXT NOT NULL DEFAULT 'per_gram'
          CHECK (pricing_basis IN ('per_gram', 'per_kg', 'per_piece')),
        locked_base_rate_paise_per_kg INTEGER NOT NULL DEFAULT 0,
        markup_pct_x10000 INTEGER NOT NULL DEFAULT 0,
        original_rate_micro_inr_per_g INTEGER NOT NULL DEFAULT 0,
        applied_rate_micro_inr_per_g INTEGER NOT NULL DEFAULT 0,
        unit_price_paise INTEGER CHECK (unit_price_paise IS NULL OR unit_price_paise >= 0),
        is_manual_price_override INTEGER NOT NULL DEFAULT 0 CHECK (is_manual_price_override IN (0, 1)),
        override_reason TEXT,
        silver_value_paise INTEGER NOT NULL DEFAULT 0 CHECK (silver_value_paise >= 0),
        making_charge_basis TEXT NOT NULL DEFAULT 'none'
          CHECK (making_charge_basis IN ('none', 'per_gram', 'per_kg', 'per_piece', 'flat')),
        making_charge_rate_paise INTEGER NOT NULL DEFAULT 0 CHECK (making_charge_rate_paise >= 0),
        making_charge_paise INTEGER NOT NULL DEFAULT 0 CHECK (making_charge_paise >= 0),
        wastage_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (wastage_pct_x10000 >= 0),
        wastage_value_paise INTEGER NOT NULL DEFAULT 0 CHECK (wastage_value_paise >= 0),
        discount_paise INTEGER NOT NULL DEFAULT 0 CHECK (discount_paise >= 0),
        taxable_value_paise INTEGER NOT NULL DEFAULT 0 CHECK (taxable_value_paise >= 0),
        gst_rate_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (gst_rate_pct_x10000 >= 0),
        cgst_paise INTEGER NOT NULL DEFAULT 0 CHECK (cgst_paise >= 0),
        sgst_paise INTEGER NOT NULL DEFAULT 0 CHECK (sgst_paise >= 0),
        igst_paise INTEGER NOT NULL DEFAULT 0 CHECK (igst_paise >= 0),
        line_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (line_total_paise >= 0),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, invoice_id)
          REFERENCES invoices(business_id, id) ON DELETE CASCADE,
        FOREIGN KEY (business_id, order_item_id)
          REFERENCES order_items(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, product_id)
          REFERENCES products(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // -------------------------------------------------------------------------
    // 3. Payments (no delete; reversal only)
    // -------------------------------------------------------------------------
    await db.execute('''
      CREATE TABLE payments (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        payment_number TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        payment_date TEXT NOT NULL,
        amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
        payment_method TEXT NOT NULL
          CHECK (payment_method IN ('cash', 'upi', 'bank_transfer', 'cheque', 'other')),
        reference_number TEXT,
        notes TEXT,
        status TEXT NOT NULL DEFAULT 'posted'
          CHECK (status IN ('posted', 'reversed')),
        ledger_entry_id TEXT,
        reversal_ledger_entry_id TEXT,
        reversed_at TEXT,
        reversed_by TEXT REFERENCES profiles(id),
        reversal_reason TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        row_version INTEGER NOT NULL DEFAULT 1,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        UNIQUE (business_id, payment_number),
        FOREIGN KEY (business_id, customer_id)
          REFERENCES customers(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, ledger_entry_id)
          REFERENCES ledger_entries(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, reversal_ledger_entry_id)
          REFERENCES ledger_entries(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // -------------------------------------------------------------------------
    // 4. Payment Allocations (append-only; NEVER creates extra ledger entries)
    // -------------------------------------------------------------------------
    await db.execute('''
      CREATE TABLE payment_allocations (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        payment_id TEXT NOT NULL,
        invoice_id TEXT NOT NULL,
        amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
        is_reversal INTEGER NOT NULL DEFAULT 0 CHECK (is_reversal IN (0, 1)),
        reversal_of_id TEXT,
        allocated_at TEXT NOT NULL,
        notes TEXT,
        created_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, payment_id)
          REFERENCES payments(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, invoice_id)
          REFERENCES invoices(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, reversal_of_id)
          REFERENCES payment_allocations(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // -------------------------------------------------------------------------
    // 5. Credit Notes & Items (financial credit only; NEVER touches inventory)
    // -------------------------------------------------------------------------
    await db.execute('''
      CREATE TABLE credit_notes (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        credit_note_number TEXT NOT NULL,
        invoice_id TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        credit_date TEXT NOT NULL,
        reason TEXT NOT NULL,
        tax_mode TEXT NOT NULL DEFAULT 'none'
          CHECK (tax_mode IN ('none', 'cgst_sgst', 'igst')),
        taxable_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (taxable_total_paise >= 0),
        cgst_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (cgst_total_paise >= 0),
        sgst_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (sgst_total_paise >= 0),
        igst_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (igst_total_paise >= 0),
        tax_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (tax_total_paise >= 0),
        total_amount_paise INTEGER NOT NULL CHECK (total_amount_paise > 0),
        ledger_entry_id TEXT,
        status TEXT NOT NULL DEFAULT 'issued' CHECK (status IN ('issued')),
        created_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        UNIQUE (business_id, credit_note_number),
        FOREIGN KEY (business_id, invoice_id)
          REFERENCES invoices(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, customer_id)
          REFERENCES customers(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, ledger_entry_id)
          REFERENCES ledger_entries(business_id, id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE credit_note_items (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        credit_note_id TEXT NOT NULL,
        invoice_item_id TEXT,
        product_id TEXT,
        description TEXT NOT NULL,
        credited_qty INTEGER NOT NULL DEFAULT 0 CHECK (credited_qty >= 0),
        credited_gross_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (credited_gross_weight_mg >= 0),
        taxable_amount_paise INTEGER NOT NULL DEFAULT 0 CHECK (taxable_amount_paise >= 0),
        gst_rate_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (gst_rate_pct_x10000 >= 0),
        cgst_paise INTEGER NOT NULL DEFAULT 0 CHECK (cgst_paise >= 0),
        sgst_paise INTEGER NOT NULL DEFAULT 0 CHECK (sgst_paise >= 0),
        igst_paise INTEGER NOT NULL DEFAULT 0 CHECK (igst_paise >= 0),
        line_total_paise INTEGER NOT NULL CHECK (line_total_paise >= 0),
        created_at TEXT NOT NULL,
        server_updated_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, credit_note_id)
          REFERENCES credit_notes(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, invoice_item_id)
          REFERENCES invoice_items(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, product_id)
          REFERENCES products(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // -------------------------------------------------------------------------
    // Indexes
    // -------------------------------------------------------------------------
    await db.execute(
      'CREATE INDEX idx_invoices_business_customer ON invoices (business_id, customer_id, invoice_date DESC);',
    );
    await db.execute(
      'CREATE INDEX idx_invoices_business_status ON invoices (business_id, status);',
    );
    await db.execute(
      'CREATE INDEX idx_invoices_business_date ON invoices (business_id, invoice_date DESC);',
    );
    await db.execute(
      'CREATE INDEX idx_invoices_business_due_date ON invoices (business_id, due_date);',
    );
    await db.execute(
      'CREATE INDEX idx_invoices_business_order ON invoices (business_id, order_id);',
    );
    await db.execute(
      'CREATE INDEX idx_invoice_items_invoice ON invoice_items (business_id, invoice_id);',
    );
    await db.execute(
      'CREATE INDEX idx_invoice_items_order_item ON invoice_items (business_id, order_item_id);',
    );
    await db.execute(
      'CREATE INDEX idx_payments_business_customer_date ON payments (business_id, customer_id, payment_date DESC);',
    );
    await db.execute(
      'CREATE INDEX idx_payments_business_date ON payments (business_id, payment_date DESC);',
    );
    await db.execute(
      'CREATE INDEX idx_allocations_payment ON payment_allocations (business_id, payment_id);',
    );
    await db.execute(
      'CREATE INDEX idx_allocations_invoice ON payment_allocations (business_id, invoice_id);',
    );
    await db.execute(
      'CREATE INDEX idx_credit_notes_invoice ON credit_notes (business_id, invoice_id);',
    );
    await db.execute(
      'CREATE INDEX idx_credit_notes_customer ON credit_notes (business_id, customer_id);',
    );
    await db.execute(
      'CREATE INDEX idx_ledger_business_source ON ledger_entries (business_id, source_type, source_id);',
    );

    // -------------------------------------------------------------------------
    // Immutability & append-only triggers
    // -------------------------------------------------------------------------
    await db.execute('''
      CREATE TRIGGER trg_finalized_invoices_no_delete
      BEFORE DELETE ON invoices
      WHEN OLD.status != 'draft'
      BEGIN
        SELECT RAISE(ABORT, 'Finalized or cancelled invoices cannot be deleted');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_finalized_invoices_immutable
      BEFORE UPDATE ON invoices
      WHEN OLD.status != 'draft'
        AND (
          NEW.id IS NOT OLD.id
          OR NEW.business_id IS NOT OLD.business_id
          OR NEW.invoice_number IS NOT OLD.invoice_number
          OR NEW.order_id IS NOT OLD.order_id
          OR NEW.customer_id IS NOT OLD.customer_id
          OR NEW.invoice_type IS NOT OLD.invoice_type
          OR NEW.tax_mode IS NOT OLD.tax_mode
          OR NEW.invoice_date IS NOT OLD.invoice_date
          OR NEW.due_date IS NOT OLD.due_date
          OR NEW.business_name_snapshot IS NOT OLD.business_name_snapshot
          OR NEW.business_gstin_snapshot IS NOT OLD.business_gstin_snapshot
          OR NEW.customer_name_snapshot IS NOT OLD.customer_name_snapshot
          OR NEW.customer_gstin_snapshot IS NOT OLD.customer_gstin_snapshot
          OR NEW.silver_subtotal_paise IS NOT OLD.silver_subtotal_paise
          OR NEW.making_charges_total_paise IS NOT OLD.making_charges_total_paise
          OR NEW.wastage_total_paise IS NOT OLD.wastage_total_paise
          OR NEW.discount_total_paise IS NOT OLD.discount_total_paise
          OR NEW.taxable_total_paise IS NOT OLD.taxable_total_paise
          OR NEW.cgst_total_paise IS NOT OLD.cgst_total_paise
          OR NEW.sgst_total_paise IS NOT OLD.sgst_total_paise
          OR NEW.igst_total_paise IS NOT OLD.igst_total_paise
          OR NEW.tax_total_paise IS NOT OLD.tax_total_paise
          OR NEW.round_off_paise IS NOT OLD.round_off_paise
          OR NEW.grand_total_paise IS NOT OLD.grand_total_paise
          OR NEW.document_snapshot_json IS NOT OLD.document_snapshot_json
          OR NEW.finalized_at IS NOT OLD.finalized_at
          OR (OLD.status = 'cancelled' AND NEW.status IS NOT OLD.status)
          OR (OLD.status != 'cancelled' AND NEW.status = 'draft')
        )
      BEGIN
        SELECT RAISE(ABORT, 'Finalized invoice snapshot columns are immutable');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_finalized_invoice_items_no_delete
      BEFORE DELETE ON invoice_items
      WHEN EXISTS (
        SELECT 1 FROM invoices i
        WHERE i.id = OLD.invoice_id
          AND i.business_id = OLD.business_id
          AND i.status != 'draft'
      )
      BEGIN
        SELECT RAISE(ABORT, 'Items of finalized invoices cannot be deleted');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_finalized_invoice_items_immutable
      BEFORE UPDATE ON invoice_items
      WHEN EXISTS (
        SELECT 1 FROM invoices i
        WHERE i.id = OLD.invoice_id
          AND i.business_id = OLD.business_id
          AND i.status != 'draft'
      )
      AND (
        NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.invoice_id IS NOT OLD.invoice_id
        OR NEW.product_id IS NOT OLD.product_id
        OR NEW.quantity IS NOT OLD.quantity
        OR NEW.gross_weight_mg IS NOT OLD.gross_weight_mg
        OR NEW.fine_weight_mg IS NOT OLD.fine_weight_mg
        OR NEW.applied_rate_micro_inr_per_g IS NOT OLD.applied_rate_micro_inr_per_g
        OR NEW.silver_value_paise IS NOT OLD.silver_value_paise
        OR NEW.making_charge_paise IS NOT OLD.making_charge_paise
        OR NEW.wastage_value_paise IS NOT OLD.wastage_value_paise
        OR NEW.discount_paise IS NOT OLD.discount_paise
        OR NEW.taxable_value_paise IS NOT OLD.taxable_value_paise
        OR NEW.cgst_paise IS NOT OLD.cgst_paise
        OR NEW.sgst_paise IS NOT OLD.sgst_paise
        OR NEW.igst_paise IS NOT OLD.igst_paise
        OR NEW.line_total_paise IS NOT OLD.line_total_paise
      )
      BEGIN
        SELECT RAISE(ABORT, 'Items of finalized invoices are immutable');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_payments_no_delete
      BEFORE DELETE ON payments
      BEGIN
        SELECT RAISE(ABORT, 'payments cannot be deleted; use reversal entries');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_payments_immutable
      BEFORE UPDATE ON payments
      WHEN NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.payment_number IS NOT OLD.payment_number
        OR NEW.customer_id IS NOT OLD.customer_id
        OR NEW.payment_date IS NOT OLD.payment_date
        OR NEW.amount_paise IS NOT OLD.amount_paise
        OR NEW.payment_method IS NOT OLD.payment_method
        OR NEW.created_at IS NOT OLD.created_at
        OR (OLD.status = 'reversed' AND NEW.status IS NOT OLD.status)
      BEGIN
        SELECT RAISE(ABORT, 'Payment core fields are immutable; use reversal');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_payment_allocations_no_delete
      BEFORE DELETE ON payment_allocations
      BEGIN
        SELECT RAISE(ABORT, 'payment_allocations is append-only; use reversal rows');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_payment_allocations_immutable
      BEFORE UPDATE ON payment_allocations
      WHEN NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.payment_id IS NOT OLD.payment_id
        OR NEW.invoice_id IS NOT OLD.invoice_id
        OR NEW.amount_paise IS NOT OLD.amount_paise
        OR NEW.is_reversal IS NOT OLD.is_reversal
        OR NEW.reversal_of_id IS NOT OLD.reversal_of_id
        OR NEW.created_at IS NOT OLD.created_at
      BEGIN
        SELECT RAISE(ABORT, 'payment_allocations business columns are immutable');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_credit_notes_no_delete
      BEFORE DELETE ON credit_notes
      BEGIN
        SELECT RAISE(ABORT, 'credit_notes cannot be deleted');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_credit_notes_immutable
      BEFORE UPDATE ON credit_notes
      WHEN NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.credit_note_number IS NOT OLD.credit_note_number
        OR NEW.invoice_id IS NOT OLD.invoice_id
        OR NEW.customer_id IS NOT OLD.customer_id
        OR NEW.credit_date IS NOT OLD.credit_date
        OR NEW.taxable_total_paise IS NOT OLD.taxable_total_paise
        OR NEW.cgst_total_paise IS NOT OLD.cgst_total_paise
        OR NEW.sgst_total_paise IS NOT OLD.sgst_total_paise
        OR NEW.igst_total_paise IS NOT OLD.igst_total_paise
        OR NEW.tax_total_paise IS NOT OLD.tax_total_paise
        OR NEW.total_amount_paise IS NOT OLD.total_amount_paise
        OR NEW.created_at IS NOT OLD.created_at
      BEGIN
        SELECT RAISE(ABORT, 'credit_notes business columns are immutable');
      END;
    ''');
  }
}
