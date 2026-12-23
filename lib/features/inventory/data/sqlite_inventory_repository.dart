import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/repositories/sqlite_audit_repository.dart';
import '../../../core/security/roles.dart';
import '../../../core/sync/sync_outbox_helper.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/precision_values.dart';
import '../domain/inventory_models.dart';
import '../domain/inventory_repository.dart';

/// Shared transactional helper to calculate fine silver weight in milligrams.
int calculateFineWeightMg({
  required int grossWeightMg,
  required int? touchX100,
  RoundingMode rounding = RoundingMode.halfUp,
}) {
  if (touchX100 == null) return grossWeightMg;
  final touch = TouchX100(touchX100);
  return WeightMg(
    grossWeightMg,
  ).fineWeight(touch, rounding: rounding).milligrams;
}

/// Shared transactional helper that appends a stock movement AFTER enforcing
/// negative-stock protection (owner-only override with mandatory reason).
Future<String> insertStockMovementInTransaction(
  DatabaseExecutor txn, {
  required String businessId,
  required String stockItemId,
  required StockBucket stockBucket,
  required StockMovementType movementType,
  String? productId,
  required int quantityDelta,
  required int grossWeightDeltaMg,
  int? touchX100,
  required int fineWeightDeltaMg,
  required String sourceType,
  String? sourceId,
  String? reason,
  String? notes,
  required BusinessRole actorRole,
  bool allowOwnerNegativeOverride = false,
  String? overrideReason,
  String? actorProfileId,
  String? deviceId,
  Uuid uuid = const Uuid(),
}) async {
  // Check current available stock before allowing a downward movement.
  if (grossWeightDeltaMg < 0 || quantityDelta < 0) {
    final balRows = await txn.rawQuery(
      '''
      SELECT
        COALESCE(SUM(quantity_delta), 0) AS qty,
        COALESCE(SUM(gross_weight_delta_mg), 0) AS gross_mg
      FROM stock_movements
      WHERE business_id = ? AND stock_item_id = ?
      ''',
      [businessId, stockItemId],
    );
    final currentQty = (balRows.first['qty'] as int?) ?? 0;
    final currentGross = (balRows.first['gross_mg'] as int?) ?? 0;

    final nextQty = currentQty + quantityDelta;
    final nextGross = currentGross + grossWeightDeltaMg;

    final wouldGoNegative = nextGross < 0 || nextQty < 0;
    if (wouldGoNegative) {
      if (!actorRole.canOverrideNegativeStock) {
        throw StateError(
          'Insufficient stock. Negative stock is blocked and only the business owner can override it.',
        );
      }
      if (!allowOwnerNegativeOverride ||
          overrideReason == null ||
          overrideReason.trim().isEmpty) {
        throw StateError(
          'Insufficient stock (available: ${WeightMg(currentGross).formatGrams(trimTrailingZeros: true)}). '
          'Provide an owner override reason to proceed.',
        );
      }
    }
  }

  final now = DateTime.now().toUtc().toIso8601String();
  final movementId = uuid.v4();
  final payload = <String, Object?>{
    'id': movementId,
    'business_id': businessId,
    'stock_item_id': stockItemId,
    'movement_date': now,
    'stock_bucket': stockBucket.dbValue,
    'movement_type': movementType.dbValue,
    'product_id': Validators.nullIfBlank(productId),
    'quantity_delta': quantityDelta,
    'gross_weight_delta_mg': grossWeightDeltaMg,
    'touch_x100': touchX100,
    'fine_weight_delta_mg': fineWeightDeltaMg,
    'source_type': sourceType,
    'source_id': Validators.nullIfBlank(sourceId),
    'override_reason': Validators.nullIfBlank(overrideReason),
    'reason': Validators.nullIfBlank(reason),
    'notes': Validators.nullIfBlank(notes),
    'device_id': deviceId,
    'created_at': now,
    'created_by': actorProfileId,
    'sync_status': 'pending',
  };

  await txn.insert('stock_movements', payload);
  await enqueueOutboxEvent(
    txn,
    businessId: businessId,
    entityType: 'stock_movements',
    entityId: movementId,
    operation: 'insert',
    payload: payload,
    uuid: uuid,
  );

  if (overrideReason != null && overrideReason.trim().isNotEmpty) {
    await insertAuditLog(
      txn,
      uuid: uuid,
      businessId: businessId,
      actorProfileId: actorProfileId,
      deviceId: deviceId,
      action: 'stock.negative_override',
      entityType: 'stock_movements',
      entityId: movementId,
      after: {
        'stock_item_id': stockItemId,
        'gross_weight_delta_mg': grossWeightDeltaMg,
        'quantity_delta': quantityDelta,
      },
      reason: overrideReason.trim(),
    );
  }

  return movementId;
}

