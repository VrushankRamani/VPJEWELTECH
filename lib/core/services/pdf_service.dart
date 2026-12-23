import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../features/billing/application/invoice_calculator.dart';
import '../../shared/models/finance.dart';
import '../../shared/models/fine_silver.dart';
import '../../shared/models/invoice.dart';
import '../../shared/models/product.dart';
import '../utils/precision.dart';

/// Pure Dart PDF generation, print preview, local save, and native share helper.
///
/// Uses `Rs.` instead of the Unicode `₹` symbol with built-in Helvetica fonts
/// so PDFs never render missing-glyph boxes on any viewer or platform without
/// bundling extra font assets.
///
/// All invoice PDFs read strictly from saved snapshots — never live tables.
class PdfService {
  const PdfService();

  static String _rs(int paise) {
    final rupees = Money.fromPaise(paise).toRupeesDecimal();
    return 'Rs. ${rupees.toStringAsFixed(2)}';
  }

  static String _wt(int mg) {
    return '${Weight.fromMilligrams(mg).toGramsDecimal().toStringAsFixed(3)} g';
  }

  static String _safeAscii(String raw) => raw
      .replaceAll('₹', 'Rs. ')
      .replaceAll('—', '-')
      .replaceAll('–', '-')
      .replaceAll('•', '|');

  static String _num(int paise) {
    final rupees = Money.fromPaise(paise).toRupeesDecimal();
    return rupees.toStringAsFixed(2);
  }

  static String _wtPlain(int mg) {
    return Weight.fromMilligrams(mg).toGramsDecimal().toStringAsFixed(3);
  }

  static String _bpsPct(int bps) {
    final pct = PercentageBps.fromBps(bps).toPercentDecimal().toString();
    return '$pct%';
  }

