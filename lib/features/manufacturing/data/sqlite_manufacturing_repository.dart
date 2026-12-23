import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/document_number_service.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../core/utils/precision.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/manufacturing.dart';
import '../../../shared/models/order.dart';
import '../../../shared/models/stock_movement.dart';
import '../../../shared/models/sync_status.dart';
import '../../inventory/data/sqlite_inventory_repository.dart';

class BatchInputLine {
  const BatchInputLine({
    required this.materialType,
    this.productId,
    required this.grossWeightMg,
    this.touchScaled,
    this.quantity = 0,
    this.notes,
  });

  final InputMaterialType materialType;
  final String? productId;
  final int grossWeightMg;
  final int? touchScaled;
  final int quantity;
  final String? notes;
}

class BatchOutputLine {
  const BatchOutputLine({
    required this.outputType,
    this.orderItemId,
    this.productId,
    this.quantity = 0,
    required this.grossWeightMg,
    this.touchScaled,
    this.notes,
  });

  final OutputMaterialType outputType;
  final String? orderItemId;
  final String? productId;
  final int quantity;
  final int grossWeightMg;
  final int? touchScaled;
  final String? notes;
}

class CreateBatchInput {
  const CreateBatchInput({
    required this.businessId,
    this.orderId,
    required this.productionDate,
    this.responsiblePerson,
    required this.inputs,
    required this.outputs,
    this.processLossMg = 0,
    this.otherAdjustmentMg = 0,
    this.adjustmentReason,
    this.notes,
    this.completeImmediately = false,
    this.negativeStockOverrideReason,
  });

  final String businessId;
  final String? orderId;
  final String productionDate;
  final String? responsiblePerson;
  final List<BatchInputLine> inputs;
  final List<BatchOutputLine> outputs;
  final int processLossMg;
  final int otherAdjustmentMg;
  final String? adjustmentReason;
  final String? notes;
  final bool completeImmediately;
  final String? negativeStockOverrideReason;
}

class SqliteManufacturingRepository {
  SqliteManufacturingRepository({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
    required this._inventoryRepository,
    this._documentNumbers = const DocumentNumberService(),
  });

  final AppDatabase _database;
  final IdGenerator _idGenerator;
  final AppClock _clock;
  final LocalMutationRecorder _mutationRecorder;
  final SqliteInventoryRepository _inventoryRepository;
  final DocumentNumberService _documentNumbers;

  Future<List<ProductionBatch>> listBatches({
    required String businessId,
  }) async {
    final rows = await _database.raw.rawQuery(
      '''
      SELECT pb.*, o.order_number
      FROM production_batches pb
      LEFT JOIN orders o ON o.id = pb.order_id AND o.business_id = pb.business_id
      WHERE pb.business_id = ?
      ORDER BY pb.production_date DESC, pb.created_at DESC
    ''',
      [businessId],
    );

    final batches = <ProductionBatch>[];
    for (final row in rows) {
      final batchId = row['id']! as String;
      final inRows = await _database.raw.query(
        'production_inputs',
        where: 'business_id = ? AND batch_id = ?',
        whereArgs: [businessId, batchId],
      );
      final outRows = await _database.raw.rawQuery(
        '''
        SELECT po.*, p.name AS product_name
        FROM production_outputs po
        LEFT JOIN products p ON p.id = po.product_id AND p.business_id = po.business_id
        WHERE po.business_id = ? AND po.batch_id = ?
      ''',
        [businessId, batchId],
      );
      batches.add(
        ProductionBatch.fromMap(
          row,
          inputs: inRows.map(ProductionInput.fromMap).toList(),
          outputs: outRows.map(ProductionOutput.fromMap).toList(),
        ),
      );
    }
    return batches;
  }