final class SqliteInventoryRepository implements InventoryRepository {
  SqliteInventoryRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<List<StockItemBalance>> listBalances({
    required String businessId,
    StockBucket? bucketFilter,
    String searchQuery = '',
    bool onlyLowStock = false,
    bool onlyOutOfStock = false,
  }) async {
    final whereClauses = <String>['si.business_id = ?'];
    final args = <Object?>[businessId];

    if (bucketFilter != null) {
      whereClauses.add('si.stock_bucket = ?');
      args.add(bucketFilter.dbValue);
    }

    final q = searchQuery.trim();
    if (q.isNotEmpty) {
      final like = '%${q.toLowerCase()}%';
      whereClauses.add(
        '(LOWER(si.item_name) LIKE ? OR LOWER(si.item_code) LIKE ?)',
      );
      args.addAll([like, like]);
    }

    final rows = await _db.rawQuery('''
      SELECT
        si.*,
        c.name AS category_name,
        COALESCE(SUM(sm.quantity_delta), 0) AS available_qty,
        COALESCE(SUM(sm.gross_weight_delta_mg), 0) AS available_gross_mg,
        COALESCE(SUM(sm.fine_weight_delta_mg), 0) AS available_fine_mg
      FROM stock_items si
      LEFT JOIN products p
        ON p.business_id = si.business_id AND p.id = si.product_id
      LEFT JOIN product_categories c
        ON c.business_id = p.business_id AND c.id = p.category_id
      LEFT JOIN stock_movements sm
        ON sm.business_id = si.business_id AND sm.stock_item_id = si.id
      WHERE ${whereClauses.join(' AND ')}
      GROUP BY si.id
      ORDER BY si.stock_bucket ASC, LOWER(si.item_name) ASC
      ''', args);

    var items = rows.map(StockItemBalance.fromMap).toList();
    if (onlyLowStock) {
      items = items.where((i) => i.isLowStock).toList();
    }
    if (onlyOutOfStock) {
      items = items.where((i) => i.isOutOfStock).toList();
    }
    return items;
  }