  Future<Uint8List> buildInvoicePdf(Invoice invoice) async {
    final doc = pw.Document();
    const navy = PdfColor.fromInt(0xFF1E3A5F);
    const teal = PdfColor.fromInt(0xFF0E7490);
    const cardBg = PdfColor.fromInt(0xFFF1F5F9);
    const zebraBg = PdfColor.fromInt(0xFFF8FAFC);
    const borderCol = PdfColor.fromInt(0xFFCBD5E1);
    const mutedText = PdfColor.fromInt(0xFF475569);
    const dangerBg = PdfColor.fromInt(0xFFFEE2E2);
    const dangerText = PdfColor.fromInt(0xFFB91C1C);

    final biz = invoice.businessSnapshot;
    final cust = invoice.customerSnapshot;
    final rateSnap = invoice.rateSnapshot;
    final isGst = invoice.isGstInvoice;
    final title = isGst ? 'TAX INVOICE' : 'INVOICE / BILL OF SUPPLY';

    final hasExtraCharges = invoice.items.any(
      (it) =>
          it.makingChargePaise > 0 ||
          it.wastageChargePaise > 0 ||
          it.otherChargePaise > 0 ||
          it.discountPaise > 0,
    );
    // Auto-switch to A4 Landscape when GST columns or multiple charge columns
    // would crowd Portrait width so zero text overlaps or wraps awkwardly.
    final useLandscape = isGst || hasExtraCharges;

    final metalTotal = invoice.items.fold<int>(
      0,
      (s, it) => s + it.metalValuePaise,
    );
    final makingTotal = invoice.items.fold<int>(
      0,
      (s, it) => s + it.makingChargePaise,
    );
    final wastageOtherTotal = invoice.items.fold<int>(
      0,
      (s, it) => s + it.wastageChargePaise + it.otherChargePaise,
    );
    final discountTotal = invoice.items.fold<int>(
      0,
      (s, it) => s + it.discountPaise,
    );

    final gstSummary = isGst
        ? InvoiceCalculator.summarizeGstByHsnAndRate(
            items: invoice.items,
            gstMode: invoice.gstMode,
          )
        : const <GstSummaryRow>[];

    final bizLocation = [
      biz['city'],
      biz['state'],
      biz['pin_code'],
    ].whereType<String>().where((s) => s.trim().isNotEmpty).join(', ');
    final custLocation = [
      cust['city'],
      cust['state'],
      cust['pin_code'],
    ].whereType<String>().where((s) => s.trim().isNotEmpty).join(', ');

    final rateSource =
        (rateSnap['description'] as String?) ??
        (rateSnap['source'] as String?) ??
        'Manual rate';
    final overrideReason = rateSnap['manual_override_reason'] as String?;
    final roundingMode = (rateSnap['rounding_policy'] as String?) ?? 'half_up';

    final headers = <String>[
      '#',
      'Item / HSN',
      'Qty',
      'Gross (g)',
      'Touch',
      'Fine (g)',
      'Rate (Rs./g)',
      'Metal',
      if (useLandscape) ...['Making', 'Wast./Oth', 'Disc'],
      'Taxable',
      if (isGst) 'GST % / Amt',
      'Row Total',
    ];

    final rows = <List<String>>[
      for (var i = 0; i < invoice.items.length; i++)
        () {
          final it = invoice.items[i];
          final metaParts = <String>[
            if ((it.skuSnapshot ?? '').trim().isNotEmpty)
              'SKU: ${it.skuSnapshot!.trim()}',
            if ((it.hsnCode ?? '').trim().isNotEmpty)
              'HSN: ${it.hsnCode!.trim()}',
          ];
          final itemLabel = metaParts.isEmpty
              ? _safeAscii(it.productNameSnapshot)
              : '${_safeAscii(it.productNameSnapshot)}\n${_safeAscii(metaParts.join(' | '))}';
          final touchText = it.touchScaled == null
              ? '-'
              : Touch.fromScaled(
                  it.touchScaled!,
                ).toPerThousandDecimal().toString();
          final rateText =
              '${RatePerGram.fromE4(it.appliedRateE4PerG).toRupeesPerGramDecimal().toStringAsFixed(2)}'
              '${it.rateBasis == RateBasis.perPiece ? '/pc' : ''}';
          return <String>[
            '${i + 1}',
            itemLabel,
            '${it.quantity}',
            _wtPlain(it.grossWeightMg),
            touchText,
            _wtPlain(it.fineWeightMg),
            rateText,
            _num(it.metalValuePaise),
            if (useLandscape) ...[
              _num(it.makingChargePaise),
              _num(it.wastageChargePaise + it.otherChargePaise),
              it.discountPaise > 0 ? '-${_num(it.discountPaise)}' : '0.00',
            ],
            _num(it.taxableValuePaise),
            if (isGst) '${_bpsPct(it.gstBps)}\n${_num(it.gstPaise)}',
            _num(it.lineTotalPaise),
          ];
        }(),
    ];

    final colAlignments = <int, pw.Alignment>{};
    final colWidths = <int, pw.TableColumnWidth>{};
    var col = 0;
    colAlignments[col] = pw.Alignment.center;
    colWidths[col++] = const pw.FixedColumnWidth(20); // #
    colAlignments[col] = pw.Alignment.centerLeft;
    colWidths[col++] = const pw.FlexColumnWidth(2.4); // Item / HSN
    colAlignments[col] = pw.Alignment.centerRight;
    colWidths[col++] = const pw.FixedColumnWidth(28); // Qty
    colAlignments[col] = pw.Alignment.centerRight;
    colWidths[col++] = const pw.FixedColumnWidth(48); // Gross (g)
    colAlignments[col] = pw.Alignment.centerRight;
    colWidths[col++] = const pw.FixedColumnWidth(36); // Touch
    colAlignments[col] = pw.Alignment.centerRight;
    colWidths[col++] = const pw.FixedColumnWidth(46); // Fine (g)
    colAlignments[col] = pw.Alignment.centerRight;
    colWidths[col++] = const pw.FixedColumnWidth(54); // Rate
    colAlignments[col] = pw.Alignment.centerRight;
    colWidths[col++] = const pw.FixedColumnWidth(58); // Metal
    if (useLandscape) {
      colAlignments[col] = pw.Alignment.centerRight;
      colWidths[col++] = const pw.FixedColumnWidth(48); // Making
      colAlignments[col] = pw.Alignment.centerRight;
      colWidths[col++] = const pw.FixedColumnWidth(50); // Wast./Oth
      colAlignments[col] = pw.Alignment.centerRight;
      colWidths[col++] = const pw.FixedColumnWidth(44); // Disc
    }
    colAlignments[col] = pw.Alignment.centerRight;
    colWidths[col++] = const pw.FixedColumnWidth(58); // Taxable
    if (isGst) {
      colAlignments[col] = pw.Alignment.centerRight;
      colWidths[col++] = const pw.FixedColumnWidth(58); // GST % / Amt
    }
    colAlignments[col] = pw.Alignment.centerRight;
    colWidths[col] = const pw.FixedColumnWidth(62); // Row Total

    final footerNotes = <String>[
      if ((invoice.termsSnapshot ?? '').trim().isNotEmpty)
        'Terms: ${_safeAscii(invoice.termsSnapshot!.trim())}',
      'GST rates, HSN/SAC codes, and invoice format must be confirmed by the business/accountant before production use.',
    ];

    doc.addPage(
      pw.MultiPage(
        pageFormat: useLandscape
            ? PdfPageFormat.a4.landscape
            : PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(26, 24, 26, 28),
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 11,
              ),
              decoration: const pw.BoxDecoration(
                color: navy,
                borderRadius: pw.BorderRadius.only(
                  topLeft: pw.Radius.circular(6),
                  topRight: pw.Radius.circular(6),
                ),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          _safeAscii(
                            (biz['name'] as String?) ?? 'Business',
                          ).toUpperCase(),
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 15,
                            fontWeight: pw.FontWeight.bold,
                            letterSpacing: 0.5,
                          ),
                        ),
                        if ((biz['address'] as String?)?.isNotEmpty ?? false)
                          pw.Text(
                            _safeAscii(biz['address']! as String),
                            style: const pw.TextStyle(
                              color: PdfColor.fromInt(0xFFE2E8F0),
                              fontSize: 8.5,
                            ),
                          ),
                        if (bizLocation.isNotEmpty)
                          pw.Text(
                            _safeAscii(bizLocation),
                            style: const pw.TextStyle(
                              color: PdfColor.fromInt(0xFFE2E8F0),
                              fontSize: 8.5,
                            ),
                          ),
                        pw.Text(
                          _safeAscii(
                            [
                              if ((biz['phone'] as String?)?.isNotEmpty ??
                                  false)
                                'Ph: ${biz['phone']}',
                              if ((biz['gstin'] as String?)?.isNotEmpty ??
                                  false)
                                'GSTIN: ${biz['gstin']}',
                            ].join('  |  '),
                          ),
                          style: const pw.TextStyle(
                            color: PdfColor.fromInt(0xFFCBD5E1),
                            fontSize: 8,
                          ),
                        ),
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 14),
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    decoration: pw.BoxDecoration(
                      color: teal,
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text(
                          title,
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 9.5,
                            fontWeight: pw.FontWeight.bold,
                            letterSpacing: 0.4,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'No: ${_safeAscii(invoice.invoiceNumber)}',
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Text(
                          'Date: ${invoice.invoiceDate}'
                          '${invoice.dueDate != null ? '  |  Due: ${invoice.dueDate}' : ''}',
                          style: const pw.TextStyle(
                            color: PdfColor.fromInt(0xFFE0F2FE),
                            fontSize: 7.5,
                          ),
                        ),
                        pw.Text(
                          'Terms: ${invoice.paymentTermsDays == 0 ? 'Due on receipt' : '${invoice.paymentTermsDays} days'}'
                          '  |  Status: ${invoice.status.label.toUpperCase()}',
                          style: const pw.TextStyle(
                            color: PdfColor.fromInt(0xFFE0F2FE),
                            fontSize: 7.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            pw.Container(height: 3, color: teal),
            pw.SizedBox(height: 8),
          ],
        ),
        footer: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Divider(color: borderCol, thickness: 0.6),
            pw.SizedBox(height: 2),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Expanded(
                  child: pw.Text(
                    footerNotes.join('\n'),
                    style: const pw.TextStyle(fontSize: 7.2, color: mutedText),
                  ),
                ),
                pw.SizedBox(width: 14),
                pw.Text(
                  'Page ${context.pageNumber} of ${context.pagesCount}',
                  style: pw.TextStyle(
                    fontSize: 7.5,
                    fontWeight: pw.FontWeight.bold,
                    color: navy,
                  ),
                ),
              ],
            ),
          ],
        ),
        build: (context) => [
          if (invoice.status == InvoiceStatus.cancelled) ...[
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 6,
              ),
              margin: const pw.EdgeInsets.only(bottom: 8),
              decoration: pw.BoxDecoration(
                color: dangerBg,
                border: pw.Border.all(color: dangerText, width: 0.8),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Text(
                _safeAscii(
                  'CANCELLED INVOICE - Reason: ${invoice.cancellationReason ?? 'Not specified'}',
                ),
                style: pw.TextStyle(
                  color: dangerText,
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
          ],
          // Side-by-side Customer & Frozen Rate Snapshot cards
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 3,
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(9),
                  decoration: pw.BoxDecoration(
                    color: cardBg,
                    border: pw.Border.all(color: borderCol, width: 0.6),
                    borderRadius: pw.BorderRadius.circular(5),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'BILL TO (FROZEN SNAPSHOT)',
                        style: pw.TextStyle(
                          fontSize: 7,
                          fontWeight: pw.FontWeight.bold,
                          color: teal,
                          letterSpacing: 0.4,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        _safeAscii(
                          (cust['business_name'] as String?) ?? 'Customer',
                        ),
                        style: pw.TextStyle(
                          fontSize: 10,
                          fontWeight: pw.FontWeight.bold,
                          color: navy,
                        ),
                      ),
                      if ((cust['billing_address'] as String?)?.isNotEmpty ??
                          false)
                        pw.Text(
                          _safeAscii(cust['billing_address']! as String),
                          style: const pw.TextStyle(fontSize: 8),
                        ),
                      if (custLocation.isNotEmpty)
                        pw.Text(
                          _safeAscii(custLocation),
                          style: const pw.TextStyle(fontSize: 8),
                        ),
                      pw.Text(
                        _safeAscii(
                          [
                            if ((cust['phone'] as String?)?.isNotEmpty ?? false)
                              'Ph: ${cust['phone']}',
                            if ((cust['gstin'] as String?)?.isNotEmpty ?? false)
                              'GSTIN: ${cust['gstin']}',
                          ].join('  |  '),
                        ),
                        style: const pw.TextStyle(
                          fontSize: 7.8,
                          color: mutedText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              pw.SizedBox(width: 10),
              pw.Expanded(
                flex: 2,
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(9),
                  decoration: pw.BoxDecoration(
                    color: cardBg,
                    border: pw.Border.all(color: borderCol, width: 0.6),
                    borderRadius: pw.BorderRadius.circular(5),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'RATE & TAX SNAPSHOT',
                        style: pw.TextStyle(
                          fontSize: 7,
                          fontWeight: pw.FontWeight.bold,
                          color: teal,
                          letterSpacing: 0.4,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        'Tax Mode: ${isGst ? invoice.gstMode.label : 'Non-GST (0%)'}',
                        style: pw.TextStyle(
                          fontSize: 8.2,
                          fontWeight: pw.FontWeight.bold,
                          color: navy,
                        ),
                      ),
                      pw.Text(
                        'Rate Source: ${_safeAscii(rateSource)}',
                        style: const pw.TextStyle(fontSize: 7.8),
                      ),
                      if ((overrideReason ?? '').trim().isNotEmpty)
                        pw.Text(
                          'Override: ${_safeAscii(overrideReason!.trim())}',
                          style: const pw.TextStyle(
                            fontSize: 7.6,
                            color: mutedText,
                          ),
                        ),
                      pw.Text(
                        'Rounding: $roundingMode  |  Amounts in Rs.',
                        style: const pw.TextStyle(
                          fontSize: 7.5,
                          color: mutedText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 10),
          // Multi-row items table (header repeats cleanly on new pages)
          pw.TableHelper.fromTextArray(
            headers: headers,
            data: rows,
            border: pw.TableBorder.all(color: borderCol, width: 0.5),
            headerDecoration: const pw.BoxDecoration(color: navy),
            headerStyle: pw.TextStyle(
              color: PdfColors.white,
              fontWeight: pw.FontWeight.bold,
              fontSize: 7.6,
            ),
            oddRowDecoration: const pw.BoxDecoration(color: zebraBg),
            cellStyle: const pw.TextStyle(fontSize: 7.5),
            cellAlignments: colAlignments,
            headerAlignments: colAlignments,
            columnWidths: colWidths,
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 4,
            ),
          ),
          pw.SizedBox(height: 12),
          // Side-by-side HSN/GST summary & Charge/Tax summary
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              if (isGst && gstSummary.isNotEmpty) ...[
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'GST RATE / HSN-WISE TAX SUMMARY',
                        style: pw.TextStyle(
                          fontSize: 7.5,
                          fontWeight: pw.FontWeight.bold,
                          color: navy,
                          letterSpacing: 0.4,
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.TableHelper.fromTextArray(
                        headers: [
                          'HSN/SAC',
                          'GST %',
                          'Taxable',
                          if (invoice.gstMode == InvoiceGstMode.intraState) ...[
                            'CGST',
                            'SGST',
                          ] else
                            'IGST',
                          'Total Tax',
                        ],
                        data: [
                          for (final g in gstSummary)
                            [
                              g.hsnCode,
                              _bpsPct(g.gstBps),
                              _num(g.taxableValuePaise),
                              if (invoice.gstMode ==
                                  InvoiceGstMode.intraState) ...[
                                _num(g.cgstPaise),
                                _num(g.sgstPaise),
                              ] else
                                _num(g.igstPaise),
                              _num(g.totalGstPaise),
                            ],
                        ],
                        border: pw.TableBorder.all(
                          color: borderCol,
                          width: 0.5,
                        ),
                        headerDecoration: const pw.BoxDecoration(color: teal),
                        headerStyle: pw.TextStyle(
                          color: PdfColors.white,
                          fontWeight: pw.FontWeight.bold,
                          fontSize: 7.4,
                        ),
                        oddRowDecoration: const pw.BoxDecoration(
                          color: zebraBg,
                        ),
                        cellStyle: const pw.TextStyle(fontSize: 7.4),
                        cellAlignments: {
                          0: pw.Alignment.centerLeft,
                          1: pw.Alignment.centerRight,
                          2: pw.Alignment.centerRight,
                          3: pw.Alignment.centerRight,
                          4: pw.Alignment.centerRight,
                          if (invoice.gstMode == InvoiceGstMode.intraState)
                            5: pw.Alignment.centerRight,
                        },
                        headerAlignments: {
                          0: pw.Alignment.centerLeft,
                          1: pw.Alignment.centerRight,
                          2: pw.Alignment.centerRight,
                          3: pw.Alignment.centerRight,
                          4: pw.Alignment.centerRight,
                          if (invoice.gstMode == InvoiceGstMode.intraState)
                            5: pw.Alignment.centerRight,
                        },
                        cellPadding: const pw.EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 3.5,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 14),
              ] else
                pw.Spacer(),
              pw.Container(
                width: 242,
                decoration: pw.BoxDecoration(
                  color: cardBg,
                  border: pw.Border.all(color: borderCol, width: 0.7),
                  borderRadius: pw.BorderRadius.circular(5),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.fromLTRB(10, 8, 10, 4),
                      child: pw.Column(
                        children: [
                          _totalRow('Total Metal', _rs(metalTotal)),
                          _totalRow('Total Making', _rs(makingTotal)),
                          _totalRow('Wastage / Other', _rs(wastageOtherTotal)),
                          if (discountTotal > 0 || invoice.discountPaise > 0)
                            _totalRow(
                              'Total Discount',
                              '- ${_rs(invoice.discountPaise > 0 ? invoice.discountPaise : discountTotal)}',
                            ),
                          pw.Divider(color: borderCol, height: 8),
                          _totalRow(
                            'Taxable Value',
                            _rs(invoice.taxableValuePaise),
                            bold: true,
                          ),
                          if (isGst &&
                              invoice.gstMode == InvoiceGstMode.intraState) ...[
                            _totalRow('CGST', _rs(invoice.cgstPaise)),
                            _totalRow('SGST', _rs(invoice.sgstPaise)),
                          ] else if (isGst &&
                              invoice.gstMode == InvoiceGstMode.interState)
                            _totalRow('IGST', _rs(invoice.igstPaise)),
                          if (invoice.roundOffPaise != 0)
                            _totalRow('Round Off', _rs(invoice.roundOffPaise)),
                        ],
                      ),
                    ),
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: const pw.BoxDecoration(
                        color: navy,
                        borderRadius: pw.BorderRadius.only(
                          bottomLeft: pw.Radius.circular(4),
                          bottomRight: pw.Radius.circular(4),
                        ),
                      ),
                      child: pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text(
                            'GRAND TOTAL',
                            style: pw.TextStyle(
                              color: PdfColors.white,
                              fontSize: 10,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.Text(
                            _rs(invoice.totalPaise),
                            style: pw.TextStyle(
                              color: PdfColors.white,
                              fontSize: 11,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
    return doc.save();
  }

  Future<Uint8List> buildFineSilverReceiptPdf({
    required FineSilverDeposit deposit,
    required String businessName,
    String? businessAddress,
  }) async {
    final doc = pw.Document();
    final touch = Touch.fromScaled(
      deposit.verifiedTouchScaled ?? deposit.touchScaled,
    ).toPerThousandDecimal();

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              businessName,
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
            if ((businessAddress ?? '').isNotEmpty) pw.Text(businessAddress!),
            pw.SizedBox(height: 10),
            pw.Text(
              'FINE SILVER DEPOSIT RECEIPT',
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ),
            pw.Divider(),
            pw.SizedBox(height: 8),
            pw.Text('Receipt No: ${deposit.receiptNumber}'),
            pw.Text('Date: ${deposit.receivedAt.substring(0, 10)}'),
            pw.Text('Customer: ${deposit.customerName ?? deposit.customerId}'),
            pw.Text('Holding Type: ${deposit.holdingType.label}'),
            pw.SizedBox(height: 12),
            pw.Text('Gross Weight: ${_wt(deposit.grossWeightMg)}'),
            pw.Text('Touch / Purity: $touch / 1000'),
            pw.Text('Fine Weight: ${_wt(deposit.fineWeightMg)}'),
            if (deposit.agreedRateE4PerG != null)
              pw.Text(
                'Agreed Rate: Rs. ${RatePerGram.fromE4(deposit.agreedRateE4PerG!).toRupeesPerGramDecimal().toStringAsFixed(2)} / g',
              ),
            if (deposit.rateLockNumber != null)
              pw.Text('Rate Lock Ref: ${deposit.rateLockNumber}'),
            pw.SizedBox(height: 8),
            pw.Text('Gross Fine Value: ${_rs(deposit.grossFineValuePaise)}'),
            pw.Text(
              'Deduction (${(deposit.deductionBps / 100).toStringAsFixed(2)}%): ${_rs(deposit.deductionPaise)}',
            ),
            pw.Text(
              'Accepted Value: ${_rs(deposit.acceptedValuePaise)}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 14),
            pw.Text(
              'Note: Customer fine silver is recorded in a separate metal liability account and is not mixed with the cash ledger.',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            ),
          ],
        ),
      ),
    );
    return doc.save();
  }

  Future<Uint8List> buildCustomerStatementPdf({
    required String businessName,
    String? businessAddress,
    required String customerName,
    required List<LedgerEntry> entries,
    required int closingBalancePaise,
  }) async {
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Text(
            businessName,
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
          ),
          if ((businessAddress ?? '').isNotEmpty) pw.Text(businessAddress!),
          pw.SizedBox(height: 8),
          pw.Text(
            'CUSTOMER STATEMENT - $customerName',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headers: [
              'Date',
              'Type',
              'Description',
              'Debit',
              'Credit',
              'Balance',
            ],
            data: [
              for (final e in entries)
                [
                  e.entryDate,
                  e.entryType.label,
                  e.description,
                  e.debitPaise > 0 ? _rs(e.debitPaise) : '-',
                  e.creditPaise > 0 ? _rs(e.creditPaise) : '-',
                  _rs(e.runningBalancePaise),
                ],
            ],
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 8.5,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
          ),
          pw.SizedBox(height: 12),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Closing Balance: ${_rs(closingBalancePaise)}'
              '${closingBalancePaise > 0
                  ? ' (Due)'
                  : closingBalancePaise < 0
                  ? ' (Advance)'
                  : ' (Clear)'}',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
            ),
          ),
        ],
      ),
    );
    return doc.save();
  }

  /// Generates a polished, branded, print-ready PDF for any Phase 8 report.
  Future<Uint8List> buildReportPdf({
    required String title,
    required String businessName,
    required String dateRangeLabel,
    required List<String> headers,
    required List<List<String>> rows,
    List<MapEntry<String, String>> summary = const [],
    String? footnote,
  }) async {
    final doc = pw.Document();
    const navy = PdfColor.fromInt(0xFF1E3A5F);
    const teal = PdfColor.fromInt(0xFF0E7490);
    const cardBg = PdfColor.fromInt(0xFFF1F5F9);
    const zebraBg = PdfColor.fromInt(0xFFF8FAFC);
    const borderCol = PdfColor.fromInt(0xFFCBD5E1);
    const mutedText = PdfColor.fromInt(0xFF475569);

    final now = DateTime.now();
    final genStamp =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    // Smart right alignment for currency / weight / count columns.
    final cellAlignments = <int, pw.Alignment>{};
    for (var i = 0; i < headers.length; i++) {
      final h = headers[i].toLowerCase();
      final isNumeric =
          h.contains('total') ||
          h.contains('amount') ||
          h.contains('taxable') ||
          h.contains('gst') ||
          h.contains('billed') ||
          h.contains('paid') ||
          h.contains('outstanding') ||
          h.contains('value') ||
          h.contains('weight') ||
          h.contains('wt') ||
          h.contains('qty') ||
          h.contains('invoices') ||
          h.contains('payments') ||
          h.contains('returned') ||
          h.contains('accepted') ||
          h.contains('rejected') ||
          h.contains('input') ||
          h.contains('output') ||
          h.contains('scrap') ||
          h.contains('loss') ||
          h.contains('unexplained') ||
          h.contains('original') ||
          h.contains('used') ||
          h.contains('remaining') ||
          h.contains('ageing');
      cellAlignments[i] = isNumeric
          ? pw.Alignment.centerRight
          : pw.Alignment.centerLeft;
    }

    String safeAscii(String raw) =>
        raw.replaceAll('₹', 'Rs. ').replaceAll('—', '-').replaceAll('•', '|');

    doc.addPage(
      pw.MultiPage(
        pageFormat: headers.length > 6
            ? PdfPageFormat.a4.landscape
            : PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(26, 26, 26, 30),
        header: (context) => pw.Column(
          children: [
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 12,
              ),
              decoration: const pw.BoxDecoration(
                color: navy,
                borderRadius: pw.BorderRadius.only(
                  topLeft: pw.Radius.circular(6),
                  topRight: pw.Radius.circular(6),
                ),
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
                          safeAscii(businessName).toUpperCase(),
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 15,
                            fontWeight: pw.FontWeight.bold,
                            letterSpacing: 0.6,
                          ),
                        ),
                        pw.SizedBox(height: 3),
                        pw.Text(
                          safeAscii(title),
                          style: const pw.TextStyle(
                            color: PdfColor.fromInt(0xFFE2E8F0),
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: pw.BoxDecoration(
                      color: teal,
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text(
                          'PERIOD',
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 7,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Text(
                          safeAscii(dateRangeLabel),
                          style: const pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 9,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            pw.Container(height: 3, color: teal),
            pw.SizedBox(height: 12),
          ],
        ),
        footer: (context) => pw.Column(
          children: [
            pw.Divider(color: borderCol, thickness: 0.6),
            pw.SizedBox(height: 3),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Expanded(
                  child: pw.Text(
                    safeAscii(
                      footnote ??
                          'Generated from Silver Wholesale local SQLite ledger.',
                    ),
                    style: const pw.TextStyle(fontSize: 7.5, color: mutedText),
                    maxLines: 2,
                  ),
                ),
                pw.SizedBox(width: 12),
                pw.Text(
                  'Generated: $genStamp  |  Page ${context.pageNumber} of ${context.pagesCount}',
                  style: const pw.TextStyle(fontSize: 7.5, color: mutedText),
                ),
              ],
            ),
          ],
        ),
        build: (context) => [
          if (summary.isNotEmpty) ...[
            pw.Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                for (final item in summary)
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: pw.BoxDecoration(
                      color: cardBg,
                      border: pw.Border.all(color: borderCol, width: 0.7),
                      borderRadius: pw.BorderRadius.circular(5),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          safeAscii(item.key).toUpperCase(),
                          style: pw.TextStyle(
                            fontSize: 7,
                            fontWeight: pw.FontWeight.bold,
                            color: mutedText,
                            letterSpacing: 0.4,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          safeAscii(item.value),
                          style: pw.TextStyle(
                            fontSize: 11,
                            fontWeight: pw.FontWeight.bold,
                            color: navy,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            pw.SizedBox(height: 14),
          ],
          if (rows.isEmpty)
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(24),
              decoration: pw.BoxDecoration(
                color: zebraBg,
                border: pw.Border.all(color: borderCol),
                borderRadius: pw.BorderRadius.circular(5),
              ),
              child: pw.Center(
                child: pw.Text(
                  'No records found for the selected report and period.',
                  style: const pw.TextStyle(fontSize: 10, color: mutedText),
                ),
              ),
            )
          else
            pw.TableHelper.fromTextArray(
              headers: headers.map(safeAscii).toList(),
              data: [for (final r in rows) r.map(safeAscii).toList()],
              border: pw.TableBorder.all(color: borderCol, width: 0.5),
              headerStyle: pw.TextStyle(
                color: PdfColors.white,
                fontWeight: pw.FontWeight.bold,
                fontSize: 8.5,
              ),
              headerDecoration: const pw.BoxDecoration(color: navy),
              oddRowDecoration: const pw.BoxDecoration(color: zebraBg),
              cellStyle: const pw.TextStyle(fontSize: 8.2),
              cellAlignments: cellAlignments,
              headerAlignments: cellAlignments,
              cellPadding: const pw.EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 5,
              ),
            ),
        ],
      ),
    );
    return doc.save();
  }

  pw.Widget _totalRow(String label, String value, {bool bold = false}) {
    final style = pw.TextStyle(
      fontSize: bold ? 11 : 9.5,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(label, style: style),
          pw.Text(value, style: style),
        ],
      ),
    );
  }

  Future<void> printPdf(Uint8List bytes, {required String name}) async {
    await Printing.layoutPdf(name: name, onLayout: (_) async => bytes);
  }

  Future<String> savePdfToDocuments(
    Uint8List bytes, {
    required String fileName,
  }) async {
    final dir = await getApplicationDocumentsDirectory();
    final outPath = p.join(dir.path, fileName);
    final file = File(outPath);
    await file.writeAsBytes(bytes, flush: true);
    return outPath;
  }

  /// Opens the platform's native share sheet (user chooses WhatsApp or any app).
  /// Never claims a message was automatically delivered.
  Future<void> sharePdf(
    Uint8List bytes, {
    required String fileName,
    String? subject,
  }) async {
    final tempDir = await getTemporaryDirectory();
    final tempPath = p.join(tempDir.path, fileName);
    final file = File(tempPath);
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(tempPath, mimeType: 'application/pdf')],
        subject: subject,
      ),
    );
  }
}
