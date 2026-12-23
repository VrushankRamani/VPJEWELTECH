import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/precision.dart';

/// Identifies each of the 9 initial Phase 8 reports.
enum ReportType {
  salesByPeriod('Sales by Day / Month'),
  customerWiseSales('Customer-Wise Sales'),
  outstandingAgeing('Outstanding / Ageing'),
  paymentCollections('Payment Collections'),
  productStock('Product Stock'),
  metalBalances('Raw & Fine Silver Balances'),
  manufacturingReconciliation('Manufacturing & Wastage'),
  returnsSummary('Returns Summary'),
  rateLocksAndFineUsage('Rate Locks & Fine-Silver Usage');

  const ReportType(this.label);
  final String label;
}

/// Uniform tabular representation consumed by the UI, PDF, and CSV exporters.
class ReportTableData {
  const ReportTableData({
    required this.type,
    required this.title,
    required this.dateRangeLabel,
    required this.headers,
    required this.rows,
    this.summary = const [],
    this.footnote,
  });

  final ReportType type;
  final String title;
  final String dateRangeLabel;
  final List<String> headers;
  final List<List<String>> rows;
  final List<MapEntry<String, String>> summary;
  final String? footnote;
}

/// Read-only SQLite report builder strictly scoped to `businessId`.
///
/// Always derives balances directly from immutable ledgers and append-only
/// movement tables — never drifting counters.
class SqliteReportsRepository {
  SqliteReportsRepository({required this._database});

  final AppDatabase _database;

  Database get _db => _database.raw;

  static String _rs(int paise) {
    return 'Rs. ${Money.fromPaise(paise).toRupeesDecimal().toStringAsFixed(2)}';
  }

  static String _wt(int mg) {
    return '${Weight.fromMilligrams(mg).toGramsDecimal().toStringAsFixed(3)} g';
  }

  static String _dateLabel(String? fromDate, String? toDate) {
    if (fromDate == null && toDate == null) return 'All dates';
    return '${fromDate ?? 'Start'} to ${toDate ?? 'Today'}';
  }

  Future<ReportTableData> generate({
    required String businessId,
    required ReportType type,
    String? fromDate,
    String? toDate,
    bool groupByMonth = false,
  }) {
    switch (type) {
      case ReportType.salesByPeriod:
        return _salesByPeriod(
          businessId: businessId,
          fromDate: fromDate,
          toDate: toDate,
          groupByMonth: groupByMonth,
        );
      case ReportType.customerWiseSales:
        return _customerWiseSales(
          businessId: businessId,
          fromDate: fromDate,
          toDate: toDate,
        );
      case ReportType.outstandingAgeing:
        return _outstandingAgeing(businessId: businessId, asOfDate: toDate);
      case ReportType.paymentCollections:
        return _paymentCollections(
          businessId: businessId,
          fromDate: fromDate,
          toDate: toDate,
        );
      case ReportType.productStock:
        return _productStock(businessId: businessId);
      case ReportType.metalBalances:
        return _metalBalances(businessId: businessId);
      case ReportType.manufacturingReconciliation:
        return _manufacturingReconciliation(
          businessId: businessId,
          fromDate: fromDate,
          toDate: toDate,
        );
      case ReportType.returnsSummary:
        return _returnsSummary(
          businessId: businessId,
          fromDate: fromDate,
          toDate: toDate,
        );
      case ReportType.rateLocksAndFineUsage:
        return _rateLocksAndFineUsage(businessId: businessId);
    }
  }

