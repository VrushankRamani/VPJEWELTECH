import 'package:flutter/foundation.dart';

import '../../../shared/models/precision_values.dart';

enum ReturnStatus {
  requested('requested', 'Requested'),
  received('received', 'Received'),
  underInspection('under_inspection', 'Under Inspection'),
  approved('approved', 'Approved'),
  partiallyApproved('partially_approved', 'Partially Approved'),
  rejected('rejected', 'Rejected'),
  completed('completed', 'Completed');

  const ReturnStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static ReturnStatus fromDbValue(String? value) {
    return ReturnStatus.values.firstWhere(
      (s) => s.dbValue == value,
      orElse: () => ReturnStatus.requested,
    );
  }
}

enum ReturnOutcome {
  pending('pending', 'Pending Inspection'),
  restock('restock', 'Restock as Finished Goods'),
  repair('repair', 'Send for Repair'),
  rework('rework', 'Send for Rework / Manufacturing'),
  scrap('scrap', 'Move to Recoverable Scrap'),
  reject('reject', 'Reject (No Stock Added)'),
  replace('replace', 'Replace Product'),
  creditOnly('credit_only', 'Financial Credit Only');

  const ReturnOutcome(this.dbValue, this.label);
  final String dbValue;
  final String label;

  /// Only confirmed `restock` and `scrap` decisions create stock movements.
  bool get addsStock =>
      this == ReturnOutcome.restock || this == ReturnOutcome.scrap;

  static ReturnOutcome fromDbValue(String? value) {
    return ReturnOutcome.values.firstWhere(
      (o) => o.dbValue == value,
      orElse: () => ReturnOutcome.pending,
    );
  }
}

@immutable
final class ReturnableInvoiceLine {
  const ReturnableInvoiceLine({
    required this.invoiceItemId,
    required this.productId,
    required this.productName,
    required this.sku,
    required this.billedQty,
    required this.returnedQty,
    required this.billedWeightMg,
    required this.returnedWeightMg,
    this.touchX100,
  });

  final String invoiceItemId;
  final String productId;
  final String productName;
  final String sku;
  final int billedQty;
  final int returnedQty;
  final int billedWeightMg;
  final int returnedWeightMg;
  final int? touchX100;

  int get remainingQty => billedQty - returnedQty;
  int get remainingWeightMg => billedWeightMg - returnedWeightMg;
  bool get canReturn => remainingQty > 0 || remainingWeightMg > 0;
}

@immutable
final class SalesReturnItemRecord {
  const SalesReturnItemRecord({
    required this.id,
    required this.returnId,
    required this.invoiceItemId,
    required this.productId,
    required this.productName,
    required this.sku,
    required this.returnedQty,
    required this.returnedGrossWeightMg,
    this.touchX100,
    required this.outcome,
    this.inspectedQty,
    this.inspectedGrossWeightMg,
    this.inspectedTouchX100,
    this.inspectionNotes,
    this.decisionReason,
    this.stockMovementId,
    this.inspectedAt,
  });

  final String id;
  final String returnId;
  final String invoiceItemId;
  final String productId;
  final String productName;
  final String sku;
  final int returnedQty;
  final int returnedGrossWeightMg;
  final int? touchX100;
  final ReturnOutcome outcome;
  final int? inspectedQty;
  final int? inspectedGrossWeightMg;
  final int? inspectedTouchX100;
  final String? inspectionNotes;
  final String? decisionReason;
  final String? stockMovementId;
  final String? inspectedAt;

  WeightMg get returnedWeight => WeightMg(returnedGrossWeightMg);

  factory SalesReturnItemRecord.fromMap(Map<String, Object?> map) {
    return SalesReturnItemRecord(
      id: map['id']! as String,
      returnId: map['return_id']! as String,
      invoiceItemId: map['invoice_item_id']! as String,
      productId: map['product_id']! as String,
      productName: map['product_name_snapshot']! as String,
      sku: map['sku_snapshot']! as String,
      returnedQty: (map['returned_qty'] as int?) ?? 0,
      returnedGrossWeightMg: (map['returned_gross_weight_mg'] as int?) ?? 0,
      touchX100: map['touch_x100'] as int?,
      outcome: ReturnOutcome.fromDbValue(map['outcome'] as String?),
      inspectedQty: map['inspected_qty'] as int?,
      inspectedGrossWeightMg: map['inspected_gross_weight_mg'] as int?,
      inspectedTouchX100: map['inspected_touch_x100'] as int?,
      inspectionNotes: map['inspection_notes'] as String?,
      decisionReason: map['decision_reason'] as String?,
      stockMovementId: map['stock_movement_id'] as String?,
      inspectedAt: map['inspected_at'] as String?,
    );
  }
}

@immutable
final class SalesReturnRecord {
  const SalesReturnRecord({
    required this.id,
    required this.businessId,
    required this.returnNumber,
    required this.invoiceId,
    this.invoiceNumber = '',
    required this.customerId,
    this.customerName = '',
    required this.returnDate,
    required this.customerReason,
    this.internalNotes,
    required this.status,
    this.items = const [],
  });

  final String id;
  final String businessId;
  final String returnNumber;
  final String invoiceId;
  final String invoiceNumber;
  final String customerId;
  final String customerName;
  final String returnDate;
  final String customerReason;
  final String? internalNotes;
  final ReturnStatus status;
  final List<SalesReturnItemRecord> items;

  factory SalesReturnRecord.fromMap(
    Map<String, Object?> map, {
    List<SalesReturnItemRecord> items = const [],
  }) {
    return SalesReturnRecord(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      returnNumber: map['return_number']! as String,
      invoiceId: map['invoice_id']! as String,
      invoiceNumber: map['invoice_number'] as String? ?? '',
      customerId: map['customer_id']! as String,
      customerName: map['customer_name'] as String? ?? '',
      returnDate: map['return_date']! as String,
      customerReason: map['customer_reason']! as String,
      internalNotes: map['internal_notes'] as String?,
      status: ReturnStatus.fromDbValue(map['status'] as String?),
      items: items,
    );
  }
}

@immutable
final class CreateReturnLineInput {
  const CreateReturnLineInput({
    required this.invoiceItemId,
    required this.returnedQty,
    required this.returnedGrossWeightMg,
    this.touchX100,
  });

  final String invoiceItemId;
  final int returnedQty;
  final int returnedGrossWeightMg;
  final int? touchX100;
}

@immutable
final class CreateReturnInput {
  const CreateReturnInput({
    required this.invoiceId,
    required this.returnDate,
    required this.customerReason,
    this.internalNotes,
    required this.lines,
  });

  final String invoiceId;
  final DateTime returnDate;
  final String customerReason;
  final String? internalNotes;
  final List<CreateReturnLineInput> lines;
}

@immutable
final class InspectReturnItemInput {
  const InspectReturnItemInput({
    required this.returnItemId,
    required this.outcome,
    required this.inspectedQty,
    required this.inspectedGrossWeightMg,
    this.inspectedTouchX100,
    required this.decisionReason,
    this.inspectionNotes,
  });

  final String returnItemId;
  final ReturnOutcome outcome;
  final int inspectedQty;
  final int inspectedGrossWeightMg;
  final int? inspectedTouchX100;
  final String decisionReason;
  final String? inspectionNotes;
}
