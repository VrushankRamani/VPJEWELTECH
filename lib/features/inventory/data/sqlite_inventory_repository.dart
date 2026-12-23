import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../core/utils/precision.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/stock_movement.dart';

class PostStockMovementInput {
  const PostStockMovementInput({
    required this.businessId,
    required this.movementDate,
    required this.stockBucket,
    this.productId,
    this.customerId,
    this.orderId,
    required this.movementType,
    required this.direction,
    this.quantity = 0,
    required this.weightMg,
    this.touchScaled,
    this.sourceType,
    this.sourceId,
    this.reversalOfId,
    this.overrideReason,
    this.notes,
    this.idempotencyKey,
  });

  final String businessId;
  final String movementDate;
  final StockBucket stockBucket;
  final String? productId;
  final String? customerId;
  final String? orderId;
  final StockMovementType movementType;
  final MovementDirection direction;
  final int quantity;
  final int weightMg;
  final int? touchScaled;
  final String? sourceType;
  final String? sourceId;
  final String? reversalOfId;
  final String? overrideReason;
  final String? notes;
  final String? idempotencyKey;
}

class NegativeStockException implements Exception {
  NegativeStockException(this.message);
  final String message;
  @override
  String toString() => message;
}

class SqliteInventoryRepository {
  SqliteInventoryRepository({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
  });

  final AppDatabase _database;
  final IdGenerator _idGenerator;
  final AppClock _clock;
  final LocalMutationRecorder _mutationRecorder;

  /// Purely derived bucket totals from append-only `stock_movements`.
  Future<Map<StockBucket, StockBalance>> getBucketSummary({
    required String businessId,
  }) async {
    final rows = await _database.raw.rawQuery(
      '''
      SELECT
        stock_bucket,
        COALESCE(SUM(quantity_delta), 0) AS qty,
        COALESCE(SUM(weight_delta_mg), 0) AS wt,
        COALESCE(SUM(fine_weight_delta_mg), 0) AS fine_wt
      FROM stock_movements
      WHERE business_id = ?
      GROUP BY stock_bucket
    ''',
      [businessId],
    );

    final map = <StockBucket, StockBalance>{
      for (final bucket in StockBucket.values)
        bucket: StockBalance(
          bucket: bucket,
          quantity: 0,
          weightMg: 0,
          fineWeightMg: 0,
        ),
    };
    for (final row in rows) {
      final bucket = StockBucket.fromDb(row['stock_bucket'] as String?);
      map[bucket] = StockBalance(
        bucket: bucket,
        quantity: row['qty'] as int? ?? 0,
        weightMg: row['wt'] as int? ?? 0,
        fineWeightMg: row['fine_wt'] as int? ?? 0,
      );
    }
    return map;
  }

  Future<List<StockBalance>> getFinishedStockByProduct({
    required String businessId,
  }) async {
    final rows = await _database.raw.rawQuery(
      '''
      SELECT
        sm.product_id,
        p.name AS product_name,
        COALESCE(SUM(sm.quantity_delta), 0) AS qty,
        COALESCE(SUM(sm.weight_delta_mg), 0) AS wt,
        COALESCE(SUM(sm.fine_weight_delta_mg), 0) AS fine_wt
      FROM stock_movements sm
      LEFT JOIN products p ON p.id = sm.product_id AND p.business_id = sm.business_id
      WHERE sm.business_id = ? AND sm.stock_bucket = 'finished_goods'
      GROUP BY sm.product_id
      HAVING qty != 0 OR wt != 0
      ORDER BY p.name COLLATE NOCASE ASC
    ''',
      [businessId],
    );
    return [
      for (final r in rows)
        StockBalance(
          bucket: StockBucket.finishedGoods,
          productId: r['product_id'] as String?,
          productName: (r['product_name'] as String?) ?? 'General Finished',
          quantity: r['qty'] as int? ?? 0,
          weightMg: r['wt'] as int? ?? 0,
          fineWeightMg: r['fine_wt'] as int? ?? 0,
        ),
    ];
  }