  // 1. Sales by day / month / date range
  Future<ReportTableData> _salesByPeriod({
    required String businessId,
    String? fromDate,
    String? toDate,
    bool groupByMonth = false,
  }) async {
    final conditions = <String>["business_id = ?", "status = 'issued'"];
    final args = <Object?>[businessId];
    if (fromDate != null) {
      conditions.add('invoice_date >= ?');
      args.add(fromDate);
    }
    if (toDate != null) {
      conditions.add('invoice_date <= ?');
      args.add(toDate);
    }

    final bucketExpr = groupByMonth
        ? 'substr(invoice_date, 1, 7)'
        : 'invoice_date';
    final rawRows = await _db.rawQuery('''
      SELECT
        $bucketExpr AS period_key,
        COUNT(*) AS inv_count,
        COALESCE(SUM(taxable_value_paise), 0) AS taxable_paise,
        COALESCE(SUM(cgst_paise + sgst_paise + igst_paise), 0) AS gst_paise,
        COALESCE(SUM(total_paise), 0) AS total_paise
      FROM invoices
      WHERE ${conditions.join(' AND ')}
      GROUP BY period_key
      ORDER BY period_key ASC
    ''', args);

    var grandInv = 0;
    var grandTaxable = 0;
    var grandGst = 0;
    var grandTotal = 0;
    final rows = <List<String>>[];
    for (final r in rawRows) {
      final cnt = (r['inv_count'] as int?) ?? 0;
      final taxable = (r['taxable_paise'] as int?) ?? 0;
      final gst = (r['gst_paise'] as int?) ?? 0;
      final total = (r['total_paise'] as int?) ?? 0;
      grandInv += cnt;
      grandTaxable += taxable;
      grandGst += gst;
      grandTotal += total;
      rows.add([
        r['period_key']?.toString() ?? '',
        '$cnt',
        _rs(taxable),
        _rs(gst),
        _rs(total),
      ]);
    }

    return ReportTableData(
      type: ReportType.salesByPeriod,
      title: groupByMonth ? 'Sales by Month' : 'Sales by Day',
      dateRangeLabel: _dateLabel(fromDate, toDate),
      headers: const ['Period', 'Invoices', 'Taxable Value', 'GST', 'Total'],
      rows: rows,
      summary: [
        MapEntry('Invoices', '$grandInv'),
        MapEntry('Taxable', _rs(grandTaxable)),
        MapEntry('GST', _rs(grandGst)),
        MapEntry('Total Sales', _rs(grandTotal)),
      ],
      footnote:
          'Only issued non-cancelled invoices are included. Confirm GST format and tax filing treatment with your accountant before production use.',
    );
  }

  // 2. Customer-wise sales
  Future<ReportTableData> _customerWiseSales({
    required String businessId,
    String? fromDate,
    String? toDate,
  }) async {
    final conditions = <String>["business_id = ?", "status = 'issued'"];
    final args = <Object?>[businessId];
    if (fromDate != null) {
      conditions.add('invoice_date >= ?');
      args.add(fromDate);
    }
    if (toDate != null) {
      conditions.add('invoice_date <= ?');
      args.add(toDate);
    }

    final rawRows = await _db.rawQuery('''
      SELECT
        customer_id,
        customer_snapshot_json,
        COUNT(*) AS inv_count,
        COALESCE(SUM(taxable_value_paise), 0) AS taxable_paise,
        COALESCE(SUM(cgst_paise + sgst_paise + igst_paise), 0) AS gst_paise,
        COALESCE(SUM(total_paise), 0) AS total_paise
      FROM invoices
      WHERE ${conditions.join(' AND ')}
      GROUP BY customer_id
      ORDER BY total_paise DESC
    ''', args);

    var grandTotal = 0;
    final rows = <List<String>>[];
    for (final r in rawRows) {
      String name = r['customer_id']?.toString() ?? 'Customer';
      try {
        final snap = jsonDecode(
          (r['customer_snapshot_json'] as String?) ?? '{}',
        );
        if (snap is Map && snap['business_name'] != null) {
          name = snap['business_name'].toString();
        }
      } catch (_) {}
      final total = (r['total_paise'] as int?) ?? 0;
      grandTotal += total;
      rows.add([
        name,
        '${r['inv_count'] ?? 0}',
        _rs((r['taxable_paise'] as int?) ?? 0),
        _rs((r['gst_paise'] as int?) ?? 0),
        _rs(total),
      ]);
    }

    return ReportTableData(
      type: ReportType.customerWiseSales,
      title: 'Customer-Wise Sales',
      dateRangeLabel: _dateLabel(fromDate, toDate),
      headers: const ['Customer', 'Invoices', 'Taxable Value', 'GST', 'Total'],
      rows: rows,
      summary: [
        MapEntry('Customers', '${rows.length}'),
        MapEntry('Total Sales', _rs(grandTotal)),
      ],
      footnote:
          'Customer names are read from saved invoice snapshots. Confirm GST totals with your accountant.',
    );
  }

