import 'package:flutter/foundation.dart';

import '../../../shared/models/precision_values.dart';
import '../../../shared/models/sync_status.dart';
import '../../products/domain/product_models.dart';

/// Phase 3 order lifecycle statuses only.
/// Manufacturing, packing, and billing statuses belong to later phases.
enum OrderStatus {
  draft('draft', 'Draft'),
  confirmed('confirmed', 'Confirmed'),
  cancelled('cancelled', 'Cancelled');

  const OrderStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static OrderStatus fromDbValue(String? value) {
    return OrderStatus.values.firstWhere(
      (s) => s.dbValue == value,
      orElse: () => OrderStatus.draft,
    );
  }
}

enum OrderRatePolicy {
  atOrderConfirmation('at_order_confirmation', 'Lock at Order Confirmation'),
  manualLock('manual_lock', 'Manual Rate Override / Lock'),
  atBilling('at_billing', 'Rate at Final Billing');

  const OrderRatePolicy(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static OrderRatePolicy fromDbValue(String? value) {
    return OrderRatePolicy.values.firstWhere(
      (p) => p.dbValue == value,
      orElse: () => OrderRatePolicy.atOrderConfirmation,
    );
  }
}

enum OrderStatusFilter {
  all('All'),
  draft('Draft'),
  confirmed('Confirmed'),
  cancelled('Cancelled');

  const OrderStatusFilter(this.label);
  final String label;
}

enum OrderSortOption {
  dateDesc('Newest First'),
  dateAsc('Oldest First'),
  valueHigh('Highest Value'),
  valueLow('Lowest Value');

  const OrderSortOption(this.label);
  final String label;
}

@immutable
final class OrderLineItem {
  const OrderLineItem({
    required this.id,
    required this.businessId,
    required this.orderId,
    required this.productId,
    required this.productNameSnapshot,
    required this.skuSnapshot,
    required this.categoryNameSnapshot,
    required this.quantity,
    required this.grossWeightMg,
    this.touchX100,
    this.fineWeightMg,
    required this.pricingBasis,
    required this.appliedRateMicroInrPerG,
    this.unitPricePaise,
    required this.lineTotalPaise,
    this.notes,
  });

  final String id;
  final String businessId;
  final String orderId;
  final String productId;
  final String productNameSnapshot;
  final String skuSnapshot;
  final String categoryNameSnapshot;
  final int quantity;
  final int grossWeightMg;
  final int? touchX100;
  final int? fineWeightMg;
  final ProductRateBasis pricingBasis;
  final int appliedRateMicroInrPerG;
  final int? unitPricePaise;
  final int lineTotalPaise;
  final String? notes;

  MoneyPaise get lineTotal => MoneyPaise(lineTotalPaise);
  WeightMg get grossWeight => WeightMg(grossWeightMg);

  factory OrderLineItem.fromMap(Map<String, Object?> map) {
    return OrderLineItem(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      orderId: map['order_id']! as String,
      productId: map['product_id']! as String,
      productNameSnapshot: map['product_name_snapshot']! as String,
      skuSnapshot: map['sku_snapshot']! as String,
      categoryNameSnapshot: map['category_name_snapshot']! as String,
      quantity: map['quantity'] as int? ?? 0,
      grossWeightMg: map['gross_weight_mg'] as int? ?? 0,
      touchX100: map['touch_x100'] as int?,
      fineWeightMg: map['fine_weight_mg'] as int?,
      pricingBasis: ProductRateBasis.fromDbValue(
        map['pricing_basis'] as String?,
      ),
      appliedRateMicroInrPerG: map['applied_rate_micro_inr_per_g'] as int? ?? 0,
      unitPricePaise: map['unit_price_paise'] as int?,
      lineTotalPaise: map['line_total_paise'] as int? ?? 0,
      notes: map['notes'] as String?,
    );
  }
}

@immutable
final class OrderStatusChange {
  const OrderStatusChange({
    required this.id,
    required this.orderId,
    this.fromStatus,
    required this.toStatus,
    this.reason,
    this.changedBy,
    this.deviceId,
    required this.changedAt,
  });

