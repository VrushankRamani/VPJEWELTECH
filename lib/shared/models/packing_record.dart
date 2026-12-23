import 'sync_status.dart';

enum PackingStatus {
  ready('ready', 'Ready'),
  packed('packed', 'Packed');

  const PackingStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static PackingStatus fromDb(String? raw) =>
      raw == 'packed' ? PackingStatus.packed : PackingStatus.ready;
}

/// Simple packing/readiness record only. No transporter, LR, courier, GPS,
/// route, or delivery-tracking fields.
class PackingRecord {
  const PackingRecord({
    required this.id,
    required this.businessId,
    required this.orderId,
    this.orderNumber,
    this.orderItemId,
    required this.packedDate,
    this.packedQuantity = 0,
    this.packedWeightMg = 0,
    this.packetCount,
    this.status = PackingStatus.ready,
    this.notes,
    this.packedBy,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String orderId;
  final String? orderNumber;
  final String? orderItemId;
  final String packedDate;
  final int packedQuantity;
  final int packedWeightMg;
  final int? packetCount;
  final PackingStatus status;
  final String? notes;
  final String? packedBy;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'order_id': orderId,
    'order_item_id': orderItemId,
    'packed_date': packedDate,
    'packed_quantity': packedQuantity,
    'packed_weight_mg': packedWeightMg,
    'packet_count': packetCount,
    'status': status.dbValue,
    'notes': notes,
    'packed_by': packedBy,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory PackingRecord.fromMap(
    Map<String, Object?> map, {
    String? orderNumber,
  }) => PackingRecord(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    orderId: map['order_id']! as String,
    orderNumber: orderNumber ?? (map['order_number'] as String?),
    orderItemId: map['order_item_id'] as String?,
    packedDate: map['packed_date']! as String,
    packedQuantity: map['packed_quantity'] as int? ?? 0,
    packedWeightMg: map['packed_weight_mg'] as int? ?? 0,
    packetCount: map['packet_count'] as int?,
    status: PackingStatus.fromDb(map['status'] as String?),
    notes: map['notes'] as String?,
    packedBy: map['packed_by'] as String?,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}