  @override
  Future<StockItemBalance?> getItemBalance({
    required String businessId,
    required String stockItemId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        si.*,
        c.name AS category_name,
        COALESCE(SUM(sm.quantity_delta), 0) AS available_qty,
        COALESCE(SUM(sm.gross_weight_delta_mg), 0) AS available_gross_mg,
        COALESCE(SUM(sm.fine_weight_delta_mg), 0) AS available_fine_mg
      FROM stock_items si
      LEFT JOIN products p
        ON p.business_id = si.business_id AND p.id = si.product_id
      LEFT JOIN product_categories c
        ON c.business_id = p.business_id AND c.id = p.category_id
      LEFT JOIN stock_movements sm
        ON sm.business_id = si.business_id AND sm.stock_item_id = si.id
      WHERE si.business_id = ? AND si.id = ?
      GROUP BY si.id
      LIMIT 1
      ''',
      [businessId, stockItemId],
    );
    if (rows.isEmpty) return null;
    return StockItemBalance.fromMap(rows.first);
  }

  @override
  Future<List<StockMovementRecord>> listMovements({
    required String businessId,
    required String stockItemId,
  }) async {
    final rows = await _db.query(
      'stock_movements',
      where: 'business_id = ? AND stock_item_id = ?',
      whereArgs: [businessId, stockItemId],
      orderBy: 'movement_date DESC, created_at DESC',
    );
    return rows.map(StockMovementRecord.fromMap).toList();
  }

  @override
  Future<StockItemBalance> createStockItem({
    required String businessId,
    required CreateStockItemInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final code = input.itemCode.trim().toUpperCase();
    final name = input.itemName.trim();
    if (code.isEmpty || name.isEmpty) {
      throw ArgumentError('Item code and name are required.');
    }
    if (input.defaultTouchX100 != null) {
      TouchX100(input.defaultTouchX100!);
    }
    if (input.openingGrossWeightMg < 0 || input.openingQty < 0) {
      throw ArgumentError('Opening stock cannot be negative.');
    }

    final now = DateTime.now().toUtc().toIso8601String();
    final itemId = _uuid.v4();

    try {
      await _db.transaction((txn) async {
        final payload = <String, Object?>{
          'id': itemId,
          'business_id': businessId,
          'stock_bucket': input.stockBucket.dbValue,
          'product_id': Validators.nullIfBlank(input.productId),
          'item_code': code,
          'item_name': name,
          'default_touch_x100': input.defaultTouchX100,
          'low_stock_threshold_mg': input.lowStockThresholdMg,
          'is_active': 1,
          'created_at': now,
          'updated_at': now,
          'created_by': actorProfileId,
          'updated_by': actorProfileId,
          'row_version': 1,
          'sync_status': 'pending',
        };
        await txn.insert('stock_items', payload);

        await enqueueOutboxEvent(
          txn,
          businessId: businessId,
          entityType: 'stock_items',
          entityId: itemId,
          operation: 'insert',
          payload: payload,
          uuid: _uuid,
        );

        if (input.openingGrossWeightMg > 0 || input.openingQty > 0) {
          final fineMg = calculateFineWeightMg(
            grossWeightMg: input.openingGrossWeightMg,
            touchX100: input.defaultTouchX100,
          );
          await insertStockMovementInTransaction(
            txn,
            businessId: businessId,
            stockItemId: itemId,
            stockBucket: input.stockBucket,
            movementType: StockMovementType.openingStock,
            productId: input.productId,
            quantityDelta: input.openingQty,
            grossWeightDeltaMg: input.openingGrossWeightMg,
            touchX100: input.defaultTouchX100,
            fineWeightDeltaMg: fineMg,
            sourceType: 'opening_stock',
            sourceId: itemId,
            reason: input.reason ?? 'Opening stock entry',
            actorRole: BusinessRole.owner,
            actorProfileId: actorProfileId,
            deviceId: deviceId,
            uuid: _uuid,
          );
        }

        await insertAuditLog(
          txn,
          uuid: _uuid,
          businessId: businessId,
          actorProfileId: actorProfileId,
          deviceId: deviceId,
          action: 'stock_item.created',
          entityType: 'stock_items',
          entityId: itemId,
          after: {
            'item_code': code,
            'item_name': name,
            'stock_bucket': input.stockBucket.dbValue,
            'opening_gross_mg': input.openingGrossWeightMg,
          },
        );
      });
    } on DatabaseException catch (e) {
      if (e.isUniqueConstraintError()) {
        throw ArgumentError('Stock item code "$code" already exists.');
      }
      rethrow;
    }

    final loaded = await getItemBalance(
      businessId: businessId,
      stockItemId: itemId,
    );
    if (loaded == null) {
      throw StateError('Created stock item could not be reloaded.');
    }
    return loaded;
  }

  @override
  Future<StockMovementRecord> recordMovement({
    required String businessId,
    required StockAdjustmentInput input,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (input.reason.trim().isEmpty) {
      throw ArgumentError('A reason is required for stock movements.');
    }
    if (input.grossWeightDeltaMg == 0 && input.quantityDelta == 0) {
      throw ArgumentError('Enter a non-zero quantity or weight change.');
    }

    late String movementId;
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'stock_items',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, input.stockItemId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw ArgumentError('Stock item not found in active business.');
      }
      final item = rows.first;
      final bucket = StockBucket.fromDbValue(item['stock_bucket'] as String?);
      final touch = input.touchX100 ?? (item['default_touch_x100'] as int?);
      final fineMg = calculateFineWeightMg(
        grossWeightMg: input.grossWeightDeltaMg,
        touchX100: touch,
      );

      movementId = await insertStockMovementInTransaction(
        txn,
        businessId: businessId,
        stockItemId: input.stockItemId,
        stockBucket: bucket,
        movementType: input.movementType,
        productId: item['product_id'] as String?,
        quantityDelta: input.quantityDelta,
        grossWeightDeltaMg: input.grossWeightDeltaMg,
        touchX100: touch,
        fineWeightDeltaMg: fineMg,
        sourceType: 'manual_adjustment',
        sourceId: input.stockItemId,
        reason: input.reason,
        notes: input.notes,
        actorRole: actorRole,
        allowOwnerNegativeOverride: input.allowOwnerNegativeOverride,
        overrideReason: input.overrideReason,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        uuid: _uuid,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'stock.adjusted',
        entityType: 'stock_movements',
        entityId: movementId,
        after: {
          'stock_item_id': input.stockItemId,
          'movement_type': input.movementType.dbValue,
          'quantity_delta': input.quantityDelta,
          'gross_weight_delta_mg': input.grossWeightDeltaMg,
          'fine_weight_delta_mg': fineMg,
        },
        reason: input.reason,
      );
    });

    final rows = await _db.query(
      'stock_movements',
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, movementId],
      limit: 1,
    );
    return StockMovementRecord.fromMap(rows.first);
  }
}
