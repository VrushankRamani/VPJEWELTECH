import '../../../shared/models/precision_values.dart';
import '../../products/domain/product_models.dart';
import 'order_models.dart';

/// Calculated values for a single order line item.
final class CalculatedOrderLine {
  const CalculatedOrderLine({
    required this.fineWeightMg,
    required this.appliedRateMicroInrPerG,
    required this.lineTotalPaise,
  });

  final int? fineWeightMg;
  final int appliedRateMicroInrPerG;
  final int lineTotalPaise;
}

/// Calculated totals for an entire wholesale order.
final class CalculatedOrderTotals {
  const CalculatedOrderTotals({
    required this.sellingRatePerKg,
    required this.sellingRatePerGram,
    required this.totalQuantity,
    required this.totalWeightMg,
    required this.subtotalPaise,
    required this.orderTotalPaise,
  });

  final RatePerKgPaise sellingRatePerKg;
  final RateMicroInrPerG sellingRatePerGram;
  final int totalQuantity;
  final int totalWeightMg;
  final int subtotalPaise;
  final int orderTotalPaise;
}

/// Simple, explainable fixed-precision order calculation helpers.
///
/// No floating-point (`double`) arithmetic is used anywhere in order totals.
/// GST invoicing is intentionally NOT calculated in Phase 3 (belongs to Phase 5).
abstract final class OrderCalculator {
  /// Determines the selling rate per kg used for an order:
  /// - If manual override is requested, returns the exact overridden rate.
  /// - Otherwise calculates `base_rate × (1 + markup / 100)`.
  static RatePerKgPaise resolveSellingRatePerKg({
    required int baseRatePaisePerKg,
    required int markupPctX10000,
    required RoundingMode rounding,
    bool isManualOverride = false,
    int? overrideSellingRatePaisePerKg,
  }) {
    if (isManualOverride) {
      if (overrideSellingRatePaisePerKg == null ||
          overrideSellingRatePaisePerKg <= 0) {
        throw ArgumentError('Enter a valid positive override rate.');
      }
      return RatePerKgPaise(overrideSellingRatePaisePerKg);
    }

    final base = RatePerKgPaise(baseRatePaisePerKg);
    final markup = PercentageX10000(markupPctX10000);
    return base.applyMarkup(markup, rounding: rounding);
  }

  /// Calculates one order line item based on its explicit pricing basis:
  /// - `per_piece` (when `unitPricePaise` is provided): `quantity × unitPrice`.
  /// - `per_gram` or `per_kg`: `grossWeight × sellingRatePerGram`.
  static CalculatedOrderLine calculateLine({
    required OrderLineInput line,
    required RateMicroInrPerG sellingRatePerGram,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (line.quantity < 0) {
      throw ArgumentError('Order line quantity cannot be negative.');
    }
    if (line.grossWeightMg < 0) {
      throw ArgumentError('Order line weight cannot be negative.');
    }

    int? fineWeightMg;
    if (line.touchX100 != null) {
      final touch = TouchX100(line.touchX100!);
      final fine = WeightMg(
        line.grossWeightMg,
      ).fineWeight(touch, rounding: rounding);
      fineWeightMg = fine.milligrams;
    }

    final int lineTotalPaise;
    if (line.pricingBasis == ProductRateBasis.perPiece &&
        line.unitPricePaise != null &&
        line.unitPricePaise! > 0) {
      // Pure integer multiplication: quantity * price_per_piece (paise)
      final total =
          BigInt.from(line.quantity) * BigInt.from(line.unitPricePaise!);
      lineTotalPaise = total.toInt();
    } else {
      // Weight-based calculation: gross weight * selling rate per gram
      final value = sellingRatePerGram.valueForWeight(
        WeightMg(line.grossWeightMg),
        rounding: rounding,
      );
      lineTotalPaise = value.paise;
    }

    return CalculatedOrderLine(
      fineWeightMg: fineWeightMg,
      appliedRateMicroInrPerG: sellingRatePerGram.microInrPerG,
      lineTotalPaise: lineTotalPaise,
    );
  }

  /// Sums line quantities, weights, and values into order totals.
  static CalculatedOrderTotals calculateTotals({
    required RatePerKgPaise sellingRatePerKg,
    required List<OrderLineInput> items,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    final sellingPerGram = sellingRatePerKg.toPerGram();
    var totalQty = 0;
    var totalWeightMg = 0;
    var subtotalPaise = 0;

    for (final item in items) {
      final line = calculateLine(
        line: item,
        sellingRatePerGram: sellingPerGram,
        rounding: rounding,
      );
      totalQty += item.quantity;
      totalWeightMg += item.grossWeightMg;
      subtotalPaise += line.lineTotalPaise;
    }

    // No GST is added in Phase 3 (GST invoicing arrives in Phase 5).
    return CalculatedOrderTotals(
      sellingRatePerKg: sellingRatePerKg,
      sellingRatePerGram: sellingPerGram,
      totalQuantity: totalQty,
      totalWeightMg: totalWeightMg,
      subtotalPaise: subtotalPaise,
      orderTotalPaise: subtotalPaise,
    );
  }
}