  Future<List<StockMovement>> listMovements({
    required String businessId,
    StockBucket? bucket,
    String? productId,
    int limit = 200,
  }) async {
    final whereParts = <String>['sm.business_id = ?'];
    final args = <Object?>[businessId];
    if (bucket != null) {
      whereParts.add('sm.stock_bucket = ?');
      args.add(bucket.dbValue);
    }
    if (productId != null && productId.isNotEmpty) {
      whereParts.add('sm.product_id = ?');
      args.add(productId);
    }
    args.add(limit);

    final rows = await _database.raw.rawQuery('''
      SELECT sm.*, p.name AS product_name
      FROM stock_movements sm
      LEFT JOIN products p ON p.id = sm.product_id AND p.business_id = sm.business_id
      WHERE ${whereParts.join(' AND ')}
      ORDER BY sm.movement_date DESC, sm.created_at DESC
      LIMIT ?
    ''', args);

    return rows.map(StockMovement.fromMap).toList();
  }

  Future<StockMovement> postMovement(
    PostStockMovementInput input, {
    String? actorProfileId,
  }) async {
    return _database.transaction(
      (txn) => postMovementInTxn(txn, input, actorProfileId: actorProfileId),
    );
  }

  /// Posts a stock movement inside an existing SQLite transaction so callers
  /// (e.g., manufacturing completion) stay fully atomic.
  Future<StockMovement> postMovementInTxn(
    Transaction txn,
    PostStockMovementInput input, {
    String? actorProfileId,
  }) async {
    if (input.quantity < 0 || input.weightMg < 0) {
      throw ArgumentError('Stock movement quantity and weight must be >= 0.');
    }
    if (input.quantity == 0 && input.weightMg == 0) {
      throw ArgumentError('Quantity or weight must be greater than zero.');
    }
    if (input.stockBucket == StockBucket.customerFineSilver) {
      throw StateError(
        'Customer fine silver movements are managed in Phase 4.',
      );
    }
    if (input.movementType == StockMovementType.adjustment &&
        (input.notes == null || input.notes!.trim().isEmpty)) {
      throw ArgumentError('A reason/note is required for manual adjustments.');
    }

    final settingsRows = await txn.query(
      'business_settings',
      columns: ['allow_negative_stock_override', 'rounding_policy'],
      where: 'business_id = ?',
      whereArgs: [input.businessId],
      limit: 1,
    );
    final allowOverride =
        settingsRows.isNotEmpty &&
        (settingsRows.first['allow_negative_stock_override'] as int? ?? 0) == 1;
    final rounding = RoundingPolicy.fromDb(
      settingsRows.isEmpty
          ? null
          : settingsRows.first['rounding_policy'] as String?,
    );

    final sign = input.direction == MovementDirection.stockOut ? -1 : 1;
    final qtyDelta = input.quantity * sign;
    final wtDeltaMg = input.weightMg * sign;

    int fineAbsMg = 0;
    if (input.touchScaled != null && input.weightMg > 0) {
      fineAbsMg = SilverCalculator.calculateFineWeight(
        grossWeight: Weight.fromMilligrams(input.weightMg),
        touch: Touch.fromScaled(input.touchScaled!),
        policy: rounding,
      ).milligrams;
    }
    final fineDeltaMg = fineAbsMg * sign;

    // Negative stock check (`STOCK-05`).
    if (sign < 0) {
      final balRows = await txn.rawQuery(
        input.productId == null
            ? '''
              SELECT COALESCE(SUM(weight_delta_mg), 0) AS wt, COALESCE(SUM(quantity_delta), 0) AS qty
              FROM stock_movements
              WHERE business_id = ? AND stock_bucket = ? AND product_id IS NULL
            '''
            : '''
              SELECT COALESCE(SUM(weight_delta_mg), 0) AS wt, COALESCE(SUM(quantity_delta), 0) AS qty
              FROM stock_movements
              WHERE business_id = ? AND stock_bucket = ? AND product_id = ?
            ''',
        input.productId == null
            ? [input.businessId, input.stockBucket.dbValue]
            : [input.businessId, input.stockBucket.dbValue, input.productId],
      );
      final currentWt = balRows.first['wt'] as int? ?? 0;
      final currentQty = balRows.first['qty'] as int? ?? 0;
      final projectedWt = currentWt + wtDeltaMg;
      final projectedQty = currentQty + qtyDelta;

      if (projectedWt < 0 || projectedQty < 0) {
        final hasReason =
            input.overrideReason != null &&
            input.overrideReason!.trim().isNotEmpty;
        if (!allowOverride || !hasReason) {
          throw NegativeStockException(
            allowOverride
                ? 'Negative stock requires an override reason.'
                : 'Negative stock is blocked for ${input.stockBucket.label}. Enable override in Settings with an audit reason if needed.',
          );
        }
      }
    }

    final now = _clock.nowIsoUtc();
    final movement = StockMovement(
      id: _idGenerator.newId(),
      businessId: input.businessId,
      movementDate: input.movementDate,
      stockBucket: input.stockBucket,
      productId: input.productId,
      customerId: input.customerId,
      orderId: input.orderId,
      movementType: input.movementType,
      direction: input.direction,
      quantityDelta: qtyDelta,
      weightDeltaMg: wtDeltaMg,
      touchScaled: input.touchScaled,
      fineWeightDeltaMg: fineDeltaMg,
      sourceType: input.sourceType,
      sourceId: input.sourceId,
      reversalOfId: input.reversalOfId,
      overrideReason: _nullIfEmpty(input.overrideReason),
      notes: _nullIfEmpty(input.notes),
      idempotencyKey: input.idempotencyKey ?? _idGenerator.newId(),
      createdBy: actorProfileId,
      createdAt: now,
    );

    await txn.insert('stock_movements', movement.toMap());
    final deviceCode = await _getDeviceCode(txn);

    await _mutationRecorder.enqueueOutbox(
      txn,
      businessId: input.businessId,
      entityType: 'stock_movements',
      entityId: movement.id,
      operation: 'insert',
      payload: movement.toMap(),
      idempotencyKey: movement.idempotencyKey,
    );

    if (movement.overrideReason != null ||
        movement.movementType == StockMovementType.adjustment ||
        movement.movementType == StockMovementType.reversal) {
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action: movement.overrideReason != null
            ? 'negative_stock_override'
            : 'stock_${movement.movementType.dbValue}',
        entityType: 'stock_movements',
        entityId: movement.id,
        after: movement.toMap(),
        reason: movement.overrideReason ?? movement.notes,
        deviceCode: deviceCode,
      );
    }

