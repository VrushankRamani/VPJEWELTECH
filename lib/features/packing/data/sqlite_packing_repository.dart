import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../shared/models/order.dart';
import '../../../shared/models/packing_record.dart';
import '../../../shared/models/sync_status.dart';

class RecordPackingInput {
  const RecordPackingInput({
    required this.businessId,
    required this.orderId,
    this.orderItemId,
    required this.packedDate,
    this.packedQuantity = 0,
    required this.packedWeightMg,
    this.packetCount,
    this.status = PackingStatus.packed,
    this.notes,
    this.packedBy,
  });

  final String businessId;
  final String orderId;
  final String? orderItemId;
  final String packedDate;
  final int packedQuantity;
  final int packedWeightMg;
  final int? packetCount;
  final PackingStatus status;
  final String? notes;
  final String? packedBy;
}

/// Simple readiness/packing repository (no transporter, LR, courier, GPS, or
/// delivery tracking).
class SqlitePackingRepository {
  SqlitePackingRepository({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
  });

  final AppDatabase _database;
  final IdGenerator _idGenerator;
  final AppClock _clock;
  final LocalMutationRecorder _mutationRecorder;

  Future<List<PackingRecord>> listPackingRecords({
    required String businessId,
    String? orderId,
  }) async {
    final whereParts = <String>['pr.business_id = ?'];
    final args = <Object?>[businessId];
    if (orderId != null && orderId.isNotEmpty) {
      whereParts.add('pr.order_id = ?');
      args.add(orderId);
    }

    final rows = await _database.raw.rawQuery('''
      SELECT pr.*, o.order_number
      FROM packing_records pr
      JOIN orders o ON o.id = pr.order_id AND o.business_id = pr.business_id
      WHERE ${whereParts.join(' AND ')}
      ORDER BY pr.packed_date DESC, pr.created_at DESC
    ''', args);

    return rows.map(PackingRecord.fromMap).toList();
  }

  Future<PackingRecord> recordPacking(
    RecordPackingInput input, {
    String? actorProfileId,
  }) async {
    if (input.packedQuantity < 0 || input.packedWeightMg < 0) {
      throw ArgumentError('Packed quantity and weight cannot be negative.');
    }
    if (input.packetCount != null && input.packetCount! < 0) {
      throw ArgumentError('Packet count cannot be negative.');
    }

    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final orderRows = await txn.query(
        'orders',
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, input.orderId],
        limit: 1,
      );
      if (orderRows.isEmpty) {
        throw StateError('Order not found in active business.');
      }
      final orderRow = orderRows.first;
      final record = PackingRecord(
        id: _idGenerator.newId(),
        businessId: input.businessId,
        orderId: input.orderId,
        orderNumber: orderRow['order_number'] as String?,
        orderItemId: input.orderItemId,
        packedDate: input.packedDate,
        packedQuantity: input.packedQuantity,
        packedWeightMg: input.packedWeightMg,
        packetCount: input.packetCount,
        status: input.status,
        notes: _nullIfEmpty(input.notes),
        packedBy: _nullIfEmpty(input.packedBy),
        createdAt: now,
        updatedAt: now,
        createdBy: actorProfileId,
        updatedBy: actorProfileId,
      );

      await txn.insert('packing_records', record.toMap());

      final nextOrderStatus = input.status == PackingStatus.packed
          ? OrderStatus.packed
          : OrderStatus.readyForPacking;
      final currentOrderStatus = OrderStatus.fromDb(
        orderRow['status'] as String?,
      );
      if (!currentOrderStatus.isClosed &&
          currentOrderStatus != nextOrderStatus) {
        await txn.update(
          'orders',
          {
            'status': nextOrderStatus.dbValue,
            'updated_at': now,
            'updated_by': actorProfileId,
            'sync_status': SyncStatus.pending.dbValue,
            'version': (orderRow['version'] as int? ?? 1) + 1,
          },
          where: 'business_id = ? AND id = ?',
          whereArgs: [input.businessId, input.orderId],
        );
      }

      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'packing_records',
        entityId: record.id,
        operation: 'insert',
        payload: record.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action: input.status == PackingStatus.packed
            ? 'order_packed'
            : 'order_marked_ready',
        entityType: 'packing_records',
        entityId: record.id,
        after: record.toMap(),
        deviceCode: deviceCode,
      );

      return record;
    });
  }

  Future<String?> _getDeviceCode(dynamic txn) async {
    final rows =
        await txn.query(
              'app_settings',
              columns: ['value'],
              where: 'key = ?',
              whereArgs: [AppSettingsKeys.deviceSeriesCode],
              limit: 1,
            )
            as List<Map<String, Object?>>;
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  String? _nullIfEmpty(String? raw) {
    final v = raw?.trim();
    return (v == null || v.isEmpty) ? null : v;
  }
}
