import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/repositories/sqlite_audit_repository.dart';
import '../../../core/database/repositories/sqlite_sequence_repository.dart';
import '../../../core/security/roles.dart';
import '../../../core/sync/sync_outbox_helper.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';
import '../../fine_silver/domain/fine_silver_models.dart';
import '../../inventory/data/sqlite_inventory_repository.dart';
import '../../inventory/domain/inventory_models.dart';
import '../domain/manufacturing_calculator.dart';
import '../domain/manufacturing_models.dart';
import '../domain/manufacturing_repository.dart';

final class SqliteManufacturingRepository implements ManufacturingRepository {
  SqliteManufacturingRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<ManufacturingDashboardSummary> getSummary(String businessId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        COUNT(*) AS total,
        SUM(CASE WHEN status = 'planned' THEN 1 ELSE 0 END) AS planned,
        SUM(CASE WHEN status = 'in_progress' THEN 1 ELSE 0 END) AS in_progress,
        SUM(CASE WHEN status = 'completed' THEN 1 ELSE 0 END) AS completed,
        SUM(CASE WHEN status = 'cancelled' THEN 1 ELSE 0 END) AS cancelled,
        COALESCE(SUM(CASE WHEN status = 'completed' THEN total_input_fine_mg ELSE 0 END), 0) AS raw_fine_mg,
        COALESCE(SUM(CASE WHEN status = 'completed' THEN total_output_gross_mg ELSE 0 END), 0) AS finished_gross_mg,
        COALESCE(SUM(CASE WHEN status = 'completed' THEN recoverable_scrap_fine_mg ELSE 0 END), 0) AS scrap_fine_mg
      FROM production_batches
      WHERE business_id = ?
      ''',
      [businessId],
    );
    final r = rows.first;
    return ManufacturingDashboardSummary(
      totalBatches: (r['total'] as int?) ?? 0,
      plannedBatches: (r['planned'] as int?) ?? 0,
      inProgressBatches: (r['in_progress'] as int?) ?? 0,
      completedBatches: (r['completed'] as int?) ?? 0,
      cancelledBatches: (r['cancelled'] as int?) ?? 0,
      totalRawConsumedFineMg: (r['raw_fine_mg'] as int?) ?? 0,
      totalFinishedGrossMg: (r['finished_gross_mg'] as int?) ?? 0,
      totalRecoverableScrapFineMg: (r['scrap_fine_mg'] as int?) ?? 0,
    );
  }

  @override
  Future<List<ProductionBatch>> listBatches({
    required String businessId,
    String searchQuery = '',
    BatchStatus? statusFilter,
  }) async {
    final whereClauses = <String>['pb.business_id = ?'];
    final args = <Object?>[businessId];

    if (statusFilter != null) {
      whereClauses.add('pb.status = ?');
      args.add(statusFilter.dbValue);
    }

    final q = searchQuery.trim();
    if (q.isNotEmpty) {
      final like = '%${q.toLowerCase()}%';
      whereClauses.add(
        '(LOWER(pb.batch_number) LIKE ? OR LOWER(p.name) LIKE ? OR LOWER(COALESCE(o.order_number, \'\')) LIKE ?)',
      );
      args.addAll([like, like, like]);
    }

    final rows = await _db.rawQuery('''
      SELECT
        pb.*,
        p.name AS product_name,
        o.order_number AS order_number,
        c.name AS customer_name
      FROM production_batches pb
      JOIN products p
        ON p.business_id = pb.business_id AND p.id = pb.product_id
      LEFT JOIN orders o
        ON o.business_id = pb.business_id AND o.id = pb.order_id
      LEFT JOIN customers c
        ON c.business_id = o.business_id AND c.id = o.customer_id
      WHERE ${whereClauses.join(' AND ')}
      ORDER BY pb.production_date DESC, pb.created_at DESC
      ''', args);

    return rows.map(ProductionBatch.fromMap).toList();
  }

  @override
  Future<ProductionBatch?> getBatchById({
    required String businessId,
    required String batchId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        pb.*,
        p.name AS product_name,
        o.order_number AS order_number,
        c.name AS customer_name
      FROM production_batches pb
      JOIN products p
        ON p.business_id = pb.business_id AND p.id = pb.product_id
      LEFT JOIN orders o
        ON o.business_id = pb.business_id AND o.id = pb.order_id
      LEFT JOIN customers c
        ON c.business_id = o.business_id AND c.id = o.customer_id
      WHERE pb.business_id = ? AND pb.id = ?
      LIMIT 1
      ''',
      [businessId, batchId],
    );
    if (rows.isEmpty) return null;

