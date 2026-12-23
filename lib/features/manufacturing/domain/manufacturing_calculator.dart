import '../../../shared/models/precision_values.dart';
import 'manufacturing_models.dart';

/// Calculated reconciliation totals for a manufacturing batch.
final class ReconciliationSummary {
  const ReconciliationSummary({
    required this.inputGrossMg,
    required this.inputFineMg,
    required this.finishedGrossMg,
    required this.finishedFineMg,
    required this.scrapGrossMg,
    required this.scrapFineMg,
    required this.processLossGrossMg,
    required this.processLossFineMg,
    required this.otherAdjustmentGrossMg,
    required this.otherAdjustmentFineMg,
    required this.unexplainedGrossDiffMg,
    required this.unexplainedFineDiffMg,
  });

  final int inputGrossMg;
  final int inputFineMg;
  final int finishedGrossMg;
  final int finishedFineMg;
  final int scrapGrossMg;
  final int scrapFineMg;
  final int processLossGrossMg;
  final int processLossFineMg;
  final int otherAdjustmentGrossMg;
  final int otherAdjustmentFineMg;
  final int unexplainedGrossDiffMg;
  final int unexplainedFineDiffMg;
}

/// Simple, explainable manufacturing weight & purity reconciliation helpers.
///
/// Key rule: Never add gross weight with fine weight, and NEVER silently turn
/// an unexplained difference into confirmed process loss.
abstract final class ManufacturingCalculator {
  /// Calculates fine silver weight in milligrams:
  /// `fine_weight_mg = gross_weight_mg × touch_x100 / 100000`.
  ///
  /// Example: `1,000 g` at `925` touch = `925 g` fine silver.
  static int fineWeightMg({
    required int grossWeightMg,
    required int touchX100,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (grossWeightMg < 0) {
      throw ArgumentError('Weight cannot be negative.');
    }
    final touch = TouchX100(touchX100);
    return WeightMg(
      grossWeightMg,
    ).fineWeight(touch, rounding: rounding).milligrams;
  }

  /// Calculates full gross-weight and fine-weight reconciliation separately.
  ///
  /// Critical example:
  /// - Input fine: `925.0 g` (`1,000 g × 925/1000`)
  /// - Finished fine: `921.5 g` (`970 g × 950/1000`)
  /// - Scrap fine: `2.7 g` (`3 g × 900/1000`)
  /// - Unexplained fine difference = `925.0 - 921.5 - 2.7 = 0.8 g`
  static ReconciliationSummary reconcile({
    required List<ProductionInputRecord> inputs,
    required List<ProductionOutputRecord> outputs,
    int processLossGrossMg = 0,
    int processLossFineMg = 0,
    int otherAdjustmentGrossMg = 0,
    int otherAdjustmentFineMg = 0,
  }) {
    var inputGross = 0;
    var inputFine = 0;
    for (final input in inputs) {
      inputGross += input.grossWeightMg;
      inputFine += input.fineWeightMg;
    }

    var finishedGross = 0;
    var finishedFine = 0;
    var scrapGross = 0;
    var scrapFine = 0;
    for (final output in outputs) {
      if (output.outputType == ProductionOutputType.finishedGoods) {
        finishedGross += output.grossWeightMg;
        finishedFine += output.fineWeightMg;
      } else {
        scrapGross += output.grossWeightMg;
        scrapFine += output.fineWeightMg;
      }
    }

    final unexplainedGross =
        inputGross -
        finishedGross -
        scrapGross -
        processLossGrossMg -
        otherAdjustmentGrossMg;
    final unexplainedFine =
        inputFine -
        finishedFine -
        scrapFine -
        processLossFineMg -
        otherAdjustmentFineMg;

    return ReconciliationSummary(
      inputGrossMg: inputGross,
      inputFineMg: inputFine,
      finishedGrossMg: finishedGross,
      finishedFineMg: finishedFine,
      scrapGrossMg: scrapGross,
      scrapFineMg: scrapFine,
      processLossGrossMg: processLossGrossMg,
      processLossFineMg: processLossFineMg,
      otherAdjustmentGrossMg: otherAdjustmentGrossMg,
      otherAdjustmentFineMg: otherAdjustmentFineMg,
      unexplainedGrossDiffMg: unexplainedGross,
      unexplainedFineDiffMg: unexplainedFine,
    );
  }
}
