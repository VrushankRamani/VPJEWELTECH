import 'package:sqflite/sqflite.dart';

import '../database_migration.dart';

/// Migration v6 — Phase 6 Payments, Allocations, Financial Ledger, Returns &
/// Credit Notes.
///
/// Includes idempotent backfill into `ledger_entries` for existing `v5`
/// customers with non-zero `opening_balance_paise` and already-`issued` /
/// `cancelled` `invoices` (zero double-counting).
///
/// Phase 7+ tables/packages are intentionally deferred.
class MigrationV6 implements DatabaseMigration {
  const MigrationV6();

  @override
  int get version => 6;

  @override
  String get description =>
      'Add payments, allocations, ledger_entries, returns, return_items, credit_notes, and backfill v5 balances';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE payments (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        payment_number TEXT NOT NULL,
        payment_date TEXT NOT NULL,
        amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
        method TEXT NOT NULL CHECK (method IN ('cash', 'bank_transfer', 'upi', 'cheque', 'other', 'metal_settlement')),
        reference_no TEXT,
        notes TEXT,
        status TEXT NOT NULL DEFAULT 'posted' CHECK (status IN ('posted', 'reversed')),
        reversal_of_id TEXT,
        reversal_reason TEXT,
        idempotency_key TEXT NOT NULL UNIQUE,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        UNIQUE (business_id, payment_number),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE RESTRICT,
        FOREIGN KEY (reversal_of_id) REFERENCES payments(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_payments_business_customer
        ON payments(business_id, customer_id, payment_date DESC);
    ''');

    await db.execute('''
      CREATE TABLE payment_allocations (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        payment_id TEXT NOT NULL,
        invoice_id TEXT NOT NULL,
        allocated_paise INTEGER NOT NULL CHECK (allocated_paise > 0),
        allocated_at TEXT NOT NULL,
        created_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (payment_id) REFERENCES payments(id) ON DELETE RESTRICT,
        FOREIGN KEY (invoice_id) REFERENCES invoices(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_payment_allocations_invoice
        ON payment_allocations(business_id, invoice_id);
    ''');

    await db.execute('''
      CREATE INDEX idx_payment_allocations_payment
        ON payment_allocations(business_id, payment_id);
    ''');

    // Append-only financial ledger (separate from customer fine silver).
    // Running balance = SUM(debit_paise) - SUM(credit_paise).
    await db.execute('''
      CREATE TABLE ledger_entries (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        entry_date TEXT NOT NULL,
        entry_type TEXT NOT NULL CHECK (entry_type IN ('opening_balance', 'invoice_debit', 'payment_credit', 'credit_note', 'debit_note', 'adjustment', 'reversal')),
        debit_paise INTEGER NOT NULL DEFAULT 0 CHECK (debit_paise >= 0),
        credit_paise INTEGER NOT NULL DEFAULT 0 CHECK (credit_paise >= 0),
        source_type TEXT,
        source_id TEXT,
        description TEXT NOT NULL,
        reversal_of_id TEXT,
        idempotency_key TEXT NOT NULL UNIQUE,
        created_by TEXT,
        created_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE RESTRICT,
        FOREIGN KEY (reversal_of_id) REFERENCES ledger_entries(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_ledger_entries_customer_date
        ON ledger_entries(business_id, customer_id, entry_date, created_at);
    ''');

    await db.execute('''
      CREATE TABLE returns (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        invoice_id TEXT NOT NULL,
        order_id TEXT,
        return_number TEXT NOT NULL,
        return_date TEXT NOT NULL,
        reason_category TEXT NOT NULL CHECK (reason_category IN ('defect', 'wrong_item', 'excess', 'other')),
        reason_notes TEXT,
        inspection_status TEXT NOT NULL DEFAULT 'pending' CHECK (inspection_status IN ('pending', 'inspected', 'resolved')),
        replacement_order_id TEXT,
        status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved', 'cancelled')),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        UNIQUE (business_id, return_number),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE RESTRICT,
        FOREIGN KEY (invoice_id) REFERENCES invoices(id) ON DELETE RESTRICT,
        FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE RESTRICT,
        FOREIGN KEY (replacement_order_id) REFERENCES orders(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_returns_business_status
        ON returns(business_id, inspection_status, return_date DESC);
    ''');

    await db.execute('''
      CREATE TABLE return_items (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        return_id TEXT NOT NULL,
        invoice_item_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        returned_quantity INTEGER NOT NULL DEFAULT 0 CHECK (returned_quantity >= 0),
        returned_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (returned_weight_mg >= 0),
        touch_scaled INTEGER CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
        accepted_quantity INTEGER NOT NULL DEFAULT 0 CHECK (accepted_quantity >= 0),
        accepted_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (accepted_weight_mg >= 0),
        rejected_quantity INTEGER NOT NULL DEFAULT 0 CHECK (rejected_quantity >= 0),
        rejected_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (rejected_weight_mg >= 0),
        outcome TEXT CHECK (outcome IS NULL OR outcome IN ('restock', 'repair', 'rework', 'scrap_reject', 'replace', 'credit_note')),
        inspection_notes TEXT,
        override_reason TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (return_id) REFERENCES returns(id) ON DELETE RESTRICT,
        FOREIGN KEY (invoice_item_id) REFERENCES invoice_items(id) ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE credit_notes (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        invoice_id TEXT,
        return_id TEXT,
        credit_note_number TEXT NOT NULL,
        issue_date TEXT NOT NULL,
        amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
        reason TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'issued' CHECK (status IN ('issued', 'cancelled')),
        idempotency_key TEXT NOT NULL UNIQUE,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        UNIQUE (business_id, credit_note_number),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE RESTRICT,
        FOREIGN KEY (invoice_id) REFERENCES invoices(id) ON DELETE RESTRICT,
        FOREIGN KEY (return_id) REFERENCES returns(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_fine_silver_allocations_payment
        ON fine_silver_allocations(business_id, linked_payment_id);
    ''');

    // Idempotent backfill for existing v5 data (no double-counting).
    final customers = await db.query(
      'customers',
      columns: ['id', 'business_id', 'opening_balance_paise', 'created_at'],
      where: 'opening_balance_paise != 0',
    );
    for (final c in customers) {
      final cid = c['id']! as String;
      final ob = c['opening_balance_paise'] as int;
      final createdAt = c['created_at']! as String;
      await db.execute(
        '''
        INSERT OR IGNORE INTO ledger_entries (
          id, business_id, customer_id, entry_date, entry_type,
          debit_paise, credit_paise, source_type, source_id, description,
          idempotency_key, created_at, sync_status
        ) VALUES (?, ?, ?, ?, 'opening_balance', ?, ?, 'customer_opening', ?, 'Opening balance (backfill)', ?, ?, 'pending')
      ''',
        [
          'ob-$cid',
          c['business_id'],
          cid,
          createdAt.substring(0, 10),
          ob > 0 ? ob : 0,
          ob < 0 ? ob.abs() : 0,
          cid,
          'backfill_ob_$cid',
          createdAt,
        ],
      );
    }

    final invoices = await db.query(
      'invoices',
      columns: [
        'id',
        'business_id',
        'customer_id',
        'invoice_number',
        'invoice_date',
        'total_paise',
        'status',
        'created_at',
        'cancelled_at',
        'cancellation_reason',
      ],
      where: "status IN ('issued', 'cancelled')",
    );
    for (final inv in invoices) {
      final invId = inv['id']! as String;
      final total = inv['total_paise'] as int? ?? 0;
      if (total > 0) {
        await db.execute(
          '''
          INSERT OR IGNORE INTO ledger_entries (
            id, business_id, customer_id, entry_date, entry_type,
            debit_paise, credit_paise, source_type, source_id, description,
            idempotency_key, created_at, sync_status
          ) VALUES (?, ?, ?, ?, 'invoice_debit', ?, 0, 'invoice', ?, ?, ?, ?, 'pending')
        ''',
          [
            'inv-d-$invId',
            inv['business_id'],
            inv['customer_id'],
            inv['invoice_date'],
            total,
            invId,
            'Invoice ${inv['invoice_number']} (backfill)',
            'backfill_inv_$invId',
            inv['created_at'],
          ],
        );

        if (inv['status'] == 'cancelled') {
          final cancelAt =
              (inv['cancelled_at'] as String?) ??
              (inv['created_at']! as String);
          await db.execute(
            '''
            INSERT OR IGNORE INTO ledger_entries (
              id, business_id, customer_id, entry_date, entry_type,
              debit_paise, credit_paise, source_type, source_id, description,
              reversal_of_id, idempotency_key, created_at, sync_status
            ) VALUES (?, ?, ?, ?, 'reversal', 0, ?, 'invoice_cancellation', ?, ?, ?, ?, ?, 'pending')
          ''',
            [
              'inv-c-$invId',
              inv['business_id'],
              inv['customer_id'],
              cancelAt.substring(0, 10),
              total,
              invId,
              'Cancelled ${inv['invoice_number']}: ${inv['cancellation_reason'] ?? 'backfill'}',
              'inv-d-$invId',
              'backfill_inv_cancel_$invId',
              cancelAt,
            ],
          );
        }
      }
    }
  }
}
