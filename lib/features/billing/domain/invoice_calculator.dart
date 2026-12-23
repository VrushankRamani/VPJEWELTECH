import '../../../shared/models/precision_values.dart';
import '../../products/domain/product_models.dart';
import 'billing_models.dart';

/// Calculated result for a single invoice line (exact integer paise / mg).
final class CalculatedInvoiceLine {
  const CalculatedInvoiceLine({
    required this.fineWeightMg,
    required this.silverValuePaise,
    required this.makingChargePaise,
    required this.wastageValuePaise,
    required this.discountPaise,
    required this.taxableValuePaise,
    required this.cgstPaise,
    required this.sgstPaise,
    required this.igstPaise,
    required this.lineTotalPaise,
  });

  final int fineWeightMg;
  final int silverValuePaise;
  final int makingChargePaise;
  final int wastageValuePaise;
  final int discountPaise;
  final int taxableValuePaise;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
  final int lineTotalPaise;
}

final class CalculatedInvoiceTotals {
  const CalculatedInvoiceTotals({
    required this.totalQuantity,
    required this.totalGrossWeightMg,
    required this.totalFineWeightMg,
    required this.silverSubtotalPaise,
    required this.makingChargesTotalPaise,
    required this.wastageTotalPaise,
    required this.discountTotalPaise,
    required this.taxableTotalPaise,
    required this.cgstTotalPaise,
    required this.sgstTotalPaise,
    required this.igstTotalPaise,
    required this.taxTotalPaise,
    required this.roundOffPaise,
    required this.grandTotalPaise,
  });

  final int totalQuantity;
  final int totalGrossWeightMg;
  final int totalFineWeightMg;
  final int silverSubtotalPaise;
  final int makingChargesTotalPaise;
  final int wastageTotalPaise;
  final int discountTotalPaise;
  final int taxableTotalPaise;
  final int cgstTotalPaise;
  final int sgstTotalPaise;
  final int igstTotalPaise;
  final int taxTotalPaise;
  final int roundOffPaise;
  final int grandTotalPaise;
}

