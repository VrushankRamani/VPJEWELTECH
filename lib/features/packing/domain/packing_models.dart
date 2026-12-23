import 'package:flutter/foundation.dart';

import '../../../shared/models/precision_values.dart';

/// Internal packing status only (no courier, transporter, LR, or delivery tracking).
enum PackingStatus {
  pending('pending', 'Pending'),
  inProgress('in_progress', 'In Progress'),
  completed('completed', 'Completed');

  const PackingStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static PackingStatus fromDbValue(String? value) {
    return PackingStatus.values.firstWhere(
      (s) => s.dbValue == value,
      orElse: () => PackingStatus.pending,
    );
  }
}

/// Completed finished-goods output showing remaining unpacked quantity & weight.
@immutable
final class PackableOutputSummary {
  const PackableOutputSummary({
    required this.outputId,
    required this.batchId,
    required this.batchNumber,
    this.orderId,
    this.orderNumber,
    this.customerName,
    required this.productId,
    required this.productName,
    required this.manufacturedQty,
    required this.packedQty,
    required this.manufacturedWeightMg,
    required this.packedWeightMg,
  });

  final String outputId;
  final String batchId;
  final String batchNumber;
  final String? orderId;
  final String? orderNumber;
  final String? customerName;
  final String productId;
  final String productName;
  final int manufacturedQty;
  final int packedQty;
  final int manufacturedWeightMg;
  final int packedWeightMg;

  int get remainingQty => manufacturedQty - packedQty;
  int get remainingWeightMg => manufacturedWeightMg - packedWeightMg;
  bool get isFullyPacked => remainingQty <= 0 && remainingWeightMg <= 0;

  WeightMg get manufacturedWeight => WeightMg(manufacturedWeightMg);
  WeightMg get packedWeight => WeightMg(packedWeightMg);
  WeightMg get remainingWeight => WeightMg(remainingWeightMg);

  factory PackableOutputSummary.fromMap(Map<String, Object?> map) {
    return PackableOutputSummary(
      outputId: map['output_id']! as String,
      batchId: map['batch_id']! as String,
      batchNumber: map['batch_number']! as String,
      orderId: map['order_id'] as String?,
      orderNumber: map['order_number'] as String?,
      customerName: map['customer_name'] as String?,
      productId: map['product_id']! as String,
      productName: map['product_name']! as String,
      manufacturedQty: (map['manufactured_qty'] as int?) ?? 0,
      packedQty: (map['packed_qty'] as int?) ?? 0,
      manufacturedWeightMg: (map['manufactured_weight_mg'] as int?) ?? 0,
      packedWeightMg: (map['packed_weight_mg'] as int?) ?? 0,
    );
  }
}

@immutable
final class PackingRecord {
  const PackingRecord({
    required this.id,
    required this.businessId,
    required this.packingNumber,
    required this.batchId,
    required this.batchNumber,
    required this.productionOutputId,
    this.orderId,
    this.orderNumber,
    this.customerName,
    required this.productId,
    required this.productName,
    required this.packedDate,
    required this.packedQty,
    required this.packedGrossWeightMg,
    this.packetCount,
    required this.status,
    this.notes,
  });

  final String id;
  final String businessId;
  final String packingNumber;
  final String batchId;
  final String batchNumber;
  final String productionOutputId;
  final String? orderId;
  final String? orderNumber;
  final String? customerName;
  final String productId;
  final String productName;
  final String packedDate;
  final int packedQty;
  final int packedGrossWeightMg;
  final int? packetCount;
  final PackingStatus status;
  final String? notes;

  WeightMg get packedWeight => WeightMg(packedGrossWeightMg);

  factory PackingRecord.fromMap(Map<String, Object?> map) {
    return PackingRecord(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      packingNumber: map['packing_number']! as String,
      batchId: map['batch_id']! as String,
      batchNumber: map['batch_number'] as String? ?? '',
      productionOutputId: map['production_output_id']! as String,
      orderId: map['order_id'] as String?,
      orderNumber: map['order_number'] as String?,
      customerName: map['customer_name'] as String?,
      productId: map['product_id']! as String,
      productName: map['product_name'] as String? ?? '',
      packedDate: map['packed_date']! as String,
      packedQty: (map['packed_qty'] as int?) ?? 0,
      packedGrossWeightMg: (map['packed_gross_weight_mg'] as int?) ?? 0,
      packetCount: map['packet_count'] as int?,
      status: PackingStatus.fromDbValue(map['status'] as String?),
      notes: map['notes'] as String?,
    );
  }
}

@immutable
final class CreatePackingInput {
  const CreatePackingInput({
    required this.productionOutputId,
    required this.packedQty,
    required this.packedGrossWeightMg,
    this.packetCount,
    this.status = PackingStatus.completed,
    this.notes,
  });

  final String productionOutputId;
  final int packedQty;
  final int packedGrossWeightMg;
  final int? packetCount;
  final PackingStatus status;
  final String? notes;
}