  final String id;
  final String orderId;
  final String? fromStatus;
  final OrderStatus toStatus;
  final String? reason;
  final String? changedBy;
  final String? deviceId;
  final String changedAt;

  factory OrderStatusChange.fromMap(Map<String, Object?> map) {
    return OrderStatusChange(
      id: map['id']! as String,
      orderId: map['order_id']! as String,
      fromStatus: map['from_status'] as String?,
      toStatus: OrderStatus.fromDbValue(map['to_status'] as String?),
      reason: map['reason'] as String?,
      changedBy: map['changed_by'] as String?,
      deviceId: map['device_id'] as String?,
      changedAt: map['changed_at']! as String,
    );
  }
}

@immutable
final class WholesaleOrder {
  const WholesaleOrder({
    required this.id,
    required this.businessId,
    required this.orderNumber,
    required this.customerId,
    required this.customerName,
    required this.customerSnapshotJson,
    required this.orderDate,
    this.expectedCompletionDate,
    required this.status,
    required this.ratePolicy,
    this.silverRateId,
    this.rateLockId,
    this.lockNumber,
    this.appliedBaseRatePaisePerKg,
    this.appliedMarkupPctX10000,
    this.appliedSellingRatePaisePerKg,
    this.appliedSellingRateMicroInrPerG,
    this.appliedFineRateMicroInrPerG,
    this.rateSource,
    this.rateEffectiveAt,
    this.rateLockedAt,
    required this.roundingMode,
    this.isManualRateOverride = false,
    this.rateOverrideReason,
    required this.totalQuantity,
    required this.totalWeightMg,
    required this.subtotalPaise,
    required this.orderTotalPaise,
    this.customerInstructions,
    this.internalNotes,
    this.confirmedAt,
    this.confirmedBy,
    this.cancelledAt,
    this.cancelledBy,
    this.cancellationReason,
    required this.createdAt,
    required this.updatedAt,
    this.syncStatus = SyncStatus.pending,
    this.items = const [],
    this.statusHistory = const [],
  });

  final String id;
  final String businessId;
  final String orderNumber;
  final String customerId;
  final String customerName;
  final String customerSnapshotJson;
  final String orderDate;
  final String? expectedCompletionDate;
  final OrderStatus status;
  final OrderRatePolicy ratePolicy;
  final String? silverRateId;
  final String? rateLockId;
  final String? lockNumber;
  final int? appliedBaseRatePaisePerKg;
  final int? appliedMarkupPctX10000;
  final int? appliedSellingRatePaisePerKg;
  final int? appliedSellingRateMicroInrPerG;
  final int? appliedFineRateMicroInrPerG;
  final String? rateSource;
  final String? rateEffectiveAt;
  final String? rateLockedAt;
  final RoundingMode roundingMode;
  final bool isManualRateOverride;
  final String? rateOverrideReason;
  final int totalQuantity;
  final int totalWeightMg;
  final int subtotalPaise;
  final int orderTotalPaise;
  final String? customerInstructions;
  final String? internalNotes;
  final String? confirmedAt;
  final String? confirmedBy;
  final String? cancelledAt;
  final String? cancelledBy;
  final String? cancellationReason;
  final String createdAt;
  final String updatedAt;
  final SyncStatus syncStatus;
  final List<OrderLineItem> items;
  final List<OrderStatusChange> statusHistory;

  bool get isRateLocked => rateLockId != null && rateLockedAt != null;
  MoneyPaise get orderTotal => MoneyPaise(orderTotalPaise);
  WeightMg get totalWeight => WeightMg(totalWeightMg);

