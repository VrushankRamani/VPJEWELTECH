import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../../../shared/models/precision_values.dart';

enum ReportType {
  sales('Sales Report'),
  customerSales('Customer-Wise Sales'),
  customerDues('Customer Outstanding / Dues'),
  overdueAgeing('Overdue Ageing'),
  paymentCollection('Payment Collection'),
  inventory('Inventory / Stock'),
  fineSilver('Fine Silver Deposits & Balances'),
  manufacturing('Manufacturing Summary'),
  salesReturns('Sales Returns'),
  rateHistory('Rate-Lock & History');

  const ReportType(this.label);
  final String label;
}

final class ReportTableData {
  const ReportTableData({
    required this.title,
    required this.columns,
    required this.rows,
    required this.summaryNote,
  });

  final String title;
  final List<String> columns;
  final List<List<String>> rows;
  final String summaryNote;

  String toCsv() {
    String esc(String v) {
      if (v.contains(',') || v.contains('"') || v.contains('\n')) {
        return '"${v.replaceAll('"', '""')}"';
      }
      return v;
    }

    final lines = <String>[
      columns.map(esc).join(','),
      for (final r in rows) r.map(esc).join(','),
    ];
    return lines.join('\n');
  }

  Future<Uint8List> toPdf({required String businessName}) async {
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => [
          pw.Text(
            '$businessName - $title',
            style: pw.TextStyle(
              fontSize: 16,
              fontWeight: pw.FontWeight.bold,
              color: const PdfColor.fromInt(0xFF162332),
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            summaryNote.replaceAll('₹', 'Rs. '),
            style: const pw.TextStyle(
              fontSize: 9,
              color: PdfColor.fromInt(0xFF5A6572),
            ),
          ),
          pw.SizedBox(height: 12),
          if (rows.isEmpty)
            pw.Text('No records for the selected filters.')
          else
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(
                color: PdfColors.white,
                fontSize: 8,
                fontWeight: pw.FontWeight.bold,
              ),
              headerDecoration: const pw.BoxDecoration(
                color: PdfColor.fromInt(0xFF162332),
              ),
              cellStyle: const pw.TextStyle(fontSize: 8),
              border: pw.TableBorder.all(
                color: const PdfColor.fromInt(0xFFE0D9CC),
                width: 0.5,
              ),
              headers: columns,
              data: [
                for (final r in rows)
                  r.map((c) => c.replaceAll('₹', 'Rs. ')).toList(),
              ],
            ),
        ],
      ),
    );
    return doc.save();
  }

  Future<void> printPdf({required String businessName}) async {
    await Printing.layoutPdf(
      name: '${title.replaceAll(' ', '_')}.pdf',
      onLayout: (_) => toPdf(businessName: businessName),
    );
  }
}

/// Real SQLite report generator covering all 10 required Phase 6 reports.
/// Zero mock data, strict `business_id` isolation, and zero double-counting.
final class SqliteReportsService {
  const SqliteReportsService(this._db);
  final Database _db;

  Future<ReportTableData> generate({
    required String businessId,
    required ReportType type,
    DateTime? fromDate,
    DateTime? toDate,
    String? customerId,
  }) async {
    final fromIso = fromDate?.toUtc().toIso8601String();
    final toIso = toDate == null
        ? null
        : DateTime.utc(
            toDate.year,
            toDate.month,
            toDate.day,
            23,
            59,
            59,
          ).toIso8601String();

    switch (type) {
      case ReportType.sales:
        return _salesReport(businessId, fromIso, toIso, customerId);
      case ReportType.customerSales:
        return _customerSalesReport(businessId, fromIso, toIso);
      case ReportType.customerDues:
        return _customerDuesReport(businessId, customerId);
      case ReportType.overdueAgeing:
        return _overdueAgeingReport(businessId, customerId);
      case ReportType.paymentCollection:
        return _paymentCollectionReport(businessId, fromIso, toIso, customerId);
      case ReportType.inventory:
        return _inventoryReport(businessId);
      case ReportType.fineSilver:
        return _fineSilverReport(businessId, fromIso, toIso, customerId);
      case ReportType.manufacturing:
        return _manufacturingReport(businessId, fromIso, toIso);
      case ReportType.salesReturns:
        return _returnsReport(businessId, fromIso, toIso, customerId);
      case ReportType.rateHistory:
        return _rateHistoryReport(businessId, fromIso, toIso);
    }
  }

