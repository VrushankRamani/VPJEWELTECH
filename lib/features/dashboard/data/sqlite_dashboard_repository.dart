import 'package:sqflite_common/sqlite_api.dart';

import '../../../shared/models/precision_values.dart';
import '../domain/dashboard_models.dart';

abstract interface class DashboardRepository {
  Future<DashboardSummary> loadSummary({
    required String businessId,
    required DateTime fromDate,
    required DateTime toDate,
    DateTime? now,
  });
}

/// Computes live dashboard KPIs directly from SQLite records.
///
/// Accounting safety rules:
/// - Customer outstanding comes from append-only `ledger_entries` (never
///   double-subtracting `payment_allocations`).
/// - Business inventory (`raw_silver`, `finished_goods`) comes from append-only
///   `stock_movements` (`SUM`), strictly excluding customer-owned fine silver.
/// - Every query filters strictly by `business_id`.
final class SqliteDashboardRepository implements DashboardRepository {
  const SqliteDashboardRepository(this._db);

  final Database _db;

  @override
  Future<DashboardSummary> loadSummary({
    required String businessId,
    required DateTime fromDate,
    required DateTime toDate,
    DateTime? now,
  }) async {
    final current = (now ?? DateTime.now()).toUtc();
    final todayPrefix =
        '${current.year.toString().padLeft(4, '0')}-'
        '${current.month.toString().padLeft(2, '0')}-'
        '${current.day.toString().padLeft(2, '0')}';
    final fromIso = fromDate.toUtc().toIso8601String();
    final toIso = toDate.toUtc().toIso8601String();

    // 1. Sales (issued/finalized invoices only; exclude draft & cancelled).
    final todaySalesRows = await _db.rawQuery(
      '''
      SELECT COALESCE(SUM(grand_total_paise), 0) AS total
      FROM invoices
      WHERE business_id = ?
        AND status NOT IN ('draft', 'cancelled')
        AND substr(invoice_date, 1, 10) = ?
      ''',
      [businessId, todayPrefix],
    );
    final periodSalesRows = await _db.rawQuery(
      '''
      SELECT COALESCE(SUM(grand_total_paise), 0) AS total,
             COUNT(*) AS cnt
      FROM invoices
      WHERE business_id = ?
        AND status NOT IN ('draft', 'cancelled')
        AND invoice_date >= ? AND invoice_date <= ?
      ''',
      [businessId, fromIso, toIso],
    );

    // 2. Payments received in selected period (posted only).
    final paymentsRows = await _db.rawQuery(
      '''
      SELECT COALESCE(SUM(amount_paise), 0) AS total
      FROM payments
      WHERE business_id = ?
        AND status = 'posted'
        AND payment_date >= ? AND payment_date <= ?
      ''',
      [businessId, fromIso, toIso],
    );

    // 3. Orders overview & manufacturing/packing queue counts.
    final totalOrdersRows = await _db.rawQuery(
      '''
      SELECT COUNT(*) AS cnt
      FROM orders
      WHERE business_id = ? AND status != 'cancelled'
      ''',
      [businessId],
    );
    final awaitingMfgRows = await _db.rawQuery(
      '''
      SELECT COUNT(*) AS cnt
      FROM orders o
      WHERE o.business_id = ?
        AND o.status = 'confirmed'
        AND NOT EXISTS (
          SELECT 1 FROM production_batches pb
          WHERE pb.business_id = o.business_id
            AND pb.order_id = o.id
            AND pb.status = 'completed'
        )
      ''',
      [businessId],
    );
    final awaitingPackingRows = await _db.rawQuery(
      '''
      SELECT COUNT(*) AS cnt
      FROM (
        SELECT po.id,
               po.quantity AS manufactured_qty,
               po.gross_weight_mg AS manufactured_weight_mg,
               COALESCE(SUM(pr.packed_qty), 0) AS packed_qty,
               COALESCE(SUM(pr.packed_gross_weight_mg), 0) AS packed_weight_mg
        FROM production_outputs po
        INNER JOIN production_batches pb
          ON pb.business_id = po.business_id AND pb.id = po.batch_id
        LEFT JOIN packing_records pr
          ON pr.business_id = po.business_id AND pr.production_output_id = po.id
        WHERE po.business_id = ?
          AND po.output_type = 'finished_goods'
          AND pb.status = 'completed'
        GROUP BY po.id
        HAVING packed_qty < manufactured_qty
            OR packed_weight_mg < manufactured_weight_mg
      )
      ''',
      [businessId],
    );

    // 4. Business-owned inventory balances from append-only `stock_movements`.
    final stockRows = await _db.rawQuery(
      '''
      SELECT stock_bucket,
             COALESCE(SUM(gross_weight_delta_mg), 0) AS gross_mg,
             COALESCE(SUM(quantity_delta), 0) AS qty
      FROM stock_movements
      WHERE business_id = ?
        AND stock_bucket IN ('finished_goods', 'raw_silver')
      GROUP BY stock_bucket
      ''',
      [businessId],
    );
    var finishedGrossMg = 0;
    var finishedQty = 0;
    var rawSilverGrossMg = 0;
    for (final row in stockRows) {
      final bucket = row['stock_bucket'] as String?;
      if (bucket == 'finished_goods') {
        finishedGrossMg = (row['gross_mg'] as int?) ?? 0;
        finishedQty = (row['qty'] as int?) ?? 0;
      } else if (bucket == 'raw_silver') {
        rawSilverGrossMg = (row['gross_mg'] as int?) ?? 0;
      }
    }

    // 5. Customer-owned fine silver balance (STRICTLY separate from business stock).
    final fineRows = await _db.rawQuery(
      '''
      SELECT COALESCE(SUM(m.fine_weight_delta_mg), 0) AS fine_mg
      FROM fine_silver_movements m
      INNER JOIN fine_silver_deposits d
        ON d.business_id = m.business_id AND d.id = m.deposit_id
      WHERE m.business_id = ?
        AND d.ownership_mode = 'customer_owned'
      ''',
      [businessId],
    );

    // 6. Customer outstanding strictly from append-only `ledger_entries`.
    // Never subtract `payment_allocations` a second time!
    final outstandingRows = await _db.rawQuery(
      '''
      SELECT COALESCE(SUM(debit_paise - credit_paise), 0) AS total_due
      FROM (
        SELECT customer_id,
               COALESCE(SUM(debit_paise), 0) AS debit_paise,
               COALESCE(SUM(credit_paise), 0) AS credit_paise
        FROM ledger_entries
        WHERE business_id = ?
        GROUP BY customer_id
        HAVING COALESCE(SUM(debit_paise), 0) > COALESCE(SUM(credit_paise), 0)
      )
      ''',
      [businessId],
    );

    // 7. Distinct customers with at least one overdue unpaid invoice.
    final overdueRows = await _db.rawQuery(
      '''
      SELECT COUNT(DISTINCT i.customer_id) AS cnt
      FROM invoices i
      WHERE i.business_id = ?
        AND i.status NOT IN ('draft', 'cancelled', 'paid')
        AND substr(i.due_date, 1, 10) < ?
        AND i.grand_total_paise
          - COALESCE((
              SELECT SUM(CASE WHEN pa.is_reversal = 0 THEN pa.amount_paise ELSE -pa.amount_paise END)
              FROM payment_allocations pa
              WHERE pa.business_id = i.business_id
                AND pa.invoice_id = i.id
            ), 0)
          - COALESCE((
              SELECT SUM(cn.total_amount_paise)
              FROM credit_notes cn
              WHERE cn.business_id = i.business_id
                AND cn.invoice_id = i.id
                AND cn.status = 'issued'
            ), 0) > 0
      ''',
      [businessId, todayPrefix],
    );

    // 8. Returns awaiting inspection & batches with unexplained reconciliation gaps.
    final returnsRows = await _db.rawQuery(
      '''
      SELECT COUNT(*) AS cnt
      FROM sales_returns
      WHERE business_id = ?
        AND status IN ('requested', 'received', 'under_inspection')
      ''',
      [businessId],
    );
    final unexplainedMfgRows = await _db.rawQuery(
      '''
      SELECT COUNT(*) AS cnt
      FROM production_batches
      WHERE business_id = ?
        AND status IN ('planned', 'in_progress')
        AND (ABS(unexplained_fine_diff_mg) > 0 OR ABS(unexplained_gross_diff_mg) > 0)
      ''',
      [businessId],
    );

    // 9. Recent activity (top 5 each).
    final recentInvRows = await _db.rawQuery(
      '''
      SELECT id, invoice_number, customer_name_snapshot, invoice_date,
             grand_total_paise, status
      FROM invoices
      WHERE business_id = ?
      ORDER BY invoice_date DESC, created_at DESC
      LIMIT 5
      ''',
      [businessId],
    );
    final recentOrdRows = await _db.rawQuery(
      '''
      SELECT o.id, o.order_number, c.name AS customer_name,
             o.order_date, o.order_total_paise, o.status
      FROM orders o
      INNER JOIN customers c
        ON c.business_id = o.business_id AND c.id = o.customer_id
      WHERE o.business_id = ?
      ORDER BY o.order_date DESC, o.created_at DESC
      LIMIT 5
      ''',
      [businessId],
    );
    final recentPayRows = await _db.rawQuery(
      '''
      SELECT p.id, p.payment_number, c.name AS customer_name,
             p.payment_date, p.amount_paise, p.payment_method, p.status
      FROM payments p
      INNER JOIN customers c
        ON c.business_id = p.business_id AND c.id = p.customer_id
      WHERE p.business_id = ?
      ORDER BY p.payment_date DESC, p.created_at DESC
      LIMIT 5
      ''',
      [businessId],
    );

    // 10. Sync summary.
    final outboxRows = await _db.rawQuery(
      '''
      SELECT COUNT(*) AS cnt
      FROM sync_outbox
      WHERE business_id = ? AND status IN ('pending', 'failed', 'conflict')
      ''',
      [businessId],
    );
    final conflictRows = await _db.rawQuery(
      '''
      SELECT COUNT(*) AS cnt
      FROM sync_conflicts
      WHERE business_id = ? AND status = 'open'
      ''',
      [businessId],
    );
    final lastSyncRows = await _db.rawQuery(
      "SELECT value FROM app_settings WHERE key = 'last_successful_sync_at' LIMIT 1",
    );

    return DashboardSummary(
      todaySalesPaise: (todaySalesRows.first['total'] as int?) ?? 0,
      periodSalesPaise: (periodSalesRows.first['total'] as int?) ?? 0,
      periodInvoiceCount: (periodSalesRows.first['cnt'] as int?) ?? 0,
      paymentsReceivedPaise: (paymentsRows.first['total'] as int?) ?? 0,
      totalOrdersCount: (totalOrdersRows.first['cnt'] as int?) ?? 0,
      ordersAwaitingManufacturing: (awaitingMfgRows.first['cnt'] as int?) ?? 0,
      ordersAwaitingPacking: (awaitingPackingRows.first['cnt'] as int?) ?? 0,
      finishedStockGrossMg: finishedGrossMg,
      finishedStockQty: finishedQty,
      rawSilverGrossMg: rawSilverGrossMg,
      customerOwnedFineMg: (fineRows.first['fine_mg'] as int?) ?? 0,
      totalOutstandingPaise: (outstandingRows.first['total_due'] as int?) ?? 0,
      overdueCustomersCount: (overdueRows.first['cnt'] as int?) ?? 0,
      returnsAwaitingInspection: (returnsRows.first['cnt'] as int?) ?? 0,
      unexplainedMfgBatchCount: (unexplainedMfgRows.first['cnt'] as int?) ?? 0,
      recentInvoices: [
        for (final r in recentInvRows)
          DashboardRecentItem(
            id: r['id'] as String,
            title: r['invoice_number'] as String,
            subtitle:
                '${r['customer_name_snapshot']} • ${(r['invoice_date'] as String).split('T').first}',
            amountText: MoneyPaise(
              (r['grand_total_paise'] as int?) ?? 0,
            ).formatInr(),
            route: '/billing/${r['id']}',
            statusLabel: (r['status'] as String).toUpperCase(),
          ),
      ],
      recentOrders: [
        for (final r in recentOrdRows)
          DashboardRecentItem(
            id: r['id'] as String,
            title: r['order_number'] as String,
            subtitle:
                '${r['customer_name']} • ${(r['order_date'] as String).split('T').first}',
            amountText: MoneyPaise(
              (r['order_total_paise'] as int?) ?? 0,
            ).formatInr(),
            route: '/orders/${r['id']}',
            statusLabel: (r['status'] as String).toUpperCase(),
          ),
      ],
      recentPayments: [
        for (final r in recentPayRows)
          DashboardRecentItem(
            id: r['id'] as String,
            title: r['payment_number'] as String,
            subtitle:
                '${r['customer_name']} • ${(r['payment_date'] as String).split('T').first}',
            amountText: MoneyPaise(
              (r['amount_paise'] as int?) ?? 0,
            ).formatInr(),
            route: '/payments',
            statusLabel: (r['payment_method'] as String).toUpperCase(),
          ),
      ],
      pendingOutboxCount: (outboxRows.first['cnt'] as int?) ?? 0,
      openConflictCount: (conflictRows.first['cnt'] as int?) ?? 0,
      lastSuccessfulSyncAt: lastSyncRows.isEmpty
          ? null
          : lastSyncRows.first['value'] as String?,
    );
  }
}