    final inputRows = await _db.rawQuery(
      '''
      SELECT
        pi.*,
        COALESCE(si.item_name, '') AS stock_item_name,
        fd.deposit_number AS deposit_number,
        fc.name AS owner_customer_name
      FROM production_inputs pi
      LEFT JOIN stock_items si
        ON si.business_id = pi.business_id AND si.id = pi.stock_item_id
      LEFT JOIN fine_silver_deposits fd
        ON fd.business_id = pi.business_id AND fd.id = pi.fine_silver_deposit_id
      LEFT JOIN customers fc
        ON fc.business_id = fd.business_id AND fc.id = fd.customer_id
      WHERE pi.business_id = ? AND pi.batch_id = ?
      ORDER BY pi.created_at ASC
      ''',
      [businessId, batchId],
    );
    final outputRows = await _db.rawQuery(
      '''
      SELECT po.*, COALESCE(p.name, 'Recoverable Scrap') AS product_name
      FROM production_outputs po
      LEFT JOIN products p
        ON p.business_id = po.business_id AND p.id = po.product_id
      WHERE po.business_id = ? AND po.batch_id = ?
      ORDER BY po.created_at ASC
      ''',
      [businessId, batchId],
    );

    return ProductionBatch.fromMap(
      rows.first,
      inputs: inputRows.map(ProductionInputRecord.fromMap).toList(),
      outputs: outputRows.map(ProductionOutputRecord.fromMap).toList(),
    );
  }

  @override
  Future<ProductionBatch> createBatch({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateBatchInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (input.productId.trim().isEmpty) {
      throw ArgumentError('Product is required.');
    }
    if (input.plannedQty < 0 || input.plannedGrossWeightMg < 0) {
      throw ArgumentError('Planned quantity and weight cannot be negative.');
    }

    final now = DateTime.now().toUtc();
    final nowIso = now.toIso8601String();
    final batchId = _uuid.v4();
    final fy = includeFiscalYear ? _fiscalYear(now) : '';

    await _db.transaction((txn) async {
      if (input.orderId != null && input.orderId!.trim().isNotEmpty) {
        final orderRows = await txn.query(
          'orders',
          where: 'business_id = ? AND id = ? AND is_deleted = 0',
          whereArgs: [businessId, input.orderId],
          limit: 1,
        );
        if (orderRows.isEmpty) {
          throw ArgumentError(
            'Selected order does not belong to this business.',
          );
        }
        if (orderRows.first['status'] != 'confirmed') {
          throw StateError(
            'Only confirmed orders can be linked to manufacturing batches.',
          );
        }
      }

      final prodRows = await txn.query(
        'products',
        where: 'business_id = ? AND id = ? AND is_deleted = 0',
        whereArgs: [businessId, input.productId],
        limit: 1,
      );
      if (prodRows.isEmpty) {
        throw ArgumentError(
          'Selected product does not belong to this business.',
        );
      }

      final batchNumber = await allocateDocumentNumberInTransaction(
        txn,
        businessId: businessId,
        docType: DocumentType.batch,
        deviceCode: deviceCode,
        fiscalYear: fy,
        uuid: _uuid,
      );

      final payload = <String, Object?>{
        'id': batchId,
        'business_id': businessId,
        'batch_number': batchNumber,
        'order_id': Validators.nullIfBlank(input.orderId),
        'product_id': input.productId,
        'planned_qty': input.plannedQty,
        'planned_gross_weight_mg': input.plannedGrossWeightMg,
        'planned_touch_x100': input.plannedTouchX100,
        'raw_material_source': Validators.nullIfBlank(input.rawMaterialSource),
        'production_date': nowIso,
        'status': 'planned',
        'reconciliation_basis': input.reconciliationBasis.dbValue,
        'responsible_person': Validators.nullIfBlank(input.responsiblePerson),
        'notes': Validators.nullIfBlank(input.notes),
        'created_at': nowIso,
        'updated_at': nowIso,
        'created_by': actorProfileId,
        'updated_by': actorProfileId,
        'row_version': 1,
        'sync_status': 'pending',
      };
      await txn.insert('production_batches', payload);
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'production_batches',
        entityId: batchId,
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
        action: 'manufacturing.batch_created',
        entityType: 'production_batches',
        entityId: batchId,
        after: {
          'batch_number': batchNumber,
          'order_id': input.orderId,
          'product_id': input.productId,
        },
      );
    });

    return (await getBatchById(businessId: businessId, batchId: batchId))!;
  }

  @override
  Future<ProductionBatch> startBatch({
    required String businessId,
    required String batchId,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final batch = await _requireEditableBatch(txn, businessId, batchId);
      if (batch['status'] != 'planned') {
        throw StateError('Only planned batches can be started.');
      }
      await txn.update(
        'production_batches',
        {
          'status': 'in_progress',
          'updated_at': now,
          'updated_by': actorProfileId,
          'row_version': (batch['row_version'] as int? ?? 1) + 1,
          'sync_status': 'pending',
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, batchId],
      );
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'manufacturing.started',
        entityType: 'production_batches',
        entityId: batchId,
      );
    });
    return (await getBatchById(businessId: businessId, batchId: batchId))!;
  }

  @override
  Future<ProductionBatch> addInput({
    required String businessId,
    required String batchId,
    required AddBatchInputParams input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (input.grossWeightMg <= 0) {
      throw ArgumentError('Input gross weight must be greater than zero.');
    }
    final fineMg = ManufacturingCalculator.fineWeightMg(
      grossWeightMg: input.grossWeightMg,
      touchX100: input.touchX100,
    );
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      await _requireEditableBatch(txn, businessId, batchId);
      final id = _uuid.v4();

      if (input.isCustomerOwned) {
        final depositId = input.fineSilverDepositId!.trim();
        final lotRows = await txn.query(
          'fine_silver_deposits',
          where: 'business_id = ? AND id = ?',
          whereArgs: [businessId, depositId],
          limit: 1,
        );
        if (lotRows.isEmpty) {
          throw ArgumentError(
            'Customer fine silver lot not found in this business.',
          );
        }
        final lot = lotRows.first;
        if (lot['ownership_mode'] != 'customer_owned') {
          throw StateError(
            'Only customer-owned fine silver lots can be selected here. Outright purchases are already in business Raw Silver stock.',
          );
        }

        // Check available balance minus any already-queued unconsumed inputs.
        final balRows = await txn.rawQuery(
          'SELECT COALESCE(SUM(fine_weight_delta_mg), 0) AS rem FROM fine_silver_movements WHERE business_id = ? AND deposit_id = ?',
          [businessId, depositId],
        );
        final ledgerRem = (balRows.first['rem'] as int?) ?? 0;
        final queuedRows = await txn.rawQuery(
          'SELECT COALESCE(SUM(fine_weight_mg), 0) AS queued FROM production_inputs WHERE business_id = ? AND fine_silver_deposit_id = ? AND fine_silver_movement_id IS NULL',
          [businessId, depositId],
        );
        final queued = (queuedRows.first['queued'] as int?) ?? 0;
        final available = ledgerRem - queued;
        if (fineMg > available) {
          throw StateError(
            'Insufficient customer metal in ${lot['deposit_number']}: only ${WeightMg(available).formatGrams(trimTrailingZeros: true)} fine silver available.',
          );
        }

        await txn.insert('production_inputs', {
          'id': id,
          'business_id': businessId,
          'batch_id': batchId,
          'ownership_source': 'customer_owned',
          'stock_item_id': null,
          'fine_silver_deposit_id': depositId,
          'material_bucket': 'customer_fine_silver',
          'gross_weight_mg': input.grossWeightMg,
          'touch_x100': input.touchX100,
          'fine_weight_mg': fineMg,
          'notes': Validators.nullIfBlank(input.notes),
          'created_at': now,
          'updated_at': now,
          'created_by': actorProfileId,
          'updated_by': actorProfileId,
          'sync_status': 'pending',
        });
      } else {
        final stockItemId = input.stockItemId?.trim() ?? '';
        if (stockItemId.isEmpty) {
          throw ArgumentError(
            'Select either a business stock item or a customer-owned fine silver lot.',
          );
        }
        final stockRows = await txn.query(
          'stock_items',
          where: 'business_id = ? AND id = ?',
          whereArgs: [businessId, stockItemId],
          limit: 1,
        );
        if (stockRows.isEmpty) {
          throw ArgumentError('Source stock item not found in this business.');
        }
        final bucket = stockRows.first['stock_bucket']! as String;
        if (bucket == 'finished_goods') {
          throw ArgumentError(
            'Select raw silver, WIP, or recoverable scrap as manufacturing input.',
          );
        }

        await txn.insert('production_inputs', {
          'id': id,
          'business_id': businessId,
          'batch_id': batchId,
          'ownership_source': 'business_owned',
          'stock_item_id': stockItemId,
          'fine_silver_deposit_id': null,
          'material_bucket': bucket,
          'gross_weight_mg': input.grossWeightMg,
          'touch_x100': input.touchX100,
          'fine_weight_mg': fineMg,
          'notes': Validators.nullIfBlank(input.notes),
          'created_at': now,
          'updated_at': now,
          'created_by': actorProfileId,
          'updated_by': actorProfileId,
          'sync_status': 'pending',
        });
      }

      await _recomputeAndSaveTotals(txn, businessId, batchId, now);
    });

    return (await getBatchById(businessId: businessId, batchId: batchId))!;
  }

  @override
  Future<ProductionBatch> addOutput({
    required String businessId,
    required String batchId,
    required AddBatchOutputParams output,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (output.grossWeightMg <= 0) {
      throw ArgumentError('Output gross weight must be greater than zero.');
    }
    if (output.outputType == ProductionOutputType.finishedGoods &&
        (output.productId == null || output.productId!.trim().isEmpty)) {
      throw ArgumentError('Product is required for finished goods output.');
    }

    final fineMg = ManufacturingCalculator.fineWeightMg(
      grossWeightMg: output.grossWeightMg,
      touchX100: output.touchX100,
    );
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      await _requireEditableBatch(txn, businessId, batchId);
      final id = _uuid.v4();
      await txn.insert('production_outputs', {
        'id': id,
        'business_id': businessId,
        'batch_id': batchId,
        'product_id': Validators.nullIfBlank(output.productId),
        'output_type': output.outputType.dbValue,
        'quantity': output.quantity,
        'gross_weight_mg': output.grossWeightMg,
        'touch_x100': output.touchX100,
        'fine_weight_mg': fineMg,
        'notes': Validators.nullIfBlank(output.notes),
        'created_at': now,
        'updated_at': now,
        'created_by': actorProfileId,
        'updated_by': actorProfileId,
        'sync_status': 'pending',
      });

      await _recomputeAndSaveTotals(txn, businessId, batchId, now);
    });

    return (await getBatchById(businessId: businessId, batchId: batchId))!;
  }

  @override
  Future<ProductionBatch> updateReconciliation({
    required String businessId,
    required String batchId,
    required ReconciliationClassification classification,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (classification.processLossGrossMg < 0 ||
        classification.processLossFineMg < 0) {
      throw ArgumentError('Process loss cannot be negative.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      await _requireEditableBatch(txn, businessId, batchId);
      await txn.update(
        'production_batches',
        {
          'process_loss_gross_mg': classification.processLossGrossMg,
          'process_loss_fine_mg': classification.processLossFineMg,
          'other_adjustment_gross_mg': classification.otherAdjustmentGrossMg,
          'other_adjustment_fine_mg': classification.otherAdjustmentFineMg,
          'adjustment_reason': Validators.nullIfBlank(classification.reason),
          'updated_at': now,
          'updated_by': actorProfileId,
          'sync_status': 'pending',
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, batchId],
      );
      await _recomputeAndSaveTotals(txn, businessId, batchId, now);
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'manufacturing.reconciliation_updated',
        entityType: 'production_batches',
        entityId: batchId,
        after: {
          'process_loss_fine_mg': classification.processLossFineMg,
          'other_adjustment_fine_mg': classification.otherAdjustmentFineMg,
        },
        reason: classification.reason,
      );
    });
    return (await getBatchById(businessId: businessId, batchId: batchId))!;
  }

  @override
  Future<ProductionBatch> completeBatch({
    required String businessId,
    required String batchId,
    required BusinessRole actorRole,
    bool allowOwnerNegativeOverride = false,
    String? overrideReason,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final batch = await _requireEditableBatch(txn, businessId, batchId);
      final batchNumber = batch['batch_number']! as String;

      final inputRows = await txn.query(
        'production_inputs',
        where: 'business_id = ? AND batch_id = ?',
        whereArgs: [businessId, batchId],
      );
      final outputRows = await txn.query(
        'production_outputs',
        where: 'business_id = ? AND batch_id = ?',
        whereArgs: [businessId, batchId],
      );

      if (inputRows.isEmpty) {
        throw StateError(
          'Add at least one raw material input before completing.',
        );
      }
      if (!outputRows.any((o) => o['output_type'] == 'finished_goods')) {
        throw StateError(
          'Add at least one finished product output before completing.',
        );
      }

      // 1. Consume inputs once (strictly preserving business vs customer ownership).
      for (final row in inputRows) {
        if (row['stock_movement_id'] != null ||
            row['fine_silver_movement_id'] != null) {
          throw StateError('An input in this batch has already been consumed.');
        }

        final isCustomerOwned =
            (row['ownership_source'] as String? ?? 'business_owned') ==
            'customer_owned';

        if (isCustomerOwned) {
          // Consume strictly from customer metal ledger (`fine_silver_movements`).
          // NEVER mixes customer-owned metal into business `stock_movements`.
          final depositId = row['fine_silver_deposit_id']! as String;
          final fineMg = row['fine_weight_mg']! as int;
          final grossMg = row['gross_weight_mg']! as int;

          final lotRows = await txn.query(
            'fine_silver_deposits',
            where: 'business_id = ? AND id = ?',
            whereArgs: [businessId, depositId],
            limit: 1,
          );
          if (lotRows.isEmpty) {
            throw StateError('Referenced customer fine silver lot not found.');
          }
          final lot = lotRows.first;
          final balRows = await txn.rawQuery(
            'SELECT COALESCE(SUM(fine_weight_delta_mg), 0) AS rem FROM fine_silver_movements WHERE business_id = ? AND deposit_id = ?',
            [businessId, depositId],
          );
          final remaining = (balRows.first['rem'] as int?) ?? 0;
          if (fineMg > remaining) {
            throw StateError(
              'Insufficient customer metal in ${lot['deposit_number']}: only ${WeightMg(remaining).formatGrams(trimTrailingZeros: true)} fine silver remaining.',
            );
          }

          final fineMovId = _uuid.v4();
          await txn.insert('fine_silver_movements', {
            'id': fineMovId,
            'business_id': businessId,
            'customer_id': lot['customer_id']! as String,
            'deposit_id': depositId,
            'movement_date': now,
            'movement_type':
                FineSilverMovementType.manufacturingConsumption.dbValue,
            'gross_weight_delta_mg': -grossMg,
            'fine_weight_delta_mg': -fineMg,
            'source_type': 'production_batch',
            'source_id': batchId,
            'reason': 'Consumed in manufacturing batch $batchNumber',
            'created_at': now,
            'created_by': actorProfileId,
            'sync_status': 'pending',
          });

          final nextRemaining = remaining - fineMg;
          await txn.update(
            'fine_silver_deposits',
            {
              'status': nextRemaining == 0
                  ? FineSilverLotStatus.fullyUsed.dbValue
                  : FineSilverLotStatus.partiallyUsed.dbValue,
              'updated_at': now,
              'updated_by': actorProfileId,
              'sync_status': 'pending',
            },
            where: 'business_id = ? AND id = ?',
            whereArgs: [businessId, depositId],
          );

          await txn.update(
            'production_inputs',
            {'fine_silver_movement_id': fineMovId, 'updated_at': now},
            where: 'business_id = ? AND id = ?',
            whereArgs: [businessId, row['id']],
          );
          continue;
        }

        final bucket = StockBucket.fromDbValue(
          row['material_bucket'] as String?,
        );
        final movementType = bucket == StockBucket.recoverableScrap
            ? StockMovementType.scrapReused
            : StockMovementType.manufacturingConsumption;
        final movementId = await insertStockMovementInTransaction(
          txn,
          businessId: businessId,
          stockItemId: row['stock_item_id']! as String,
          stockBucket: bucket,
          movementType: movementType,
          quantityDelta: 0,
          grossWeightDeltaMg: -(row['gross_weight_mg']! as int),
          touchX100: row['touch_x100'] as int?,
          fineWeightDeltaMg: -(row['fine_weight_mg']! as int),
          sourceType: 'production_batch',
          sourceId: batchId,
          reason: 'Consumed in $batchNumber',
          actorRole: actorRole,
          allowOwnerNegativeOverride: allowOwnerNegativeOverride,
          overrideReason: overrideReason,
          actorProfileId: actorProfileId,
          deviceId: deviceId,
          uuid: _uuid,
        );
        await txn.update(
          'production_inputs',
          {'stock_movement_id': movementId, 'updated_at': now},
          where: 'business_id = ? AND id = ?',
          whereArgs: [businessId, row['id']],
        );
      }

      // 2. Post finished goods and recoverable scrap outputs.
      for (final row in outputRows) {
        if (row['stock_movement_id'] != null) {
          throw StateError('An output in this batch has already been posted.');
        }
        final outputType = ProductionOutputType.fromDbValue(
          row['output_type'] as String?,
        );
        final isFinished = outputType == ProductionOutputType.finishedGoods;
        final targetStockItemId = isFinished
            ? await _findOrCreateFinishedStockItem(
                txn,
                businessId: businessId,
                productId: row['product_id']! as String,
                touchX100: row['touch_x100'] as int?,
                now: now,
                actorProfileId: actorProfileId,
              )
            : await _createScrapStockItem(
                txn,
                businessId: businessId,
                batchId: batchId,
                batchNumber: batchNumber,
                touchX100: row['touch_x100'] as int?,
                now: now,
                actorProfileId: actorProfileId,
              );

        final movementId = await insertStockMovementInTransaction(
          txn,
          businessId: businessId,
          stockItemId: targetStockItemId,
          stockBucket: isFinished
              ? StockBucket.finishedGoods
              : StockBucket.recoverableScrap,
          movementType: isFinished
              ? StockMovementType.manufacturingOutput
              : StockMovementType.scrapGenerated,
          productId: row['product_id'] as String?,
          quantityDelta: isFinished ? (row['quantity'] as int? ?? 0) : 0,
          grossWeightDeltaMg: row['gross_weight_mg']! as int,
          touchX100: row['touch_x100'] as int?,
          fineWeightDeltaMg: row['fine_weight_mg']! as int,
          sourceType: 'production_batch',
          sourceId: batchId,
          reason: isFinished
              ? 'Finished output from $batchNumber'
              : 'Recoverable scrap from $batchNumber',
          actorRole: actorRole,
          actorProfileId: actorProfileId,
          deviceId: deviceId,
          uuid: _uuid,
        );
        await txn.update(
          'production_outputs',
          {'stock_movement_id': movementId, 'updated_at': now},
          where: 'business_id = ? AND id = ?',
          whereArgs: [businessId, row['id']],
        );
      }

      // 3. Recompute reconciliation and freeze batch as completed.
      await _recomputeAndSaveTotals(txn, businessId, batchId, now);
      await txn.update(
        'production_batches',
        {
          'status': 'completed',
          'completed_at': now,
          'completed_by': actorProfileId,
          'updated_at': now,
          'updated_by': actorProfileId,
          'row_version': (batch['row_version'] as int? ?? 1) + 1,
          'sync_status': 'pending',
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, batchId],
      );

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'production_batches',
        entityId: batchId,
        operation: 'update',
        payload: {'id': batchId, 'status': 'completed', 'completed_at': now},
        uuid: _uuid,
      );
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'manufacturing.completed',
        entityType: 'production_batches',
        entityId: batchId,
        after: {'batch_number': batchNumber, 'status': 'completed'},
      );
    });

    return (await getBatchById(businessId: businessId, batchId: batchId))!;
  }

  @override
  Future<ProductionBatch> cancelBatch({
    required String businessId,
    required String batchId,
    required String reason,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (reason.trim().isEmpty) {
      throw ArgumentError('Cancellation reason is required.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final batch = await _requireEditableBatch(txn, businessId, batchId);
      await txn.update(
        'production_batches',
        {
          'status': 'cancelled',
          'cancelled_at': now,
          'cancelled_by': actorProfileId,
          'cancellation_reason': reason.trim(),
          'updated_at': now,
          'updated_by': actorProfileId,
          'row_version': (batch['row_version'] as int? ?? 1) + 1,
          'sync_status': 'pending',
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, batchId],
      );
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'manufacturing.cancelled',
        entityType: 'production_batches',
        entityId: batchId,
        reason: reason.trim(),
      );
    });
    return (await getBatchById(businessId: businessId, batchId: batchId))!;
  }

  Future<Map<String, Object?>> _requireEditableBatch(
    DatabaseExecutor txn,
    String businessId,
    String batchId,
  ) async {
    final rows = await txn.query(
      'production_batches',
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, batchId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw ArgumentError('Manufacturing batch not found.');
    }
    final status = rows.first['status']! as String;
    if (status == 'completed' || status == 'cancelled') {
      throw StateError('Completed or cancelled batches cannot be modified.');
    }
    return rows.first;
  }

  Future<void> _recomputeAndSaveTotals(
    DatabaseExecutor txn,
    String businessId,
    String batchId,
    String now,
  ) async {
    final batchRows = await txn.query(
      'production_batches',
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, batchId],
      limit: 1,
    );
    final b = batchRows.first;
    final inRows = await txn.query(
      'production_inputs',
      where: 'business_id = ? AND batch_id = ?',
      whereArgs: [businessId, batchId],
    );
    final outRows = await txn.query(
      'production_outputs',
      where: 'business_id = ? AND batch_id = ?',
      whereArgs: [businessId, batchId],
    );

    final summary = ManufacturingCalculator.reconcile(
      inputs: inRows.map(ProductionInputRecord.fromMap).toList(),
      outputs: outRows.map(ProductionOutputRecord.fromMap).toList(),
      processLossGrossMg: b['process_loss_gross_mg'] as int? ?? 0,
      processLossFineMg: b['process_loss_fine_mg'] as int? ?? 0,
      otherAdjustmentGrossMg: b['other_adjustment_gross_mg'] as int? ?? 0,
      otherAdjustmentFineMg: b['other_adjustment_fine_mg'] as int? ?? 0,
    );

    await txn.update(
      'production_batches',
      {
        'total_input_gross_mg': summary.inputGrossMg,
        'total_input_fine_mg': summary.inputFineMg,
        'total_output_gross_mg': summary.finishedGrossMg,
        'total_output_fine_mg': summary.finishedFineMg,
        'recoverable_scrap_gross_mg': summary.scrapGrossMg,
        'recoverable_scrap_fine_mg': summary.scrapFineMg,
        'unexplained_gross_diff_mg': summary.unexplainedGrossDiffMg,
        'unexplained_fine_diff_mg': summary.unexplainedFineDiffMg,
        'updated_at': now,
        'sync_status': 'pending',
      },
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, batchId],
    );
  }

  Future<String> _findOrCreateFinishedStockItem(
    DatabaseExecutor txn, {
    required String businessId,
    required String productId,
    required int? touchX100,
    required String now,
    String? actorProfileId,
  }) async {
    final existing = await txn.query(
      'stock_items',
      where:
          "business_id = ? AND stock_bucket = 'finished_goods' AND product_id = ?",
      whereArgs: [businessId, productId],
      limit: 1,
    );
    if (existing.isNotEmpty) return existing.first['id']! as String;

    final prod = (await txn.query(
      'products',
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, productId],
      limit: 1,
    )).first;

    final itemId = _uuid.v4();
    await txn.insert('stock_items', {
      'id': itemId,
      'business_id': businessId,
      'stock_bucket': 'finished_goods',
      'product_id': productId,
      'item_code': 'FG-${prod['sku_normalized']}',
      'item_name': prod['name'],
      'default_touch_x100': touchX100 ?? prod['default_touch_x100'],
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'created_by': actorProfileId,
      'updated_by': actorProfileId,
      'row_version': 1,
      'sync_status': 'pending',
    });
    return itemId;
  }

  Future<String> _createScrapStockItem(
    DatabaseExecutor txn, {
    required String businessId,
    required String batchId,
    required String batchNumber,
    required int? touchX100,
    required String now,
    String? actorProfileId,
  }) async {
    final itemId = _uuid.v4();
    final shortId = itemId.substring(0, 6).toUpperCase();
    await txn.insert('stock_items', {
      'id': itemId,
      'business_id': businessId,
      'stock_bucket': 'recoverable_scrap',
      'item_code': 'SCR-$batchNumber-$shortId',
      'item_name': 'Scrap ($batchNumber)',
      'default_touch_x100': touchX100,
      'source_batch_id': batchId,
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'created_by': actorProfileId,
      'updated_by': actorProfileId,
      'row_version': 1,
      'sync_status': 'pending',
    });
    return itemId;
  }

  String _fiscalYear(DateTime date) {
    final start = date.month >= 4 ? date.year : date.year - 1;
    final s = (start % 100).toString().padLeft(2, '0');
    final e = ((start + 1) % 100).toString().padLeft(2, '0');
    return '$s$e';
  }
}