  Future<ReportTableData> _salesReport(
    String businessId,
    String? fromIso,
    String? toIso,
    String? customerId,
  ) async {
    final where = <String>[
      'business_id = ?',
      "status NOT IN ('draft', 'cancelled')",
    ];
    final args = <Object?>[businessId];
    if (fromIso != null) {
      where.add('invoice_date >= ?');
      args.add(fromIso);
    }
    if (toIso != null) {
      where.add('invoice_date <= ?');
      args.add(toIso);
    }
    if (customerId != null && customerId.isNotEmpty) {
      where.add('customer_id = ?');
      args.add(customerId);
    }
    final rows = await _db.query(
      'invoices',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'invoice_date DESC',
    );
    var totalPaise = 0;
    var taxPaise = 0;
    final tableRows = <List<String>>[];
    for (final r in rows) {
      final gt = (r['grand_total_paise'] as int?) ?? 0;
      final tx = (r['tax_total_paise'] as int?) ?? 0;
      totalPaise += gt;
      taxPaise += tx;
      tableRows.add([
        (r['invoice_number'] as String? ?? ''),
        (r['invoice_date'] as String? ?? '').substring(0, 10),
        (r['customer_name_snapshot'] as String? ?? ''),
        (r['invoice_type'] == 'gst' ? 'GST' : 'Non-GST'),
        MoneyPaise((r['taxable_total_paise'] as int?) ?? 0).formatInr(),
        MoneyPaise(tx).formatInr(),
        MoneyPaise(gt).formatInr(),
      ]);
    }
    return ReportTableData(
      title: 'Sales Report',
      columns: const [
        'Invoice #',
        'Date',
        'Customer',
        'Type',
        'Taxable',
        'Tax',
        'Grand Total',
      ],
      rows: tableRows,
      summaryNote:
          'Invoices: ${rows.length} | Tax Total: ${MoneyPaise(taxPaise).formatInr()} | Total Sales: ${MoneyPaise(totalPaise).formatInr()}',
    );
  }

  Future<ReportTableData> _customerSalesReport(
    String businessId,
    String? fromIso,
    String? toIso,
  ) async {
    final where = <String>[
      'i.business_id = ?',
      "i.status NOT IN ('draft', 'cancelled')",
    ];
    final args = <Object?>[businessId];
    if (fromIso != null) {
      where.add('i.invoice_date >= ?');
      args.add(fromIso);
    }
    if (toIso != null) {
      where.add('i.invoice_date <= ?');
      args.add(toIso);
    }
    final rows = await _db.rawQuery('''
      SELECT
        i.customer_name_snapshot AS name,
        COUNT(*) AS inv_count,
        SUM(i.total_gross_weight_mg) AS gross_mg,
        SUM(i.grand_total_paise) AS total_paise
      FROM invoices i
      WHERE ${where.join(' AND ')}
      GROUP BY i.customer_id
      ORDER BY total_paise DESC
      ''', args);
    var grand = 0;
    final tableRows = <List<String>>[];
    for (final r in rows) {
      final t = (r['total_paise'] as int?) ?? 0;
      grand += t;
      tableRows.add([
        r['name'] as String? ?? '',
        '${r['inv_count']}',
        WeightMg(
          (r['gross_mg'] as int?) ?? 0,
        ).formatGrams(trimTrailingZeros: true),
        MoneyPaise(t).formatInr(),
      ]);
    }
    return ReportTableData(
      title: 'Customer-Wise Sales',
      columns: const ['Customer', 'Invoices', 'Gross Wt', 'Total Sales'],
      rows: tableRows,
      summaryNote: 'Total Sales: ${MoneyPaise(grand).formatInr()}',
    );
  }