  // 3. Outstanding / ageing report (reconciles directly with ledger_entries)
  Future<ReportTableData> _outstandingAgeing({
    required String businessId,
    String? asOfDate,
  }) async {
    final customers = await _db.query(
      'customers',
      where: 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'business_name ASC',
    );
    final nowDate = asOfDate != null
        ? (DateTime.tryParse(asOfDate) ?? DateTime.now().toUtc())
        : DateTime.now().toUtc();

    var grandOutstanding = 0;
    var overdueCustomers = 0;
    final rows = <List<String>>[];

    for (final c in customers) {
      final cid = c['id']! as String;
      final ledgerRes = await _db.rawQuery(
        '''
        SELECT
          COALESCE(SUM(debit_paise), 0) AS total_debit,
          COALESCE(SUM(credit_paise), 0) AS total_credit,
          COALESCE(SUM(CASE WHEN entry_type = 'invoice_debit' THEN debit_paise ELSE 0 END), 0) AS billed,
          COALESCE(SUM(CASE WHEN entry_type = 'payment_credit' THEN credit_paise ELSE 0 END), 0) AS paid
        FROM ledger_entries
        WHERE business_id = ? AND customer_id = ?
        ''',
        [businessId, cid],
      );
      final totalDebit = (ledgerRes.first['total_debit'] as int?) ?? 0;
      final totalCredit = (ledgerRes.first['total_credit'] as int?) ?? 0;
      final billed = (ledgerRes.first['billed'] as int?) ?? 0;
      final paid = (ledgerRes.first['paid'] as int?) ?? 0;
      final outstanding = totalDebit - totalCredit;
      grandOutstanding += outstanding;

      // Oldest unpaid due date for ageing calculation.
      final invRows = await _db.query(
        'invoices',
        columns: ['due_date', 'invoice_date'],
        where: "business_id = ? AND customer_id = ? AND status = 'issued'",
        whereArgs: [businessId, cid],
        orderBy: 'invoice_date ASC',
        limit: 1,
      );
      var daysOverdue = 0;
      String status;
      if (outstanding < 0) {
        status = 'Advance';
      } else if (outstanding == 0) {
        status = 'Clear';
      } else if (invRows.isNotEmpty) {
        final dueStr =
            (invRows.first['due_date'] as String?) ??
            (invRows.first['invoice_date'] as String?);
        final due = dueStr == null ? null : DateTime.tryParse(dueStr);
        if (due != null && nowDate.isAfter(due)) {
          daysOverdue = nowDate.difference(due).inDays;
          status = daysOverdue > 0 ? 'Overdue' : 'Due';
        } else {
          status = 'Due';
        }
      } else {
        status = 'Due';
      }
      if (status == 'Overdue') overdueCustomers++;

      rows.add([
        c['business_name']! as String,
        (c['phone'] as String?) ?? '-',
        _rs(billed),
        _rs(paid),
        _rs(outstanding),
        daysOverdue > 0 ? '$daysOverdue d' : '0 d',
        status,
      ]);
    }

    return ReportTableData(
      type: ReportType.outstandingAgeing,
      title: 'Customer Outstanding / Ageing Report',
      dateRangeLabel: 'As of ${asOfDate ?? 'Today'}',
      headers: const [
        'Customer',
        'Phone',
        'Billed',
        'Paid',
        'Outstanding',
        'Ageing',
        'Status',
      ],
      rows: rows,
      summary: [
        MapEntry('Total Outstanding', _rs(grandOutstanding)),
        MapEntry('Overdue Customers', '$overdueCustomers'),
      ],
      footnote:
          'Derived strictly from append-only ledger_entries (SUM debit - SUM credit). Reconciles exactly with Customer Dues.',
    );
  }