    return movement;
  }

  /// Appends an opposing reversal movement without deleting original history.
  Future<StockMovement> reverseMovement({
    required String businessId,
    required String movementId,
    required String reason,
    String? actorProfileId,
  }) async {
    if (reason.trim().isEmpty) {
      throw ArgumentError('A reason is required to reverse a stock movement.');
    }

    return _database.transaction((txn) async {
      final rows = await txn.query(
        'stock_movements',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, movementId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Stock movement not found in active business.');
      }
      final original = StockMovement.fromMap(rows.first);
      if (original.reversalOfId != null) {
        throw StateError('A reversal entry cannot be reversed again.');
      }

      final reversedDirection = original.direction == MovementDirection.stockIn
          ? MovementDirection.stockOut
          : MovementDirection.stockIn;

      return postMovementInTxn(
        txn,
        PostStockMovementInput(
          businessId: businessId,
          movementDate: _clock.nowIsoUtc().substring(0, 10),
          stockBucket: original.stockBucket,
          productId: original.productId,
          customerId: original.customerId,
          orderId: original.orderId,
          movementType: StockMovementType.reversal,
          direction: reversedDirection,
          quantity: original.quantityDelta.abs(),
          weightMg: original.weightDeltaMg.abs(),
          touchScaled: original.touchScaled,
          sourceType: 'reversal',
          sourceId: original.id,
          reversalOfId: original.id,
          notes: reason.trim(),
          overrideReason: reason.trim(),
        ),
        actorProfileId: actorProfileId,
      );
    });
  }

  Future<String?> _getDeviceCode(Transaction txn) async {
    final rows = await txn.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [AppSettingsKeys.deviceSeriesCode],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  String? _nullIfEmpty(String? raw) {
    final v = raw?.trim();
    return (v == null || v.isEmpty) ? null : v;
  }
}
