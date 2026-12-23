import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../shared/models/precision_values.dart';
import '../domain/billing_models.dart';

/// Generates luxury GST & Non-GST wholesale invoice PDFs strictly from the
/// immutable invoice snapshot (never reads live master/settings tables).
abstract final class InvoicePdfService {
  static const _navy = PdfColor.fromInt(0xFF162332);
  static const _gold = PdfColor.fromInt(0xFFB89352);
  static const _muted = PdfColor.fromInt(0xFF5A6572);
  static const _border = PdfColor.fromInt(0xFFE0D9CC);
  static const _ivory = PdfColor.fromInt(0xFFF8F6F1);

  /// Formats integer paise as PDF-safe INR string (`Rs. 1,35,975.00`).
  /// Standard built-in Helvetica lacks the Unicode `₹` glyph, so `Rs.` prevents
  /// missing-box glyphs offline on both Windows and Android.
  static String _rs(int paise) {
    return 'Rs. ${MoneyPaise(paise).formatInr(includeSymbol: false)}';
  }

  static Future<Uint8List> buildInvoicePdf(InvoiceRecord invoice) async {
    final doc = pw.Document();

    // Parse frozen snapshot JSON when available (guarantees historical accuracy).
    Map<String, dynamic>? snap;
    if (invoice.documentSnapshotJson != null &&
        invoice.documentSnapshotJson!.isNotEmpty) {
      snap = jsonDecode(invoice.documentSnapshotJson!) as Map<String, dynamic>;
    }

    final isGst =
        (snap?['invoice_type'] as String? ?? invoice.invoiceType.dbValue) ==
        'gst';
    final taxMode = snap?['tax_mode'] as String? ?? invoice.taxMode.dbValue;
    final invNumber =
        snap?['invoice_number'] as String? ?? invoice.invoiceNumber;
    final invDate = (snap?['invoice_date'] as String? ?? invoice.invoiceDate)
        .substring(0, 10);
    final dueDate = (snap?['due_date'] as String? ?? invoice.dueDate).substring(
      0,
      10,
    );
    final bizName =
        snap?['business_name'] as String? ?? invoice.businessNameSnapshot;
    final bizGstin =
        snap?['business_gstin'] as String? ?? invoice.businessGstinSnapshot;
    final bizAddr =
        snap?['business_address'] as String? ?? invoice.businessAddressSnapshot;
    final custName =
        snap?['customer_name'] as String? ?? invoice.customerNameSnapshot;
    final custGstin =
        snap?['customer_gstin'] as String? ?? invoice.customerGstinSnapshot;
    final custAddr =
        snap?['customer_address'] as String? ?? invoice.customerAddressSnapshot;
    final placeOfSupply =
        snap?['place_of_supply'] as String? ?? invoice.placeOfSupply;
    final terms =
        snap?['terms_and_conditions'] as String? ?? invoice.termsAndConditions;

    final totalsMap = snap?['totals'] as Map<String, dynamic>?;
    final silverSub =
        totalsMap?['silver_subtotal_paise'] as int? ??
        invoice.silverSubtotalPaise;
    final makingTotal =
        totalsMap?['making_charges_total_paise'] as int? ??
        invoice.makingChargesTotalPaise;
    final wastageTotal =
        totalsMap?['wastage_total_paise'] as int? ?? invoice.wastageTotalPaise;
    final discountTotal =
        totalsMap?['discount_total_paise'] as int? ??
        invoice.discountTotalPaise;
    final taxableTotal =
        totalsMap?['taxable_total_paise'] as int? ?? invoice.taxableTotalPaise;
    final cgstTotal =
        totalsMap?['cgst_total_paise'] as int? ?? invoice.cgstTotalPaise;
    final sgstTotal =
        totalsMap?['sgst_total_paise'] as int? ?? invoice.sgstTotalPaise;
    final igstTotal =
        totalsMap?['igst_total_paise'] as int? ?? invoice.igstTotalPaise;
    final roundOff =
        totalsMap?['round_off_paise'] as int? ?? invoice.roundOffPaise;
    final grandTotal =
        totalsMap?['grand_total_paise'] as int? ?? invoice.grandTotalPaise;
    final amountWords =
        totalsMap?['amount_in_words'] as String? ?? invoice.amountInWords;

    final rawItems = snap?['items'] as List<dynamic>?;
    final items = rawItems != null
        ? rawItems
              .map(
                (e) => InvoiceItemRecord.fromMap(
                  Map<String, Object?>.from(e as Map),
                ),
              )
              .toList()
        : invoice.items;

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        footer: (context) => pw.Container(
          padding: const pw.EdgeInsets.only(top: 8),
          decoration: const pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: _border, width: 0.7)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                '$bizName  |  $invNumber  |  ${isGst ? 'GST Tax Invoice' : 'Non-GST Invoice'}',
                style: const pw.TextStyle(fontSize: 8, color: _muted),
              ),
              pw.Text(
                'Page ${context.pageNumber} of ${context.pagesCount}',
                style: const pw.TextStyle(fontSize: 8, color: _muted),
              ),
            ],
          ),
        ),
        build: (context) => [
          // Top Header Banner
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              color: _navy,
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        bizName,
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 18,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      if (bizAddr != null && bizAddr.isNotEmpty)
                        pw.Padding(
                          padding: const pw.EdgeInsets.only(top: 3),
                          child: pw.Text(
                            bizAddr,
                            style: const pw.TextStyle(
                              color: PdfColors.grey300,
                              fontSize: 9,
                            ),
                          ),
                        ),
                      if (isGst && bizGstin != null && bizGstin.isNotEmpty)
                        pw.Padding(
                          padding: const pw.EdgeInsets.only(top: 3),
                          child: pw.Text(
                            'GSTIN: $bizGstin',
                            style: pw.TextStyle(
                              color: _gold,
                              fontSize: 9,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: pw.BoxDecoration(
                        color: _gold,
                        borderRadius: pw.BorderRadius.circular(3),
                      ),
                      child: pw.Text(
                        isGst ? 'TAX INVOICE' : 'NON-GST INVOICE',
                        style: pw.TextStyle(
                          color: _navy,
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    pw.SizedBox(height: 6),
                    pw.Text(
                      invNumber,
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.Text(
                      'Date: $invDate  |  Due: $dueDate',
                      style: const pw.TextStyle(
                        color: PdfColors.grey300,
                        fontSize: 8.5,
                      ),
                    ),
                    if (invoice.status == InvoiceStatus.draft)
                      pw.Text(
                        'DRAFT PREVIEW',
                        style: pw.TextStyle(
                          color: PdfColors.amber200,
                          fontSize: 8,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),

          // Customer Box
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: _ivory,
              border: pw.Border.all(color: _border),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'BILL TO',
                        style: pw.TextStyle(
                          fontSize: 8,
                          fontWeight: pw.FontWeight.bold,
                          color: _gold,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        custName,
                        style: pw.TextStyle(
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                          color: _navy,
                        ),
                      ),
                      if (custAddr != null && custAddr.isNotEmpty)
                        pw.Text(
                          custAddr,
                          style: const pw.TextStyle(fontSize: 8.5),
                        ),
                      if (isGst && custGstin != null && custGstin.isNotEmpty)
                        pw.Text(
                          'GSTIN: $custGstin',
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    if (invoice.orderNumberSnapshot != null)
                      pw.Text(
                        'Order Ref: ${invoice.orderNumberSnapshot}',
                        style: const pw.TextStyle(fontSize: 8.5),
                      ),
                    if (isGst &&
                        placeOfSupply != null &&
                        placeOfSupply.isNotEmpty)
                      pw.Text(
                        'Place of Supply: $placeOfSupply',
                        style: const pw.TextStyle(fontSize: 8.5),
                      ),
                    pw.Text(
                      'Terms: ${invoice.paymentTermsDays} day(s)',
                      style: const pw.TextStyle(fontSize: 8.5),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),

          // Items Table
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(
              color: PdfColors.white,
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
            ),
            headerDecoration: const pw.BoxDecoration(color: _navy),
            cellStyle: const pw.TextStyle(fontSize: 8),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 5,
              vertical: 5,
            ),
            border: pw.TableBorder.all(color: _border, width: 0.5),
            headers: [
              '#',
              'Product / SKU',
              if (isGst) 'HSN',
              'Qty',
              'Gross Wt',
              'Touch',
              'Fine Wt',
              'Taxable / Net',
              if (isGst) 'GST',
              'Total',
            ],
            data: [
              for (var i = 0; i < items.length; i++)
                [
                  '${i + 1}',
                  '${items[i].productName}\n(${items[i].sku})',
                  if (isGst) items[i].hsnCode ?? '-',
                  '${items[i].quantity}',
                  items[i].grossWeight.formatGrams(trimTrailingZeros: true),
                  items[i].touchX100 == null
                      ? '-'
                      : TouchX100(items[i].touchX100!).format(),
                  WeightMg(
                    items[i].fineWeightMg,
                  ).formatGrams(trimTrailingZeros: true),
                  _rs(items[i].taxableValuePaise),
                  if (isGst)
                    _rs(
                      items[i].cgstPaise +
                          items[i].sgstPaise +
                          items[i].igstPaise,
                    ),
                  _rs(items[i].lineTotalPaise),
                ],
            ],
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Fine weight calculation: Fine Wt = Gross Wt x Touch / 1000 (no separate stone/net tare deduction configured).',
            style: const pw.TextStyle(fontSize: 7.5, color: _muted),
          ),
          pw.SizedBox(height: 10),

          // Totals Box
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 3,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'AMOUNT IN WORDS',
                      style: pw.TextStyle(
                        fontSize: 8,
                        fontWeight: pw.FontWeight.bold,
                        color: _gold,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      amountWords,
                      style: pw.TextStyle(
                        fontSize: 9,
                        fontWeight: pw.FontWeight.bold,
                        color: _navy,
                      ),
                    ),
                    if (!isGst)
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(top: 6),
                        child: pw.Text(
                          'Note: This is a Non-GST Invoice. No GST has been charged.',
                          style: const pw.TextStyle(fontSize: 8, color: _muted),
                        ),
                      )
                    else
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(top: 6),
                        child: pw.Text(
                          'Note: GST rates and HSN codes are configurable; confirm applicability with a qualified CA before statutory filing.',
                          style: const pw.TextStyle(
                            fontSize: 7.5,
                            color: _muted,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              pw.SizedBox(width: 16),
              pw.Expanded(
                flex: 2,
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    color: _ivory,
                    border: pw.Border.all(color: _border),
                    borderRadius: pw.BorderRadius.circular(4),
                  ),
                  child: pw.Column(
                    children: [
                      _totRow('Silver Subtotal', _rs(silverSub)),
                      if (makingTotal > 0)
                        _totRow('Making Charges', _rs(makingTotal)),
                      if (wastageTotal > 0)
                        _totRow('Wastage', _rs(wastageTotal)),
                      if (discountTotal > 0)
                        _totRow('Discount', '- ${_rs(discountTotal)}'),
                      _totRow(
                        isGst ? 'Taxable Value' : 'Subtotal',
                        _rs(taxableTotal),
                      ),
                      if (isGst && taxMode == 'cgst_sgst') ...[
                        _totRow('CGST', _rs(cgstTotal)),
                        _totRow('SGST', _rs(sgstTotal)),
                      ],
                      if (isGst && taxMode == 'igst')
                        _totRow('IGST', _rs(igstTotal)),
                      if (roundOff != 0) _totRow('Round Off', _rs(roundOff)),
                      pw.Divider(color: _border, height: 10),
                      _totRow('GRAND TOTAL', _rs(grandTotal), bold: true),
                      if (invoice.paidAmountPaise > 0)
                        _totRow('Received', _rs(invoice.paidAmountPaise)),
                      if (invoice.creditNoteAmountPaise > 0)
                        _totRow(
                          'Credit Notes',
                          _rs(invoice.creditNoteAmountPaise),
                        ),
                      if (invoice.status != InvoiceStatus.draft &&
                          invoice.status != InvoiceStatus.cancelled)
                        _totRow(
                          'Balance Due',
                          _rs(invoice.balanceDuePaise),
                          bold: true,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 18),

          // Terms & Signature
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Expanded(
                flex: 3,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Terms & Conditions',
                      style: pw.TextStyle(
                        fontSize: 8.5,
                        fontWeight: pw.FontWeight.bold,
                        color: _navy,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      terms?.isNotEmpty == true
                          ? terms!
                          : 'Goods once sold will be adjusted as per business policy only.',
                      style: const pw.TextStyle(fontSize: 7.5, color: _muted),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(width: 24),
              pw.Expanded(
                flex: 2,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.SizedBox(height: 28),
                    pw.Container(
                      decoration: const pw.BoxDecoration(
                        border: pw.Border(top: pw.BorderSide(color: _navy)),
                      ),
                      padding: const pw.EdgeInsets.only(top: 4),
                      child: pw.Text(
                        'Authorized Signatory\nFor $bizName',
                        textAlign: pw.TextAlign.center,
                        style: const pw.TextStyle(fontSize: 8, color: _navy),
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

  static pw.Widget _totRow(String label, String value, {bool bold = false}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: bold ? 9.5 : 8,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: bold ? _navy : _muted,
            ),
          ),
          pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: bold ? 9.5 : 8,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: _navy,
            ),
          ),
        ],
      ),
    );
  }

  /// Opens the platform print preview dialog (Windows & Android).
  static Future<void> printInvoice(InvoiceRecord invoice) async {
    await Printing.layoutPdf(
      name: '${invoice.invoiceNumber}.pdf',
      onLayout: (_) => buildInvoicePdf(invoice),
    );
  }

  /// Opens the native share sheet with the generated PDF (Android & Windows).
  static Future<void> shareInvoicePdf(InvoiceRecord invoice) async {
    final bytes = await buildInvoicePdf(invoice);
    await Printing.sharePdf(
      bytes: bytes,
      filename: '${invoice.invoiceNumber}.pdf',
    );
  }
}