  // 4. Payment collection report (split by method, noting metal_settlement)
  Future<ReportTableData> _paymentCollections({
    required String businessId,
    String? fromDate,
    String? toDate,
  }) async {
    final conditions = <String>["business_id = ?", "status = 'posted'"];
    final args = <Object?>[businessId];
    if (fromDate != null) {
      conditions.add('payment_date >= ?');
      args.add(fromDate);
    }
    if (toDate != null) {
      conditions.add('payment_date <= ?');
      args.add(toDate);
    }

    final rawRows = await _db.rawQuery('''
      SELECT
        method,
        COUNT(*) AS pay_count,
        COALESCE(SUM(amount_paise), 0) AS total_paise
      FROM payments
      WHERE ${conditions.join(' AND ')}
      GROUP BY method
      ORDER BY total_paise DESC
    ''', args);

    var grandCashLike = 0;
    var metalSettlementTotal = 0;
    final rows = <List<String>>[];
    for (final r in rawRows) {
      final method = r['method']?.toString() ?? 'other';
      final total = (r['total_paise'] as int?) ?? 0;
      if (method == 'metal_settlement') {
        metalSettlementTotal += total;
      } else {
        grandCashLike += total;
      }
      final label = method == 'metal_settlement'
          ? 'metal_settlement (explicit fine-silver cash settlement)'
          : method;
      rows.add([label, '${r['pay_count'] ?? 0}', _rs(total)]);
    }

    return ReportTableData(
      type: ReportType.paymentCollections,
      title: 'Payment Collection Report',
      dateRangeLabel: _dateLabel(fromDate, toDate),
      headers: const ['Method', 'Payments', 'Amount'],
      rows: rows,
      summary: [
        MapEntry('Cash/Bank/UPI/Cheque', _rs(grandCashLike)),
        MapEntry('Metal Settlement', _rs(metalSettlementTotal)),
        MapEntry('Total Posted', _rs(grandCashLike + metalSettlementTotal)),
      ],
      footnote:
          'Excludes reversed payments. metal_settlement rows come strictly from explicit fine-silver cash settlements.',
    );
  }

  // 5. Product stock report (derived from stock_movements)
  Future<ReportTableData> _productStock({required String businessId}) async {
    final rawRows = await _db.rawQuery(
      '''
      SELECT
        p.id,
        p.name,
        p.sku,
        COALESCE(SUM(sm.quantity_delta), 0) AS qty_bal,
        COALESCE(SUM(sm.weight_delta_mg), 0) AS wt_bal,
        COALESCE(SUM(sm.fine_weight_delta_mg), 0) AS fine_bal
      FROM products p
      LEFT JOIN stock_movements sm
        ON sm.business_id = p.business_id
        AND sm.product_id = p.id
        AND sm.stock_bucket = 'finished_goods'
      WHERE p.business_id = ?
      GROUP BY p.id
      ORDER BY p.name ASC
      ''',
      [businessId],
    );

    var totalQty = 0;
    var totalWt = 0;
    final rows = <List<String>>[];
    for (final r in rawRows) {
      final qty = (r['qty_bal'] as int?) ?? 0;
      final wt = (r['wt_bal'] as int?) ?? 0;
      final fine = (r['fine_bal'] as int?) ?? 0;
      totalQty += qty;
      totalWt += wt;
      rows.add([
        r['name']! as String,
        (r['sku'] as String?) ?? '-',
        '$qty',
        _wt(wt),
        _wt(fine),
      ]);
    }

    return ReportTableData(
      type: ReportType.productStock,
      title: 'Finished Product Stock Report',
      dateRangeLabel: 'Current derived balance',
      headers: const ['Product', 'SKU', 'Qty', 'Gross Wt', 'Fine Wt'],
      rows: rows,
      summary: [
        MapEntry('Total Qty', '$totalQty'),
        MapEntry('Total Gross Wt', _wt(totalWt)),
      ],
      footnote:
          'Derived purely by summing append-only stock_movements (finished_goods bucket).',
    );
  }

  // 6. Raw silver & fine silver balance reports (strictly separated)
  Future<ReportTableData> _metalBalances({required String businessId}) async {
    final bucketRes = await _db.rawQuery(
      '''
      SELECT
        stock_bucket,
        COALESCE(SUM(weight_delta_mg), 0) AS gross_mg,
        COALESCE(SUM(fine_weight_delta_mg), 0) AS fine_mg
      FROM stock_movements
      WHERE business_id = ?
        AND stock_bucket IN ('raw_silver', 'wip', 'recoverable_scrap', 'finished_goods')
      GROUP BY stock_bucket
      ''',
      [businessId],
    );
    final byBucket = {
      for (final r in bucketRes) r['stock_bucket']! as String: r,
    };

    final custFineRes = await _db.rawQuery(
      '''
      SELECT
        COALESCE(SUM(fine_weight_delta_mg), 0) AS fine_mg,
        COALESCE(SUM(value_delta_paise), 0) AS val_paise
      FROM fine_silver_movements
      WHERE business_id = ?
      ''',
      [businessId],
    );
    final custFineMg = (custFineRes.first['fine_mg'] as int?) ?? 0;
    final custFineVal = (custFineRes.first['val_paise'] as int?) ?? 0;

    final rows = <List<String>>[
      for (final bucket in const [
        'raw_silver',
        'wip',
        'recoverable_scrap',
        'finished_goods',
      ])
        [
          'Shop-owned',
          bucket,
          _wt((byBucket[bucket]?['gross_mg'] as int?) ?? 0),
          _wt((byBucket[bucket]?['fine_mg'] as int?) ?? 0),
          '-',
        ],
      [
        'Customer Liability (SEPARATE)',
        'customer_fine_silver',
        '-',
        _wt(custFineMg),
        _rs(custFineVal),
      ],
    ];

    return ReportTableData(
      type: ReportType.metalBalances,
      title: 'Raw Silver & Customer Fine-Silver Balances',
      dateRangeLabel: 'Current derived balance',
      headers: const [
        'Ownership',
        'Bucket',
        'Gross Weight',
        'Fine Weight',
        'Agreed Value',
      ],
      rows: rows,
      summary: [
        MapEntry(
          'Shop Raw Silver',
          _wt((byBucket['raw_silver']?['gross_mg'] as int?) ?? 0),
        ),
        MapEntry('Customer Fine Silver', _wt(custFineMg)),
      ],
      footnote:
          'Customer fine-silver deposits are strictly separated from shop-owned raw silver and cash balances.',
    );
  }

