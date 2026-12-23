import 'package:rational/rational.dart';

import '../../../core/utils/precision.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/invoice.dart';
import '../../../shared/models/product.dart';

class CalculatedInvoiceLine {
  const CalculatedInvoiceLine({
    required this.fineWeightMg,
    required this.metalValuePaise,
    required this.makingChargePaise,
    required this.wastageChargePaise,
    required this.otherChargePaise,
    required this.discountPaise,
    required this.taxableValuePaise,
    required this.gstPaise,
    required this.lineTotalPaise,
  });

  final int fineWeightMg;
  final int metalValuePaise;
  final int makingChargePaise;
  final int wastageChargePaise;
  final int otherChargePaise;
  final int discountPaise;
  final int taxableValuePaise;
  final int gstPaise;
  final int lineTotalPaise;
}

class CalculatedInvoiceTotals {
  const CalculatedInvoiceTotals({
    required this.metalTotalPaise,
    required this.makingTotalPaise,
    required this.wastageOtherTotalPaise,
    required this.subtotalPaise,
    required this.discountPaise,
    required this.taxableValuePaise,
    required this.cgstPaise,
    required this.sgstPaise,
    required this.igstPaise,
    required this.roundOffPaise,
    required this.totalPaise,
  });

  final int metalTotalPaise;
  final int makingTotalPaise;
  final int wastageOtherTotalPaise;
  final int subtotalPaise;
  final int discountPaise;
  final int taxableValuePaise;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
  final int roundOffPaise;
  final int totalPaise;
}

/// Grouped HSN/SAC & GST-rate summary row for tax transparency on invoices.
class GstSummaryRow {
  const GstSummaryRow({
    required this.hsnCode,
    required this.gstBps,
    required this.taxableValuePaise,
    required this.cgstPaise,
    required this.sgstPaise,
    required this.igstPaise,
    required this.totalGstPaise,
  });

  final String hsnCode;
  final int gstBps;
  final int taxableValuePaise;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
  final int totalGstPaise;
}

/// Pure exact-precision invoice calculator using integer scaled units and
/// [Rational]/[RoundingHelper] (zero floating point).
class InvoiceCalculator {
  InvoiceCalculator._();

  static CalculatedInvoiceLine calculateLine({
    int quantity = 1,
    required int grossWeightMg,
    int? touchScaled,
    WeightBasis weightBasis = WeightBasis.fine,
    RateBasis rateBasis = RateBasis.perGram,
    required int appliedRateE4PerG,
    required int makingChargePaise,
    required int wastageChargePaise,
    required int otherChargePaise,
    required int discountPaise,
    required bool isGstInvoice,
    required int gstBps,
    RoundingPolicy policy = RoundingPolicy.halfUp,
  }) {
    final fineWeightMg = touchScaled == null
        ? 0
        : SilverCalculator.calculateFineWeight(
            grossWeight: Weight.fromMilligrams(grossWeightMg),
            touch: Touch.fromScaled(touchScaled),
            policy: policy,
          ).milligrams;

    final int metalValuePaise;
    if (appliedRateE4PerG == 0) {
      metalValuePaise = 0;
    } else if (rateBasis == RateBasis.perPiece) {
      // Rate per piece uses appliedRateE4PerG / 100 paise per piece * quantity.
      metalValuePaise = RoundingHelper.roundRationalToBigInt(
        Rational(
          BigInt.from(appliedRateE4PerG) * BigInt.from(quantity),
          BigInt.from(100),
        ),
        policy,
      ).toInt();
    } else {
      final useFine = weightBasis == WeightBasis.fine && touchScaled != null;
      final billableWeightMg = useFine ? fineWeightMg : grossWeightMg;
      metalValuePaise = SilverCalculator.calculateFineValue(
        fineWeight: Weight.fromMilligrams(billableWeightMg),
        ratePerGram: RatePerGram.fromE4(appliedRateE4PerG),
        policy: policy,
      ).paise;
    }

    final grossLine =
        metalValuePaise +
        makingChargePaise +
        wastageChargePaise +
        otherChargePaise;

    if (discountPaise < 0) {
      throw ArgumentError('Discount cannot be negative.');
    }
    if (discountPaise > grossLine) {
      throw ArgumentError(
        'Discount cannot exceed metal value and charges (negative taxable value rejected).',
      );
    }

    final taxable = grossLine - discountPaise;
    final effectiveGstBps = isGstInvoice ? gstBps : 0;

    final gstPaise = effectiveGstBps == 0
        ? 0
        : RoundingHelper.roundRationalToBigInt(
            Rational(
              BigInt.from(taxable) * BigInt.from(effectiveGstBps),
              BigInt.from(10000),
            ),
            policy,
          ).toInt();

    return CalculatedInvoiceLine(
      fineWeightMg: fineWeightMg,
      metalValuePaise: metalValuePaise,
      makingChargePaise: makingChargePaise,
      wastageChargePaise: wastageChargePaise,
      otherChargePaise: otherChargePaise,
      discountPaise: discountPaise,
      taxableValuePaise: taxable,
      gstPaise: gstPaise,
      lineTotalPaise: taxable + gstPaise,
    );
  }