  factory WholesaleOrder.fromMap(
    Map<String, Object?> map, {
    String? customerName,
    String? lockNumber,
    List<OrderLineItem> items = const [],
    List<OrderStatusChange> statusHistory = const [],
  }) {
    return WholesaleOrder(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      orderNumber: map['order_number']! as String,
      customerId: map['customer_id']! as String,
      customerName: customerName ?? (map['customer_name'] as String? ?? ''),
      customerSnapshotJson: map['customer_snapshot_json']! as String,
      orderDate: map['order_date']! as String,
      expectedCompletionDate: map['expected_completion_date'] as String?,
      status: OrderStatus.fromDbValue(map['status'] as String?),
      ratePolicy: OrderRatePolicy.fromDbValue(map['rate_policy'] as String?),
      silverRateId: map['silver_rate_id'] as String?,
      rateLockId: map['rate_lock_id'] as String?,
      lockNumber: lockNumber ?? (map['lock_number'] as String?),
      appliedBaseRatePaisePerKg: map['applied_base_rate_paise_per_kg'] as int?,
      appliedMarkupPctX10000: map['applied_markup_pct_x10000'] as int?,
      appliedSellingRatePaisePerKg:
          map['applied_selling_rate_paise_per_kg'] as int?,
      appliedSellingRateMicroInrPerG:
          map['applied_selling_rate_micro_inr_per_g'] as int?,
      appliedFineRateMicroInrPerG:
          map['applied_fine_rate_micro_inr_per_g'] as int?,
      rateSource: map['rate_source'] as String?,
      rateEffectiveAt: map['rate_effective_at'] as String?,
      rateLockedAt: map['rate_locked_at'] as String?,
      roundingMode: RoundingMode.fromDbValue(map['rounding_mode'] as String?),
      isManualRateOverride: (map['is_manual_rate_override'] as int? ?? 0) == 1,
      rateOverrideReason: map['rate_override_reason'] as String?,
      totalQuantity: map['total_quantity'] as int? ?? 0,
      totalWeightMg: map['total_weight_mg'] as int? ?? 0,
      subtotalPaise: map['subtotal_paise'] as int? ?? 0,
      orderTotalPaise: map['order_total_paise'] as int? ?? 0,
      customerInstructions: map['customer_instructions'] as String?,
      internalNotes: map['internal_notes'] as String?,
      confirmedAt: map['confirmed_at'] as String?,
      confirmedBy: map['confirmed_by'] as String?,
      cancelledAt: map['cancelled_at'] as String?,
      cancelledBy: map['cancelled_by'] as String?,
      cancellationReason: map['cancellation_reason'] as String?,
      createdAt: map['created_at']! as String,
      updatedAt: map['updated_at']! as String,
      syncStatus: SyncStatus.fromDbValue(map['sync_status'] as String?),
      items: items,
      statusHistory: statusHistory,
    );
  }
}

@immutable
final class OrderLineInput {
  const OrderLineInput({
    required this.productId,
    required this.quantity,
    required this.grossWeightMg,
    this.touchX100,
    required this.pricingBasis,
    this.unitPricePaise,
    this.notes,
  });

  final String productId;
  final int quantity;
  final int grossWeightMg;
  final int? touchX100;
  final ProductRateBasis pricingBasis;
  final int? unitPricePaise;
  final String? notes;
}

@immutable
final class OrderInput {
  const OrderInput({
    required this.customerId,
    required this.orderDate,
    this.expectedCompletionDate,
    required this.ratePolicy,
    this.silverRateId,
    required this.baseRatePaisePerKg,
    required this.markupPctX10000,
    this.fineRateMicroInrPerG,
    required this.rateSource,
    required this.rateEffectiveAt,
    required this.roundingMode,
    this.isManualRateOverride = false,
    this.overrideSellingRatePaisePerKg,
    this.rateOverrideReason,
    this.customerInstructions,
    this.internalNotes,
    required this.items,
  });

  final String customerId;
  final DateTime orderDate;
  final DateTime? expectedCompletionDate;
  final OrderRatePolicy ratePolicy;
  final String? silverRateId;
  final int baseRatePaisePerKg;
  final int markupPctX10000;
  final int? fineRateMicroInrPerG;
  final String rateSource;
  final DateTime rateEffectiveAt;
  final RoundingMode roundingMode;
  final bool isManualRateOverride;
  final int? overrideSellingRatePaisePerKg;
  final String? rateOverrideReason;
  final String? customerInstructions;
  final String? internalNotes;
  final List<OrderLineInput> items;
}