  // 7. Manufacturing input / output / wastage / unexplained-diff report
  Future<ReportTableData> _manufacturingReconciliation({
    required String businessId,
    String? fromDate,
    String? toDate,
  }) async {
    final conditions = <String>['business_id = ?'];
    final args = <Object?>[businessId];
    if (fromDate != null) {
      conditions.add('production_date >= ?');
      args.add(fromDate);
    }
    if (toDate != null) {
      conditions.add('production_date <= ?');
      args.add(toDate);
    }

    final rawRows = await _db.query(
      'production_batches',
      where: conditions.join(' AND '),
      whereArgs: args,
      orderBy: 'production_date DESC',
    );

    var totIn = 0;
    var totOut = 0;
    var totScrap = 0;
    var totLoss = 0;
    var totUnexplained = 0;
    final rows = <List<String>>[];
    for (final b in rawRows) {
      final inp = (b['total_input_mg'] as int?) ?? 0;
      final out = (b['total_output_mg'] as int?) ?? 0;
      final scrap = (b['recoverable_scrap_mg'] as int?) ?? 0;
      final loss = (b['process_loss_mg'] as int?) ?? 0;
      final unexp = (b['unexplained_diff_mg'] as int?) ?? 0;
      totIn += inp;
      totOut += out;
      totScrap += scrap;
      totLoss += loss;
      totUnexplained += unexp;
      rows.add([
        b['batch_number']! as String,
        b['production_date']! as String,
        b['status']! as String,
        _wt(inp),
        _wt(out),
        _wt(scrap),
        _wt(loss),
        _wt(unexp),
      ]);
    }

    return ReportTableData(
      type: ReportType.manufacturingReconciliation,
      title: 'Manufacturing Input / Output / Wastage Report',
      dateRangeLabel: _dateLabel(fromDate, toDate),
      headers: const [
        'Batch',
        'Date',
        'Status',
        'Input',
        'Output',
        'Scrap',
        'Loss',
        'Unexplained',
      ],
      rows: rows,
      summary: [
        MapEntry('Input', _wt(totIn)),
        MapEntry('Output', _wt(totOut)),
        MapEntry('Scrap', _wt(totScrap)),
        MapEntry('Loss', _wt(totLoss)),
        MapEntry('Unexplained', _wt(totUnexplained)),
      ],
      footnote:
          'Unexplained differences are never auto-posted to stock or loss.',
    );
  }