  /// Creates a production batch. If [CreateBatchInput.completeImmediately] is
  /// true, atomically posts stock movements and updates linked `order_items`.
  ///
  /// Unexplained differences are calculated and persisted on the batch for
  /// transparency — **never** auto-posted to `stock_movements`.
  Future<ProductionBatch> createBatch(
    CreateBatchInput input, {
    String? actorProfileId,
  }) async {
    if (input.inputs.isEmpty) {
      throw ArgumentError('Add at least one input material line.');
    }
    if (input.processLossMg < 0) {
      throw ArgumentError('Process loss cannot be negative.');
    }

    final now = _clock.nowIsoUtc();
    final batchId = _idGenerator.newId();

    return _database.transaction((txn) async {
      final settingsRows = await txn.query(
        'business_settings',
        columns: ['batch_prefix', 'rounding_policy'],
        where: 'business_id = ?',
        whereArgs: [input.businessId],
        limit: 1,
      );
      final prefix = settingsRows.isEmpty
          ? 'BAT'
          : (settingsRows.first['batch_prefix'] as String? ?? 'BAT');
      final rounding = RoundingPolicy.fromDb(
        settingsRows.isEmpty
            ? null
            : settingsRows.first['rounding_policy'] as String?,
      );

      final batchNumber = await _documentNumbers.nextNumber(
        txn,
        businessId: input.businessId,
        docType: 'batch',
        prefix: prefix,
      );

      int totalInputMg = 0;
      final inputModels = <ProductionInput>[];
      for (final line in input.inputs) {
        if (line.grossWeightMg <= 0) {
          throw ArgumentError('Input gross weight must be greater than zero.');
        }
        final fineMg = line.touchScaled == null
            ? 0
            : SilverCalculator.calculateFineWeight(
                grossWeight: Weight.fromMilligrams(line.grossWeightMg),
                touch: Touch.fromScaled(line.touchScaled!),
                policy: rounding,
              ).milligrams;
        totalInputMg += line.grossWeightMg;
        inputModels.add(
          ProductionInput(
            id: _idGenerator.newId(),
            businessId: input.businessId,
            batchId: batchId,
            materialType: line.materialType,
            productId: line.productId,
            grossWeightMg: line.grossWeightMg,
            touchScaled: line.touchScaled,
            fineWeightMg: fineMg,
            quantity: line.quantity,
            notes: line.notes,
            createdAt: now,
            updatedAt: now,
            createdBy: actorProfileId,
            updatedBy: actorProfileId,
          ),
        );
      }

      int finishedAndWipOutputMg = 0;
      int scrapOutputMg = 0;
      final outputModels = <ProductionOutput>[];
      for (final line in input.outputs) {
        if (line.grossWeightMg <= 0) {
          throw ArgumentError('Output gross weight must be greater than zero.');
        }
        final fineMg = line.touchScaled == null
            ? 0
            : SilverCalculator.calculateFineWeight(
                grossWeight: Weight.fromMilligrams(line.grossWeightMg),
                touch: Touch.fromScaled(line.touchScaled!),
                policy: rounding,
              ).milligrams;
        if (line.outputType == OutputMaterialType.recoverableScrap) {
          scrapOutputMg += line.grossWeightMg;
        } else {
          finishedAndWipOutputMg += line.grossWeightMg;
        }
        outputModels.add(
          ProductionOutput(
            id: _idGenerator.newId(),
            businessId: input.businessId,
            batchId: batchId,
            orderItemId: line.orderItemId,
            productId: line.productId,
            outputType: line.outputType,
            quantity: line.quantity,
            grossWeightMg: line.grossWeightMg,
            touchScaled: line.touchScaled,
            fineWeightMg: fineMg,
            notes: line.notes,
            createdAt: now,
            updatedAt: now,
            createdBy: actorProfileId,
            updatedBy: actorProfileId,
          ),
        );
      }

      final reconciliation = BatchReconciliation(
        totalInputMg: totalInputMg,
        finishedAndWipOutputMg: finishedAndWipOutputMg,
        recoverableScrapMg: scrapOutputMg,
        processLossMg: input.processLossMg,
        otherAdjustmentMg: input.otherAdjustmentMg,
      );

      final batch = ProductionBatch(
        id: batchId,
        businessId: input.businessId,
        orderId: input.orderId,
        batchNumber: batchNumber,
        productionDate: input.productionDate,
        responsiblePerson: _nullIfEmpty(input.responsiblePerson),
        status: input.completeImmediately
            ? BatchStatus.completed
            : BatchStatus.draft,
        totalInputMg: totalInputMg,
        totalOutputMg: finishedAndWipOutputMg,
        recoverableScrapMg: scrapOutputMg,
        processLossMg: input.processLossMg,
        otherAdjustmentMg: input.otherAdjustmentMg,
        unexplainedDiffMg: reconciliation.unexplainedDiffMg,
        adjustmentReason: _nullIfEmpty(input.adjustmentReason),
        notes: _nullIfEmpty(input.notes),
        inputs: inputModels,
        outputs: outputModels,
        createdAt: now,
        updatedAt: now,
        createdBy: actorProfileId,
        updatedBy: actorProfileId,
      );

      await txn.insert('production_batches', batch.toMap());
      for (final m in inputModels) {
        await txn.insert('production_inputs', m.toMap());
      }
      for (final m in outputModels) {
        await txn.insert('production_outputs', m.toMap());
      }

      if (input.completeImmediately) {
        await _postCompletionEffects(
          txn,
          batch: batch,
          inputs: inputModels,
          outputs: outputModels,
          overrideReason: input.negativeStockOverrideReason,
          actorProfileId: actorProfileId,
          now: now,
        );
      }

      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'production_batches',
        entityId: batchId,
        operation: 'insert',
        payload: batch.toMap(),
      );
      for (final m in inputModels) {
        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: input.businessId,
          entityType: 'production_inputs',
          entityId: m.id,
          operation: 'insert',
          payload: m.toMap(),
        );
      }
      for (final m in outputModels) {
        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: input.businessId,
          entityType: 'production_outputs',
          entityId: m.id,
          operation: 'insert',
          payload: m.toMap(),
        );
      }
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action: input.completeImmediately
            ? 'production_batch_completed'
            : 'production_batch_created',
        entityType: 'production_batches',
        entityId: batchId,
        after: batch.toMap(),
        deviceCode: deviceCode,
      );

      return batch;
    });
  }

  Future<void> _postCompletionEffects(
    dynamic txn, {
    required ProductionBatch batch,
    required List<ProductionInput> inputs,
    required List<ProductionOutput> outputs,
    String? overrideReason,
    String? actorProfileId,
    required String now,
  }) async {
    // 1. Consume inputs (raw silver / scrap / wip).
    for (final inp in inputs) {
      final bucket = switch (inp.materialType) {
        InputMaterialType.rawSilver => StockBucket.rawSilver,
        InputMaterialType.scrap => StockBucket.recoverableScrap,
        InputMaterialType.wip => StockBucket.wip,
      };
      await _inventoryRepository.postMovementInTxn(
        txn,
        PostStockMovementInput(
          businessId: batch.businessId,
          movementDate: batch.productionDate,
          stockBucket: bucket,
          productId: inp.productId,
          orderId: batch.orderId,
          movementType: StockMovementType.mfgConsumption,
          direction: MovementDirection.stockOut,
          quantity: inp.quantity,
          weightMg: inp.grossWeightMg,
          touchScaled: inp.touchScaled,
          sourceType: 'production_batch',
          sourceId: batch.id,
          overrideReason: overrideReason,
          notes: 'Consumed in ${batch.batchNumber}',
        ),
        actorProfileId: actorProfileId,
      );
    }

    // 2. Output finished goods / recoverable scrap / wip (NEVER unexplained diff).
    for (final out in outputs) {
      final (bucket, mType) = switch (out.outputType) {
        OutputMaterialType.finishedGoods => (
          StockBucket.finishedGoods,
          StockMovementType.mfgOutput,
        ),
        OutputMaterialType.recoverableScrap => (
          StockBucket.recoverableScrap,
          StockMovementType.scrapRecovery,
        ),
        OutputMaterialType.wip => (
          StockBucket.wip,
          StockMovementType.mfgOutput,
        ),
      };
      await _inventoryRepository.postMovementInTxn(
        txn,
        PostStockMovementInput(
          businessId: batch.businessId,
          movementDate: batch.productionDate,
          stockBucket: bucket,
          productId: out.productId,
          orderId: batch.orderId,
          movementType: mType,
          direction: MovementDirection.stockIn,
          quantity: out.quantity,
          weightMg: out.grossWeightMg,
          touchScaled: out.touchScaled,
          sourceType: 'production_batch',
          sourceId: batch.id,
          notes: 'Output from ${batch.batchNumber}',
        ),
        actorProfileId: actorProfileId,
      );

      // Update linked order item partial production totals.
      if (out.orderItemId != null &&
          out.outputType == OutputMaterialType.finishedGoods) {
        await txn.rawUpdate(
          '''
          UPDATE order_items
          SET produced_quantity = produced_quantity + ?,
              produced_weight_mg = produced_weight_mg + ?,
              updated_at = ?,
              updated_by = ?,
              sync_status = ?,
              version = version + 1
          WHERE business_id = ? AND id = ?
        ''',
          [
            out.quantity,
            out.grossWeightMg,
            now,
            actorProfileId,
            SyncStatus.pending.dbValue,
            batch.businessId,
            out.orderItemId,
          ],
        );
        final updatedItemRows = await txn.query(
          'order_items',
          where: 'business_id = ? AND id = ?',
          whereArgs: [batch.businessId, out.orderItemId],
          limit: 1,
        );
        if (updatedItemRows.isNotEmpty) {
          await _mutationRecorder.enqueueOutbox(
            txn,
            businessId: batch.businessId,
            entityType: 'order_items',
            entityId: out.orderItemId!,
            operation: 'update',
            payload: updatedItemRows.first,
          );
        }
      }
    }

    // 3. Advance linked order status based on produced totals.
    if (batch.orderId != null) {
      final items =
          await txn.query(
                'order_items',
                where: 'business_id = ? AND order_id = ?',
                whereArgs: [batch.businessId, batch.orderId],
              )
              as List<Map<String, Object?>>;
      if (items.isNotEmpty) {
        final allMet = items.every((r) {
          final targetWt = r['target_gross_weight_mg'] as int? ?? 0;
          final producedWt = r['produced_weight_mg'] as int? ?? 0;
          final targetQty = r['quantity'] as int? ?? 0;
          final producedQty = r['produced_quantity'] as int? ?? 0;
          return (targetWt > 0 && producedWt >= targetWt) ||
              (targetWt == 0 && targetQty > 0 && producedQty >= targetQty);
        });
        final anyProduced = items.any(
          (r) =>
              (r['produced_weight_mg'] as int? ?? 0) > 0 ||
              (r['produced_quantity'] as int? ?? 0) > 0,
        );
        final nextStatus = allMet
            ? OrderStatus.readyForPacking
            : anyProduced
            ? OrderStatus.partiallyReady
            : OrderStatus.inManufacturing;

        await txn.rawUpdate(
          '''
          UPDATE orders
          SET status = ?,
              updated_at = ?,
              updated_by = ?,
              sync_status = ?,
              version = version + 1
          WHERE business_id = ? AND id = ?
            AND status IN ('confirmed', 'in_manufacturing', 'partially_ready')
        ''',
          [
            nextStatus.dbValue,
            now,
            actorProfileId,
            SyncStatus.pending.dbValue,
            batch.businessId,
            batch.orderId,
          ],
        );
      }
    }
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
