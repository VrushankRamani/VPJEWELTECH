import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../features/customers/domain/customer_models.dart';
import '../../features/fine_silver/domain/fine_silver_models.dart';
import '../../shared/models/precision_values.dart';

/// Generates PDF documents for:
/// 1. Customer Account Statements (strictly from append-only `ledger_entries`).
/// 2. Fine-Silver Deposit Receipts (from immutable deposit lot records).
///
/// Uses PDF-safe `Rs.` formatting because built-in Helvetica lacks the `₹` glyph.
abstract final class StatementPdfService {
  static const _navy = PdfColor.fromInt(0xFF162332);
  static const _gold = PdfColor.fromInt(0xFFB89352);
  static const _muted = PdfColor.fromInt(0xFF5A6572);
  static const _border = PdfColor.fromInt(0xFFE0D9CC);
  static const _ivory = PdfColor.fromInt(0xFFF8F6F1);

  static String _rs(int paise) {
    return 'Rs. ${MoneyPaise(paise.abs()).formatInr(includeSymbol: false)}';
  }

  /// Builds a multi-page Customer Financial Statement PDF.
  /// Fine-silver metal balances are NEVER mixed into this rupee statement.
  static Future<Uint8List> buildCustomerStatementPdf({
    required String businessName,
    String? businessGstin,
    String? businessAddress,
    required Customer customer,
    required List<CustomerLedgerEntry> entries,
    DateTime? generatedAt,
  }) async {
    final doc = pw.Document();
    final genDate = (generatedAt ?? DateTime.now())
        .toUtc()
        .toIso8601String()
        .split('T')
        .first;

    var runningPaise = 0;
    final rows = <List<String>>[];
    for (final e in entries) {
      runningPaise += e.debitPaise - e.creditPaise;
      final suffix = runningPaise > 0
          ? ' Dr'
          : runningPaise < 0
          ? ' Cr'
          : '';
      rows.add([
        e.entryDate.split('T').first,
        e.entryType,
        (e.description ?? '-').replaceAll('₹', 'Rs. '),
        e.debitPaise > 0 ? _rs(e.debitPaise) : '-',
        e.creditPaise > 0 ? _rs(e.creditPaise) : '-',
        '${_rs(runningPaise)}$suffix',
      ]);
    }
    final closingSuffix = runningPaise > 0
        ? ' Dr (Receivable)'
        : runningPaise < 0
        ? ' Cr (Advance)'
        : ' (Settled)';

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        footer: (context) => pw.Container(
          padding: const pw.EdgeInsets.only(top: 6),
          decoration: const pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: _border, width: 0.7)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                '$businessName | Customer Statement | Generated $genDate',
                style: const pw.TextStyle(fontSize: 8, color: _muted),
              ),
              pw.Text(
                'Page ${context.pageNumber} of ${context.pagesCount}',
                style: const pw.TextStyle(fontSize: 8, color: _muted),
              ),
            ],
          ),
        ),
        build: (_) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              color: _navy,
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        businessName,
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 16,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      if (businessAddress != null &&
                          businessAddress.trim().isNotEmpty)
                        pw.Text(
                          businessAddress,
                          style: const pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 8,
                          ),
                        ),
                      if (businessGstin != null &&
                          businessGstin.trim().isNotEmpty)
                        pw.Text(
                          'GSTIN: $businessGstin',
                          style: const pw.TextStyle(color: _gold, fontSize: 8),
                        ),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'CUSTOMER STATEMENT',
                      style: pw.TextStyle(
                        color: _gold,
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.Text(
                      'Date: $genDate',
                      style: const pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 8,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: _ivory,
              border: pw.Border.all(color: _border),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Customer: ${customer.name}',
                      style: pw.TextStyle(
                        fontSize: 11,
                        fontWeight: pw.FontWeight.bold,
                        color: _navy,
                      ),
                    ),
                    pw.Text(
                      'Mobile: ${customer.phone}${customer.city != null && customer.city!.isNotEmpty ? ' | ${customer.city}' : ''}',
                      style: const pw.TextStyle(fontSize: 8, color: _muted),
                    ),
                    if (customer.gstin != null && customer.gstin!.isNotEmpty)
                      pw.Text(
                        'GSTIN: ${customer.gstin}',
                        style: const pw.TextStyle(fontSize: 8, color: _muted),
                      ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'Closing Balance',
                      style: const pw.TextStyle(fontSize: 8, color: _muted),
                    ),
                    pw.Text(
                      '${_rs(runningPaise)}$closingSuffix',
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                        color: _navy,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          if (rows.isEmpty)
            pw.Text(
              'No ledger entries recorded for this customer yet.',
              style: const pw.TextStyle(fontSize: 9, color: _muted),
            )
          else
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(
                color: PdfColors.white,
                fontSize: 8,
                fontWeight: pw.FontWeight.bold,
              ),
              headerDecoration: const pw.BoxDecoration(color: _navy),
              cellStyle: const pw.TextStyle(fontSize: 8),
              border: pw.TableBorder.all(color: _border, width: 0.5),
              headers: const [
                'Date',
                'Type',
                'Description',
                'Debit',
                'Credit',
                'Running Balance',
              ],
              data: rows,
            ),
          pw.SizedBox(height: 12),
          pw.Text(
            'Note: This statement shows INR financial ledger entries only. Any customer-owned fine silver metal balance is tracked strictly separately in the Fine Silver Metal Account.',
            style: const pw.TextStyle(fontSize: 7.5, color: _muted),
          ),
        ],
      ),
    );
    return doc.save();
  }

  /// Builds a Fine-Silver Deposit Receipt PDF from an immutable deposit lot.
  static Future<Uint8List> buildFineSilverReceiptPdf({
    required String businessName,
    String? businessGstin,
    String? businessAddress,
    required FineSilverDepositLot lot,
  }) async {
    final doc = pw.Document();
    final depDate = lot.depositDate.split('T').first;
    final ratePerG = RateMicroInrPerG(
      lot.appliedRateMicroInrPerG,
    ).formatInrPerGram().replaceAll('₹', 'Rs. ');
    final deductionPct = PercentageX10000(lot.deductionPctX10000).format();

    pw.Widget kv(String k, String v, {bool bold = false}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      child: pw.Row(
        children: [
          pw.SizedBox(
            width: 190,
            child: pw.Text(
              k,
              style: const pw.TextStyle(fontSize: 9, color: _muted),
            ),
          ),
          pw.Expanded(
            child: pw.Text(
              v,
              style: pw.TextStyle(
                fontSize: 9,
                fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: _navy,
              ),
            ),
          ),
        ],
      ),
    );

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.all(14),
              decoration: pw.BoxDecoration(
                color: _navy,
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          businessName,
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 16,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        if (businessAddress != null &&
                            businessAddress.trim().isNotEmpty)
                          pw.Text(
                            businessAddress,
                            style: const pw.TextStyle(
                              color: PdfColors.white,
                              fontSize: 8,
                            ),
                          ),
                        if (businessGstin != null &&
                            businessGstin.trim().isNotEmpty)
                          pw.Text(
                            'GSTIN: $businessGstin',
                            style: const pw.TextStyle(
                              color: _gold,
                              fontSize: 8,
                            ),
                          ),
                      ],
                    ),
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        'FINE SILVER RECEIPT',
                        style: pw.TextStyle(
                          color: _gold,
                          fontSize: 12,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        lot.depositNumber,
                        style: const pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 9,
                        ),
                      ),
                      pw.Text(
                        'Date: $depDate',
                        style: const pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 8,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 16),
            pw.Container(
              padding: const pw.EdgeInsets.all(14),
              decoration: pw.BoxDecoration(
                color: _ivory,
                border: pw.Border.all(color: _border),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  kv('Customer', lot.customerName, bold: true),
                  kv('Ownership Mode', lot.ownershipMode.label, bold: true),
                  kv('Lot Status', lot.status.label),
                  pw.Divider(color: _border),
                  kv(
                    'Gross Weight',
                    lot.grossWeight.formatGrams(trimTrailingZeros: true),
                  ),
                  kv(
                    'Declared Touch (per 1000)',
                    TouchX100(lot.declaredTouchX100).format(),
                  ),
                  kv(
                    'Tested / Verified Touch',
                    lot.testedTouchX100 == null
                        ? 'Not tested'
                        : TouchX100(lot.testedTouchX100!).format(),
                  ),
                  kv(
                    'Applied Touch & Basis',
                    '${TouchX100(lot.appliedTouchX100).format()} (${lot.appliedTouchBasis.label})',
                    bold: true,
                  ),
                  kv(
                    'Calculated Fine Weight',
                    lot.fineWeight.formatGrams(trimTrailingZeros: true),
                    bold: true,
                  ),
                  pw.Divider(color: _border),
                  kv('Locked Fine Silver Rate', ratePerG),
                  kv('Rate Source', lot.rateSource),
                  kv('Rate Effective At', lot.rateEffectiveAt.split('T').first),
                  kv('Gross Fine Value', _rs(lot.grossFineValuePaise)),
                  kv(
                    'Deduction Basis & Rate',
                    '${lot.deductionBasis.label} ($deductionPct)',
                  ),
                  kv('Deduction Amount', _rs(lot.deductionAmountPaise)),
                  kv(
                    'Accepted Fine Weight',
                    WeightMg(
                      lot.acceptedFineWeightMg,
                    ).formatGrams(trimTrailingZeros: true),
                  ),
                  kv('Accepted Value', _rs(lot.acceptedValuePaise), bold: true),
                  pw.Divider(color: _border),
                  kv(
                    'Used Fine Silver',
                    WeightMg(
                      lot.usedFineMg,
                    ).formatGrams(trimTrailingZeros: true),
                  ),
                  kv(
                    'Returned to Customer',
                    WeightMg(
                      lot.returnedFineMg,
                    ).formatGrams(trimTrailingZeros: true),
                  ),
                  kv(
                    'Remaining Fine Balance',
                    lot.remainingFineWeight.formatGrams(
                      trimTrailingZeros: true,
                    ),
                    bold: true,
                  ),
                  if (lot.notes != null && lot.notes!.trim().isNotEmpty)
                    kv('Notes', lot.notes!),
                ],
              ),
            ),
            pw.SizedBox(height: 16),
            pw.Text(
              lot.ownershipMode == FineSilverOwnershipMode.customerOwned
                  ? 'Note: Customer-owned silver held by the business. It is NOT business inventory and does NOT automatically reduce INR cash dues.'
                  : 'Note: Outright purchase agreed with the customer. Financial credit is recorded separately in the customer ledger.',
              style: const pw.TextStyle(fontSize: 8, color: _muted),
            ),
            pw.Spacer(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  children: [
                    pw.Container(width: 140, height: 0.7, color: _navy),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      'Customer Signature',
                      style: const pw.TextStyle(fontSize: 8, color: _muted),
                    ),
                  ],
                ),
                pw.Column(
                  children: [
                    pw.Container(width: 140, height: 0.7, color: _navy),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      'Authorized Signatory',
                      style: const pw.TextStyle(fontSize: 8, color: _muted),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return doc.save();
  }

  static Future<void> printCustomerStatement({
    required String businessName,
    String? businessGstin,
    String? businessAddress,
    required Customer customer,
    required List<CustomerLedgerEntry> entries,
  }) async {
    final safeName = customer.name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    await Printing.layoutPdf(
      name: 'Statement_$safeName.pdf',
      onLayout: (_) => buildCustomerStatementPdf(
        businessName: businessName,
        businessGstin: businessGstin,
        businessAddress: businessAddress,
        customer: customer,
        entries: entries,
      ),
    );
  }

  static Future<void> printFineSilverReceipt({
    required String businessName,
    String? businessGstin,
    String? businessAddress,
    required FineSilverDepositLot lot,
  }) async {
    await Printing.layoutPdf(
      name: '${lot.depositNumber}.pdf',
      onLayout: (_) => buildFineSilverReceiptPdf(
        businessName: businessName,
        businessGstin: businessGstin,
        businessAddress: businessAddress,
        lot: lot,
      ),
    );
  }
}