/// Pure integer / BigInt invoice calculator — zero floating-point math.
abstract final class InvoiceCalculator {
  /// Calculates one invoice line from locked order rate + charges + tax.
  ///
  /// Scale reference:
  /// - `grossWeightMg`: `1 g = 1,000 mg`
  /// - `appliedRateMicroInrPerG`: `1 INR/g = 1,000,000`
  /// - `pct_x10000`: `1% = 10,000`, `100% = 1,000,000`
  static CalculatedInvoiceLine calculateLine({
    required int quantity,
    required int grossWeightMg,
    required int? touchX100,
    required ProductRateBasis pricingBasis,
    required int appliedRateMicroInrPerG,
    int? unitPricePaise,
    String makingChargeBasis = 'none',
    int makingChargeRatePaise = 0,
    int wastagePctX10000 = 0,
    int discountPaise = 0,
    required InvoiceType invoiceType,
    required TaxMode taxMode,
    int gstRatePctX10000 = 0,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (quantity < 0 || grossWeightMg < 0 || discountPaise < 0) {
      throw ArgumentError('Quantity, weight, and discount cannot be negative.');
    }

    final fineWeightMg = touchX100 == null
        ? 0
        : WeightMg(
            grossWeightMg,
          ).fineWeight(TouchX100(touchX100), rounding: rounding).milligrams;

    // 1. Silver value (depends on product pricing basis).
    final int silverValuePaise;
    switch (pricingBasis) {
      case ProductRateBasis.perGram:
      case ProductRateBasis.perKg:
        // (grossWeightMg / 1000 g) * (rateMicroInrPerG / 1,000,000 INR/g) * 100 paise/INR
        // = grossWeightMg * rateMicroInrPerG / 10,000,000
        silverValuePaise = roundDiv(
          BigInt.from(grossWeightMg) * BigInt.from(appliedRateMicroInrPerG),
          BigInt.from(10000000),
          rounding,
        ).toInt();
        break;
      case ProductRateBasis.perPiece:
        final piecePrice = unitPricePaise ?? 0;
        silverValuePaise = (BigInt.from(quantity) * BigInt.from(piecePrice))
            .toInt();
        break;
    }

    // 2. Making charges (configurable per line).
    final int makingChargePaise;
    switch (makingChargeBasis) {
      case 'per_gram':
        makingChargePaise = roundDiv(
          BigInt.from(grossWeightMg) * BigInt.from(makingChargeRatePaise),
          BigInt.from(1000),
          rounding,
        ).toInt();
        break;
      case 'per_kg':
        makingChargePaise = roundDiv(
          BigInt.from(grossWeightMg) * BigInt.from(makingChargeRatePaise),
          BigInt.from(1000000),
          rounding,
        ).toInt();
        break;
      case 'per_piece':
        makingChargePaise =
            (BigInt.from(quantity) * BigInt.from(makingChargeRatePaise))
                .toInt();
        break;
      case 'flat':
        makingChargePaise = makingChargeRatePaise;
        break;
      default:
        makingChargePaise = 0;
    }

    // 3. Wastage percentage on silver value.
    final wastageValuePaise = wastagePctX10000 <= 0
        ? 0
        : roundDiv(
            BigInt.from(silverValuePaise) * BigInt.from(wastagePctX10000),
            BigInt.from(PercentageX10000.hundredPct),
            rounding,
          ).toInt();

    // 4. Taxable value (silver + making + wastage - discount).
    final rawTaxable =
        silverValuePaise +
        makingChargePaise +
        wastageValuePaise -
        discountPaise;
    if (rawTaxable < 0) {
      throw ArgumentError('Discount cannot exceed line subtotal.');
    }

    // 5. GST split (ONLY when invoice is GST and taxMode != none).
    final tax = calculateTaxSplit(
      taxableAmountPaise: rawTaxable,
      invoiceType: invoiceType,
      taxMode: taxMode,
      gstRatePctX10000: gstRatePctX10000,
      rounding: rounding,
    );

    final lineTotalPaise =
        rawTaxable + tax.cgstPaise + tax.sgstPaise + tax.igstPaise;

    return CalculatedInvoiceLine(
      fineWeightMg: fineWeightMg,
      silverValuePaise: silverValuePaise,
      makingChargePaise: makingChargePaise,
      wastageValuePaise: wastageValuePaise,
      discountPaise: discountPaise,
      taxableValuePaise: rawTaxable,
      cgstPaise: tax.cgstPaise,
      sgstPaise: tax.sgstPaise,
      igstPaise: tax.igstPaise,
      lineTotalPaise: lineTotalPaise,
    );
  }

  /// Calculates CGST+SGST (split half/half cleanly) or IGST for a taxable value.
  ///
  /// For odd-paisa total tax under CGST+SGST, the remainder 1 paisa goes to SGST
  /// so `cgst + sgst == totalTax` always holds exactly.
  static ({int cgstPaise, int sgstPaise, int igstPaise}) calculateTaxSplit({
    required int taxableAmountPaise,
    required InvoiceType invoiceType,
    required TaxMode taxMode,
    required int gstRatePctX10000,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (invoiceType == InvoiceType.nonGst ||
        taxMode == TaxMode.none ||
        gstRatePctX10000 <= 0) {
      return (cgstPaise: 0, sgstPaise: 0, igstPaise: 0);
    }

    final totalTax = roundDiv(
      BigInt.from(taxableAmountPaise) * BigInt.from(gstRatePctX10000),
      BigInt.from(PercentageX10000.hundredPct),
      rounding,
    ).toInt();

    if (taxMode == TaxMode.igst) {
      return (cgstPaise: 0, sgstPaise: 0, igstPaise: totalTax);
    }

    final cgst = totalTax ~/ 2;
    final sgst = totalTax - cgst;
    return (cgstPaise: cgst, sgstPaise: sgst, igstPaise: 0);
  }

  /// Sums all invoice lines and applies optional nearest-rupee rounding.
  static CalculatedInvoiceTotals calculateTotals({
    required List<({int qty, int grossMg, CalculatedInvoiceLine calc})> lines,
    required String invoiceTotalRounding,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    var totalQty = 0;
    var totalGross = 0;
    var totalFine = 0;
    var silverSub = 0;
    var makingSub = 0;
    var wastageSub = 0;
    var discountSub = 0;
    var taxableSub = 0;
    var cgstSub = 0;
    var sgstSub = 0;
    var igstSub = 0;

    for (final l in lines) {
      totalQty += l.qty;
      totalGross += l.grossMg;
      totalFine += l.calc.fineWeightMg;
      silverSub += l.calc.silverValuePaise;
      makingSub += l.calc.makingChargePaise;
      wastageSub += l.calc.wastageValuePaise;
      discountSub += l.calc.discountPaise;
      taxableSub += l.calc.taxableValuePaise;
      cgstSub += l.calc.cgstPaise;
      sgstSub += l.calc.sgstPaise;
      igstSub += l.calc.igstPaise;
    }

    final taxTotal = cgstSub + sgstSub + igstSub;
    final rawGrand = taxableSub + taxTotal;

    var roundOff = 0;
    var grandTotal = rawGrand;
    if (invoiceTotalRounding == 'nearest_rupee') {
      final rounded = MoneyPaise(
        rawGrand,
      ).roundToNearestRupee(rounding: rounding);
      roundOff = rounded.adjustment.paise;
      grandTotal = rounded.rounded.paise;
    }

    return CalculatedInvoiceTotals(
      totalQuantity: totalQty,
      totalGrossWeightMg: totalGross,
      totalFineWeightMg: totalFine,
      silverSubtotalPaise: silverSub,
      makingChargesTotalPaise: makingSub,
      wastageTotalPaise: wastageSub,
      discountTotalPaise: discountSub,
      taxableTotalPaise: taxableSub,
      cgstTotalPaise: cgstSub,
      sgstTotalPaise: sgstSub,
      igstTotalPaise: igstSub,
      taxTotalPaise: taxTotal,
      roundOffPaise: roundOff,
      grandTotalPaise: grandTotal,
    );
  }
}