  /// Computes invoice totals, splitting odd-paisa intra-state GST cleanly
  /// (`cgst = totalGst ~/ 2`, `sgst = totalGst - cgst`) so ₹0.01 is never lost.
  static CalculatedInvoiceTotals calculateTotals({
    required List<CalculatedInvoiceLine> lines,
    required int totalDiscountPaise,
    required InvoiceGstMode gstMode,
    int roundOffPaise = 0,
  }) {
    final metalTotal = lines.fold<int>(0, (s, l) => s + l.metalValuePaise);
    final makingTotal = lines.fold<int>(0, (s, l) => s + l.makingChargePaise);
    final wastageOtherTotal = lines.fold<int>(
      0,
      (s, l) => s + l.wastageChargePaise + l.otherChargePaise,
    );
    final rawTaxable = lines.fold<int>(0, (s, l) => s + l.taxableValuePaise);
    final totalGst = lines.fold<int>(0, (s, l) => s + l.gstPaise);

    int cgst = 0;
    int sgst = 0;
    int igst = 0;
    if (gstMode == InvoiceGstMode.intraState) {
      cgst = totalGst ~/ 2;
      sgst = totalGst - cgst; // Preserves odd paisa accurately!
    } else if (gstMode == InvoiceGstMode.interState) {
      igst = totalGst;
    }

    final rawTotal = rawTaxable + cgst + sgst + igst;
    final finalTotal = (rawTotal + roundOffPaise) < 0
        ? 0
        : rawTotal + roundOffPaise;

    return CalculatedInvoiceTotals(
      metalTotalPaise: metalTotal,
      makingTotalPaise: makingTotal,
      wastageOtherTotalPaise: wastageOtherTotal,
      subtotalPaise: rawTaxable + totalDiscountPaise,
      discountPaise: totalDiscountPaise,
      taxableValuePaise: rawTaxable,
      cgstPaise: cgst,
      sgstPaise: sgst,
      igstPaise: igst,
      roundOffPaise: roundOffPaise,
      totalPaise: finalTotal,
    );
  }

  /// Groups invoice rows by `(hsn_code or '-', gst_bps)` for the HSN/Rate-wise
  /// GST summary box on branded invoice PDFs and detailed previews.
  static List<GstSummaryRow> summarizeGstByHsnAndRate({
    required List<InvoiceItem> items,
    required InvoiceGstMode gstMode,
  }) {
    final buckets = <String, ({String hsn, int bps, int taxable, int gst})>{};
    for (final item in items) {
      final hsn = (item.hsnCode?.trim().isNotEmpty ?? false)
          ? item.hsnCode!.trim()
          : '-';
      final key = '$hsn|${item.gstBps}';
      final prev = buckets[key];
      if (prev == null) {
        buckets[key] = (
          hsn: hsn,
          bps: item.gstBps,
          taxable: item.taxableValuePaise,
          gst: item.gstPaise,
        );
      } else {
        buckets[key] = (
          hsn: hsn,
          bps: item.gstBps,
          taxable: prev.taxable + item.taxableValuePaise,
          gst: prev.gst + item.gstPaise,
        );
      }
    }

    final entries = buckets.values.toList()
      ..sort((a, b) {
        final cmpHsn = a.hsn.compareTo(b.hsn);
        return cmpHsn != 0 ? cmpHsn : a.bps.compareTo(b.bps);
      });

    return [
      for (final e in entries)
        GstSummaryRow(
          hsnCode: e.hsn,
          gstBps: e.bps,
          taxableValuePaise: e.taxable,
          cgstPaise: gstMode == InvoiceGstMode.intraState ? e.gst ~/ 2 : 0,
          sgstPaise: gstMode == InvoiceGstMode.intraState
              ? e.gst - (e.gst ~/ 2)
              : 0,
          igstPaise: gstMode == InvoiceGstMode.interState ? e.gst : 0,
          totalGstPaise: e.gst,
        ),
    ];
  }
}