  Future<ReportTableData> _customerDuesReport(
    String businessId,
    String? customerId,
  ) async {
    final where = <String>['c.business_id = ?', 'c.is_deleted = 0'];
    final args = <Object?>[businessId];
    if (customerId != null && customerId.isNotEmpty) {
      where.add('c.id = ?');
      args.add(customerId);
    }
    // Single source of truth: append-only ledger_entries (no double subtraction!).
    final rows = await _db.rawQuery('''
      SELECT
        c.name,
        c.phone,
        COALESCE(SUM(l.debit_paise), 0) AS total_dr,
        COALESCE(SUM(l.credit_paise), 0) AS total_cr,
        COALESCE(SUM(l.debit_paise - l.credit_paise), 0) AS balance
      FROM customers c
      LEFT JOIN ledger_entries l
        ON l.business_id = c.business_id AND l.customer_id = c.id
      WHERE ${where.join(' AND ')}
      GROUP BY c.id
      ORDER BY balance DESC
      ''', args);
    var totalOut = 0;
    final tableRows = <List<String>>[];
    for (final r in rows) {
      final bal = (r['balance'] as int?) ?? 0;
      if (bal > 0) totalOut += bal;
      tableRows.add([
        r['name'] as String? ?? '',
        r['phone'] as String? ?? '',
        MoneyPaise((r['total_dr'] as int?) ?? 0).formatInr(),
        MoneyPaise((r['total_cr'] as int?) ?? 0).formatInr(),
        MoneyPaise(bal).formatInr(),
      ]);
    }
    return ReportTableData(
      title: 'Customer Outstanding / Dues',
      columns: const [
        'Customer',
        'Mobile',
        'Total Debits',
        'Total Credits',
        'Net Balance',
      ],
      rows: tableRows,
      summaryNote:
          'Total Receivable (positive balances): ${MoneyPaise(totalOut).formatInr()} | Cash dues only (metal separate).',
    );
  }

  Future<ReportTableData> _overdueAgeingReport(
    String businessId,
    String? customerId,
  ) async {
    final where = <String>[
      'i.business_id = ?',
      "i.status NOT IN ('draft', 'cancelled', 'paid')",
    ];
    final args = <Object?>[businessId];
    if (customerId != null && customerId.isNotEmpty) {
      where.add('i.customer_id = ?');
      args.add(customerId);
    }
    final rows = await _db.rawQuery('''
      SELECT
        i.invoice_number,
        i.customer_name_snapshot,
        i.due_date,
        i.grand_total_paise,
        COALESCE((
          SELECT SUM(CASE WHEN pa.is_reversal = 0 THEN pa.amount_paise ELSE -pa.amount_paise END)
          FROM payment_allocations pa
          WHERE pa.business_id = i.business_id AND pa.invoice_id = i.id
        ), 0) AS paid,
        COALESCE((
          SELECT SUM(cn.total_amount_paise)
          FROM credit_notes cn
          WHERE cn.business_id = i.business_id AND cn.invoice_id = i.id
        ), 0) AS credited
      FROM invoices i
      WHERE ${where.join(' AND ')}
      ORDER BY i.due_date ASC
      ''', args);
    final now = DateTime.now().toUtc();
    final today = DateTime(now.year, now.month, now.day);
    var totalOverdue = 0;
    final tableRows = <List<String>>[];
    for (final r in rows) {
      final due =
          (r['grand_total_paise']! as int) -
          ((r['paid'] as int?) ?? 0) -
          ((r['credited'] as int?) ?? 0);
      if (due <= 0) continue;
      final d = DateTime.tryParse(r['due_date'] as String? ?? '');
      final days = d == null
          ? 0
          : today.difference(DateTime(d.year, d.month, d.day)).inDays;
      if (days <= 0) continue;
      totalOverdue += due;
      final bucket = days <= 30
          ? '1-30 days'
          : days <= 60
          ? '31-60 days'
          : '60+ days';
      tableRows.add([
        r['invoice_number'] as String? ?? '',
        r['customer_name_snapshot'] as String? ?? '',
        (r['due_date'] as String? ?? '').substring(0, 10),
        '$days d',
        bucket,
        MoneyPaise(due).formatInr(),
      ]);
    }
    return ReportTableData(
      title: 'Overdue Ageing Report',
      columns: const [
        'Invoice #',
        'Customer',
        'Due Date',
        'Age',
        'Bucket',
        'Balance Due',
      ],
      rows: tableRows,
      summaryNote: 'Total Overdue: ${MoneyPaise(totalOverdue).formatInr()}',
    );
  }