  // 8. Returns report (with inspection status & outcomes)
  Future<ReportTableData> _returnsSummary({
    required String businessId,
    String? fromDate,
    String? toDate,
  }) async {
    final conditions = <String>['r.business_id = ?'];
    final args = <Object?>[businessId];
    if (fromDate != null) {
      conditions.add('r.return_date >= ?');
      args.add(fromDate);
    }
    if (toDate != null) {
      conditions.add('r.return_date <= ?');
      args.add(toDate);
    }

    final rawRows = await _db.rawQuery('''
      SELECT
        r.return_number,
        r.return_date,
        r.reason_category,
        r.inspection_status,
        ri.returned_quantity,
        ri.accepted_quantity,
        ri.rejected_quantity,
        ri.outcome
      FROM returns r
      LEFT JOIN return_items ri ON ri.return_id = r.id
      WHERE ${conditions.join(' AND ')}
      ORDER BY r.return_date DESC
    ''', args);

    final rows = <List<String>>[];
    for (final r in rawRows) {
      rows.add([
        r['return_number']! as String,
        r['return_date']! as String,
        r['reason_category']! as String,
        r['inspection_status']! as String,
        '${r['returned_quantity'] ?? 0}',
        '${r['accepted_quantity'] ?? 0}',
        '${r['rejected_quantity'] ?? 0}',
        (r['outcome'] as String?) ?? 'pending',
      ]);
    }

    return ReportTableData(
      type: ReportType.returnsSummary,
      title: 'Returns & Inspection Report',
      dateRangeLabel: _dateLabel(fromDate, toDate),
      headers: const [
        'Return #',
        'Date',
        'Reason',
        'Inspection',
        'Returned',
        'Accepted',
        'Rejected',
        'Outcome',
      ],
      rows: rows,
      summary: [MapEntry('Line Items', '${rows.length}')],
    );
  }

  // 9. Rate-lock & fine-silver usage report (lot-level & total remaining)
  Future<ReportTableData> _rateLocksAndFineUsage({
    required String businessId,
  }) async {
    final deposits = await _db.rawQuery(
      '''
      SELECT
        d.id,
        d.receipt_number,
        d.holding_type,
        d.touch_scaled,
        d.fine_weight_mg,
        d.accepted_value_paise,
        d.status,
        COALESCE(SUM(a.consumed_fine_weight_mg), 0) AS used_fine_mg,
        COALESCE(SUM(a.consumed_value_paise), 0) AS used_val_paise
      FROM fine_silver_deposits d
      LEFT JOIN fine_silver_allocations a
        ON a.business_id = d.business_id AND a.deposit_id = d.id
      WHERE d.business_id = ?
      GROUP BY d.id
      ORDER BY d.received_at DESC
      ''',
      [businessId],
    );

    final locks = await _db.query(
      'rate_locks',
      where: 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'locked_at DESC',
    );

    var totFineRemaining = 0;
    var totValRemaining = 0;
    final rows = <List<String>>[];

    for (final d in deposits) {
      final origFine = (d['fine_weight_mg'] as int?) ?? 0;
      final usedFine = (d['used_fine_mg'] as int?) ?? 0;
      final remFine = origFine - usedFine;
      final origVal = (d['accepted_value_paise'] as int?) ?? 0;
      final usedVal = (d['used_val_paise'] as int?) ?? 0;
      final remVal = origVal - usedVal;
      totFineRemaining += remFine;
      totValRemaining += remVal;
      final touch = Touch.fromScaled((d['touch_scaled'] as int?) ?? 99900);
      rows.add([
        'Deposit Lot',
        d['receipt_number']! as String,
        '${touch.toPerThousandDecimal()} (${d['holding_type']})',
        _wt(origFine),
        _wt(usedFine),
        _wt(remFine),
        _rs(remVal),
        d['status']! as String,
      ]);
    }

    for (final l in locks) {
      final rateStr =
          'Rs. ${RatePerGram.fromE4((l['locked_rate_e4_per_g'] as int?) ?? 0).toRupeesPerGramDecimal()}/g';
      final wt = l['total_weight_mg'] as int?;
      final val = l['total_value_paise'] as int?;
      rows.add([
        'Rate Lock',
        l['lock_number']! as String,
        'Purity ${l['purity_basis']} @ $rateStr',
        wt == null ? '-' : _wt(wt),
        '-',
        wt == null ? '-' : _wt(wt),
        val == null ? '-' : _rs(val),
        l['status']! as String,
      ]);
    }

    return ReportTableData(
      type: ReportType.rateLocksAndFineUsage,
      title: 'Rate-Lock & Fine-Silver Lot Usage Report',
      dateRangeLabel: 'Current lot-level status',
      headers: const [
        'Kind',
        'Ref #',
        'Details',
        'Original',
        'Used',
        'Remaining',
        'Value / Rem',
        'Status',
      ],
      rows: rows,
      summary: [
        MapEntry('Fine-Silver Lots', '${deposits.length}'),
        MapEntry('Remaining Fine Wt', _wt(totFineRemaining)),
        MapEntry('Remaining Value', _rs(totValRemaining)),
        MapEntry('Rate Locks', '${locks.length}'),
      ],
    );
  }
}
