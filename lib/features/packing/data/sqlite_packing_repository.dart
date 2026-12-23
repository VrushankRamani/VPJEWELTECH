import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/repositories/sqlite_audit_repository.dart';
import '../../../core/sync/sync_outbox_helper.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/precision_values.dart';
import '../domain/packing_models.dart';
import '../domain/packing_repository.dart';

final class SqlitePackingRepository implements PackingRepository {
  SqlitePackingRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<List<PackableOutputSummary>> listPackableOutputs(
    String businessId,
  ) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        po.id AS output_id,
        pb.id AS batch_id,
        pb.batch_number AS batch_number,
        pb.order_id AS order_id,
        o.order_number AS order_number,
        c.name AS customer_name,
        po.product_id AS product_id,
        p.name AS product_name,
        po.quantity AS manufactured_qty,
        po.gross_weight_mg AS manufactured_weight_mg,
        COALESCE(SUM(pr.packed_qty), 0) AS packed_qty,
        COALESCE(SUM(pr.packed_gross_weight_mg), 0) AS packed_weight_mg
      FROM production_outputs po
      JOIN production_batches pb
        ON pb.business_id = po.business_id AND pb.id = po.batch_id
      JOIN products p
        ON p.business_id = po.business_id AND p.id = po.product_id
      LEFT JOIN orders o
        ON o.business_id = pb.business_id AND o.id = pb.order_id
      LEFT JOIN customers c
        ON c.business_id = o.business_id AND c.id = o.customer_id
      LEFT JOIN packing_records pr
        ON pr.business_id = po.business_id AND pr.production_output_id = po.id
      WHERE po.business_id = ?
        AND po.output_type = 'finished_goods'
        AND pb.status = 'completed'
      GROUP BY po.id
      ORDER BY pb.completed_at DESC, po.created_at DESC
      ''',
      [businessId],
    );

    return rows.map(PackableOutputSummary.fromMap).toList();
  }

  @override
  Future<List<PackingRecord>> listPackingRecords({
    required String businessId,
    String? batchId,
  }) async {
    final batchClause = batchId == null ? '' : 'AND pr.batch_id = ?';
    final args = <Object?>[businessId, ?batchId];

    final rows = await _db.rawQuery('''
      SELECT
        pr.*,
        pb.batch_number AS batch_number,
        o.order_number AS order_number,
        c.name AS customer_name,
        p.name AS product_name
      FROM packing_records pr
      JOIN production_batches pb
        ON pb.business_id = pr.business_id AND pb.id = pr.batch_id
      JOIN products p
        ON p.business_id = pr.business_id AND p.id = pr.product_id
      LEFT JOIN orders o
        ON o.business_id = pr.business_id AND o.id = pr.order_id
      LEFT JOIN customers c
        ON c.business_id = o.business_id AND c.id = o.customer_id
      WHERE pr.business_id = ?
        $batchClause
      ORDER BY pr.packed_date DESC, pr.created_at DESC
      ''', args);

    return rows.map(PackingRecord.fromMap).toList();
  }

  @override
  Future<PackingRecord> createPackingRecord({
    required String businessId,
    required CreatePackingInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (input.packedQty <= 0 && input.packedGrossWeightMg <= 0) {
      throw ArgumentError(
        'Enter a packed quantity or weight greater than zero.',
      );
    }
    if (input.packedQty < 0 || input.packedGrossWeightMg < 0) {
      throw ArgumentError('Packed quantity and weight cannot be negative.');
    }
    if (input.packetCount != null && input.packetCount! < 0) {
      throw ArgumentError('Packet count cannot be negative.');
    }

    final now = DateTime.now().toUtc().toIso8601String();
    final packingId = _uuid.v4();

    await _db.transaction((txn) async {
      final outRows = await txn.rawQuery(
        '''
        SELECT
          po.id, po.batch_id, po.product_id, po.quantity, po.gross_weight_mg,
          po.output_type, pb.batch_number, pb.order_id, pb.status AS batch_status
        FROM production_outputs po
        JOIN production_batches pb
          ON pb.business_id = po.business_id AND pb.id = po.batch_id
        WHERE po.business_id = ? AND po.id = ?
        LIMIT 1
        ''',
        [businessId, input.productionOutputId],
      );
      if (outRows.isEmpty) {
        throw ArgumentError('Manufacturing output not found in this business.');
      }
      final out = outRows.first;
      if (out['batch_status'] != 'completed') {
        throw StateError(
          'Only outputs from completed manufacturing batches can be packed.',
        );
      }
      if (out['output_type'] != 'finished_goods') {
        throw StateError('Only finished goods can be packed (not scrap).');
      }

      final mfgQty = (out['quantity'] as int?) ?? 0;
      final mfgWeight = (out['gross_weight_mg'] as int?) ?? 0;

      final packedTotals = await txn.rawQuery(
        '''
        SELECT
          COALESCE(SUM(packed_qty), 0) AS qty,
          COALESCE(SUM(packed_gross_weight_mg), 0) AS weight_mg
        FROM packing_records
        WHERE business_id = ? AND production_output_id = ?
        ''',
        [businessId, input.productionOutputId],
      );
      final alreadyQty = (packedTotals.first['qty'] as int?) ?? 0;
      final alreadyWeight = (packedTotals.first['weight_mg'] as int?) ?? 0;

      final remainingQty = mfgQty - alreadyQty;
      final remainingWeight = mfgWeight - alreadyWeight;

      if (input.packedQty > remainingQty) {
        throw StateError(
          'Cannot overpack: only $remainingQty piece(s) remaining unpacked.',
        );
      }
      if (input.packedGrossWeightMg > remainingWeight) {
        throw StateError(
          'Cannot overpack: only ${WeightMg(remainingWeight).formatGrams(trimTrailingZeros: true)} remaining unpacked.',
        );
      }

      final countRows = await txn.rawQuery(
        'SELECT COUNT(*) AS cnt FROM packing_records WHERE business_id = ? AND batch_id = ?',
        [businessId, out['batch_id']],
      );
      final seq = ((countRows.first['cnt'] as int?) ?? 0) + 1;
      final packingNumber =
          'PK-${out['batch_number']}-${seq.toString().padLeft(2, '0')}';

      final payload = <String, Object?>{
        'id': packingId,
        'business_id': businessId,
        'packing_number': packingNumber,
        'batch_id': out['batch_id'],
        'production_output_id': input.productionOutputId,
        'order_id': out['order_id'],
        'product_id': out['product_id'],
        'packed_date': now,
        'packed_qty': input.packedQty,
        'packed_gross_weight_mg': input.packedGrossWeightMg,
        'packet_count': input.packetCount,
        'status': input.status.dbValue,
        'notes': Validators.nullIfBlank(input.notes),
        'created_at': now,
        'updated_at': now,
        'created_by': actorProfileId,
        'updated_by': actorProfileId,
        'row_version': 1,
        'sync_status': 'pending',
      };
      // IMPORTANT: Packing NEVER touches stock_movements.
      await txn.insert('packing_records', payload);
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'packing_records',
        entityId: packingId,
        operation: 'insert',
        payload: payload,
        uuid: _uuid,
      );
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: input.status == PackingStatus.completed
            ? 'packing.completed'
            : 'packing.started',
        entityType: 'packing_records',
        entityId: packingId,
        after: {
          'packing_number': packingNumber,
          'packed_qty': input.packedQty,
          'packed_gross_weight_mg': input.packedGrossWeightMg,
          'packet_count': input.packetCount,
        },
      );
    });

    final records = await listPackingRecords(businessId: businessId);
    return records.firstWhere((r) => r.id == packingId);
  }

  @override
  Future<PackingRecord> updatePackingStatus({
    required String businessId,
    required String packingId,
    required PackingStatus status,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'packing_records',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, packingId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw ArgumentError('Packing record not found.');
      }
      final existing = rows.first;
      await txn.update(
        'packing_records',
        {
          'status': status.dbValue,
          'updated_at': now,
          'updated_by': actorProfileId,
          'row_version': (existing['row_version'] as int? ?? 1) + 1,
          'sync_status': 'pending',
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, packingId],
      );
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: status == PackingStatus.completed
            ? 'packing.completed'
            : 'packing.started',
        entityType: 'packing_records',
        entityId: packingId,
        before: {'status': existing['status']},
        after: {'status': status.dbValue},
      );
    });

    final records = await listPackingRecords(businessId: businessId);
    return records.firstWhere((r) => r.id == packingId);
  }
}