  Future<ReportTableData> _paymentCollectionReport(
    String businessId,
    String? fromIso,
    String? toIso,
    String? customerId,
  ) async {
    final where = <String>['p.business_id = ?', "p.status = 'posted'"];
    final args = <Object?>[businessId];
    if (fromIso != null) {
      where.add('p.payment_date >= ?');
      args.add(fromIso);
    }
    if (toIso != null) {
      where.add('p.payment_date <= ?');
      args.add(toIso);
    }
    if (customerId != null && customerId.isNotEmpty) {
      where.add('p.customer_id = ?');
      args.add(customerId);
    }
    final rows = await _db.rawQuery('''
      SELECT p.*, c.name AS customer_name
      FROM payments p
      INNER JOIN customers c ON c.business_id = p.business_id AND c.id = p.customer_id
      WHERE ${where.join(' AND ')}
      ORDER BY p.payment_date DESC
      ''', args);
    var total = 0;
    final tableRows = <List<String>>[];
    for (final r in rows) {
      final amt = (r['amount_paise'] as int?) ?? 0;
      total += amt;
      tableRows.add([
        r['payment_number'] as String? ?? '',
        (r['payment_date'] as String? ?? '').substring(0, 10),
        r['customer_name'] as String? ?? '',
        r['payment_method'] as String? ?? '',
        MoneyPaise(amt).formatInr(),
      ]);
    }
    return ReportTableData(
      title: 'Payment Collection Report',
      columns: const ['Payment #', 'Date', 'Customer', 'Method', 'Amount'],
      rows: tableRows,
      summaryNote:
          'Payments: ${rows.length} | Total Collected: ${MoneyPaise(total).formatInr()} (allocations never double-counted)',
    );
  }

  Future<ReportTableData> _inventoryReport(String businessId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        si.item_code, si.item_name, si.stock_bucket,
        COALESCE(SUM(sm.quantity_delta), 0) AS qty,
        COALESCE(SUM(sm.gross_weight_delta_mg), 0) AS gross_mg,
        COALESCE(SUM(sm.fine_weight_delta_mg), 0) AS fine_mg
      FROM stock_items si
      LEFT JOIN stock_movements sm
        ON sm.business_id = si.business_id AND sm.stock_item_id = si.id
      WHERE si.business_id = ?
      GROUP BY si.id
      ORDER BY si.stock_bucket ASC, si.item_name ASC
      ''',
      [businessId],
    );
    var totalFine = 0;
    final tableRows = <List<String>>[];
    for (final r in rows) {
      final fine = (r['fine_mg'] as int?) ?? 0;
      totalFine += fine;
      tableRows.add([
        r['item_code'] as String? ?? '',
        r['item_name'] as String? ?? '',
        r['stock_bucket'] as String? ?? '',
        '${r['qty']}',
        WeightMg(
          (r['gross_mg'] as int?) ?? 0,
        ).formatGrams(trimTrailingZeros: true),
        WeightMg(fine).formatGrams(trimTrailingZeros: true),
      ]);
    }
    return ReportTableData(
      title: 'Inventory / Stock Report (Business-Owned Only)',
      columns: const ['Code', 'Item', 'Bucket', 'Qty', 'Gross Wt', 'Fine Wt'],
      rows: tableRows,
      summaryNote:
          'Total Business-Owned Fine Weight: ${WeightMg(totalFine).formatGrams(trimTrailingZeros: true)} (customer-owned metal excluded).',
    );
  }

  Future<ReportTableData> _fineSilverReport(
    String businessId,
    String? fromIso,
    String? toIso,
    String? customerId,
  ) async {
    final where = <String>['d.business_id = ?'];
    final args = <Object?>[businessId];
    if (fromIso != null) {
      where.add('d.deposit_date >= ?');
      args.add(fromIso);
    }
    if (toIso != null) {
      where.add('d.deposit_date <= ?');
      args.add(toIso);
    }
    if (customerId != null && customerId.isNotEmpty) {
      where.add('d.customer_id = ?');
      args.add(customerId);
    }
    final rows = await _db.rawQuery('''
      SELECT
        d.deposit_number, d.ownership_mode, d.accepted_fine_weight_mg,
        d.accepted_value_paise, d.status, c.name AS customer_name,
        COALESCE((
          SELECT SUM(m.fine_weight_delta_mg)
          FROM fine_silver_movements m
          WHERE m.business_id = d.business_id AND m.deposit_id = d.id
        ), 0) AS remaining_fine_mg
      FROM fine_silver_deposits d
      INNER JOIN customers c ON c.business_id = d.business_id AND c.id = d.customer_id
      WHERE ${where.join(' AND ')}
      ORDER BY d.deposit_date DESC
      ''', args);
    var custOwnedRem = 0;
    final tableRows = <List<String>>[];
    for (final r in rows) {
      final rem = (r['remaining_fine_mg'] as int?) ?? 0;
      if (r['ownership_mode'] == 'customer_owned') custOwnedRem += rem;
      tableRows.add([
        r['deposit_number'] as String? ?? '',
        r['customer_name'] as String? ?? '',
        r['ownership_mode'] as String? ?? '',
        WeightMg(
          (r['accepted_fine_weight_mg'] as int?) ?? 0,
        ).formatGrams(trimTrailingZeros: true),
        WeightMg(rem).formatGrams(trimTrailingZeros: true),
        MoneyPaise((r['accepted_value_paise'] as int?) ?? 0).formatInr(),
        r['status'] as String? ?? '',
      ]);
    }
    return ReportTableData(
      title: 'Fine Silver Deposits & Balances',
      columns: const [
        'Lot #',
        'Customer',
        'Ownership',
        'Accepted Fine',
        'Remaining Fine',
        'Accepted Value',
        'Status',
      ],
      rows: tableRows,
      summaryNote:
          'Remaining Customer-Owned Metal Held: ${WeightMg(custOwnedRem).formatGrams(trimTrailingZeros: true)} (separate from cash dues).',
    );
  }

  Future<ReportTableData> _manufacturingReport(
    String businessId,
    String? fromIso,
    String? toIso,
  ) async {
    final where = <String>['business_id = ?'];
    final args = <Object?>[businessId];
    if (fromIso != null) {
      where.add('production_date >= ?');
      args.add(fromIso);
    }
    if (toIso != null) {
      where.add('production_date <= ?');
      args.add(toIso);
    }
    final rows = await _db.query(
      'production_batches',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'production_date DESC',
    );
    final tableRows = <List<String>>[];
    for (final r in rows) {
      tableRows.add([
        r['batch_number'] as String? ?? '',
        r['status'] as String? ?? '',
        WeightMg(
          (r['total_input_fine_mg'] as int?) ?? 0,
        ).formatGrams(trimTrailingZeros: true),
        WeightMg(
          (r['total_output_fine_mg'] as int?) ?? 0,
        ).formatGrams(trimTrailingZeros: true),
        WeightMg(
          (r['recoverable_scrap_fine_mg'] as int?) ?? 0,
        ).formatGrams(trimTrailingZeros: true),
        WeightMg(
          (r['unexplained_fine_diff_mg'] as int?) ?? 0,
        ).formatGrams(trimTrailingZeros: true),
      ]);
    }
    return ReportTableData(
      title: 'Manufacturing Summary Report',
      columns: const [
        'Batch #',
        'Status',
        'Input Fine',
        'Output Fine',
        'Scrap Fine',
        'Unexplained Fine',
      ],
      rows: tableRows,
      summaryNote: 'Total Batches: ${rows.length}',
    );
  }

  Future<ReportTableData> _returnsReport(
    String businessId,
    String? fromIso,
    String? toIso,
    String? customerId,
  ) async {
    final where = <String>['r.business_id = ?'];
    final args = <Object?>[businessId];
    if (fromIso != null) {
      where.add('r.return_date >= ?');
      args.add(fromIso);
    }
    if (toIso != null) {
      where.add('r.return_date <= ?');
      args.add(toIso);
    }
    if (customerId != null && customerId.isNotEmpty) {
      where.add('r.customer_id = ?');
      args.add(customerId);
    }
    final rows = await _db.rawQuery('''
      SELECT r.return_number, r.return_date, r.status, r.customer_reason,
             i.invoice_number, c.name AS customer_name
      FROM sales_returns r
      INNER JOIN invoices i ON i.business_id = r.business_id AND i.id = r.invoice_id
      INNER JOIN customers c ON c.business_id = r.business_id AND c.id = r.customer_id
      WHERE ${where.join(' AND ')}
      ORDER BY r.return_date DESC
      ''', args);
    return ReportTableData(
      title: 'Sales Returns Report',
      columns: const [
        'Return #',
        'Date',
        'Invoice #',
        'Customer',
        'Status',
        'Reason',
      ],
      rows: [
        for (final r in rows)
          [
            r['return_number'] as String? ?? '',
            (r['return_date'] as String? ?? '').substring(0, 10),
            r['invoice_number'] as String? ?? '',
            r['customer_name'] as String? ?? '',
            r['status'] as String? ?? '',
            r['customer_reason'] as String? ?? '',
          ],
      ],
      summaryNote: 'Total Returns: ${rows.length}',
    );
  }

  Future<ReportTableData> _rateHistoryReport(
    String businessId,
    String? fromIso,
    String? toIso,
  ) async {
    final where = <String>['business_id = ?'];
    final args = <Object?>[businessId];
    if (fromIso != null) {
      where.add('effective_at >= ?');
      args.add(fromIso);
    }
    if (toIso != null) {
      where.add('effective_at <= ?');
      args.add(toIso);
    }
    final rows = await _db.query(
      'silver_rates',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'effective_at DESC',
    );
    return ReportTableData(
      title: 'Silver Rate & History Report',
      columns: const [
        'Effective At',
        'Source',
        'Market/kg',
        'Selling/kg',
        'Fine/kg',
        'Status',
      ],
      rows: [
        for (final r in rows)
          [
            (r['effective_at'] as String? ?? '').substring(0, 10),
            r['source'] as String? ?? '',
            RatePerKgPaise(
              r['base_rate_paise_per_kg']! as int,
            ).formatInrPerKg(),
            RatePerKgPaise(
              r['selling_rate_paise_per_kg']! as int,
            ).formatInrPerKg(),
            RatePerKgPaise(
              r['fine_rate_paise_per_kg']! as int,
            ).formatInrPerKg(),
            r['status'] as String? ?? '',
          ],
      ],
      summaryNote: 'Rate entries: ${rows.length}',
    );
  }
}
