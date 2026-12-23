import 'dart:convert';

import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/repositories/sqlite_audit_repository.dart';
import '../../../core/database/repositories/sqlite_sequence_repository.dart';
import '../../../core/sync/sync_outbox_helper.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_models.dart';
import '../domain/order_calculator.dart';
import '../domain/order_models.dart';
import '../domain/order_repository.dart';

final class SqliteOrderRepository implements OrderRepository {
  SqliteOrderRepository(this._db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<List<WholesaleOrder>> listOrders({
    required String businessId,
    String searchQuery = '',
    OrderStatusFilter statusFilter = OrderStatusFilter.all,
    OrderSortOption sortOption = OrderSortOption.dateDesc,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    final whereClauses = <String>['o.business_id = ?', 'o.is_deleted = 0'];
    final args = <Object?>[businessId];

    if (statusFilter != OrderStatusFilter.all) {
      whereClauses.add('o.status = ?');
      args.add(statusFilter.name);
    }

    final q = searchQuery.trim();
    if (q.isNotEmpty) {
      final like = '%${q.toLowerCase()}%';
      whereClauses.add(
        '(LOWER(o.order_number) LIKE ? OR LOWER(c.name) LIKE ?)',
      );
      args.addAll([like, like]);
    }

    if (fromDate != null) {
      whereClauses.add('o.order_date >= ?');
      args.add(
        DateTime.utc(
          fromDate.year,
          fromDate.month,
          fromDate.day,
        ).toIso8601String(),
      );
    }

    if (toDate != null) {
      whereClauses.add('o.order_date <= ?');
      args.add(
        DateTime.utc(
          toDate.year,
          toDate.month,
          toDate.day,
          23,
          59,
          59,
        ).toIso8601String(),
      );
    }

    final orderBy = switch (sortOption) {
      OrderSortOption.dateDesc => 'o.order_date DESC, o.created_at DESC',
      OrderSortOption.dateAsc => 'o.order_date ASC, o.created_at ASC',
      OrderSortOption.valueHigh =>
        'o.order_total_paise DESC, o.order_date DESC',
      OrderSortOption.valueLow => 'o.order_total_paise ASC, o.order_date DESC',
    };

    final rows = await _db.rawQuery('''
      SELECT o.*, c.name AS customer_name, rl.lock_number AS lock_number
      FROM orders o
      JOIN customers c
        ON c.business_id = o.business_id AND c.id = o.customer_id
      LEFT JOIN rate_locks rl
        ON rl.business_id = o.business_id AND rl.id = o.rate_lock_id
      WHERE ${whereClauses.join(' AND ')}
      ORDER BY $orderBy
      ''', args);

    return rows.map(WholesaleOrder.fromMap).toList();
  }

  @override
  Future<WholesaleOrder?> getOrderById({
    required String businessId,
    required String orderId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT o.*, c.name AS customer_name, rl.lock_number AS lock_number
      FROM orders o
      JOIN customers c
        ON c.business_id = o.business_id AND c.id = o.customer_id
      LEFT JOIN rate_locks rl
        ON rl.business_id = o.business_id AND rl.id = o.rate_lock_id
      WHERE o.business_id = ? AND o.id = ? AND o.is_deleted = 0
      LIMIT 1
      ''',
      [businessId, orderId],
    );
    if (rows.isEmpty) return null;

    final itemRows = await _db.query(
      'order_items',
      where: 'business_id = ? AND order_id = ?',
      whereArgs: [businessId, orderId],
      orderBy: 'created_at ASC, id ASC',
    );
    final historyRows = await _db.query(
      'order_status_history',
      where: 'business_id = ? AND order_id = ?',
      whereArgs: [businessId, orderId],
      orderBy: 'changed_at ASC, id ASC',
    );

    return WholesaleOrder.fromMap(
      rows.first,
      items: itemRows.map(OrderLineItem.fromMap).toList(),
      statusHistory: historyRows.map(OrderStatusChange.fromMap).toList(),
    );
  }

  @override
  Future<WholesaleOrder> createOrder({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required OrderInput input,
    required bool confirmImmediately,
    String? actorProfileId,
    String? deviceId,
  }) async {
    _validateOrderInput(input);
    final now = DateTime.now().toUtc().toIso8601String();
    final orderId = _uuid.v4();
    final fiscalYear = includeFiscalYear
        ? _computeFiscalYearCode(input.orderDate)
        : '';

    final sellingPerKg = OrderCalculator.resolveSellingRatePerKg(
      baseRatePaisePerKg: input.baseRatePaisePerKg,
      markupPctX10000: input.markupPctX10000,
      rounding: input.roundingMode,
      isManualOverride: input.isManualRateOverride,
      overrideSellingRatePaisePerKg: input.overrideSellingRatePaisePerKg,
    );
    final totals = OrderCalculator.calculateTotals(
      sellingRatePerKg: sellingPerKg,
      items: input.items,
      rounding: input.roundingMode,
    );

    await _db.transaction((txn) async {
      final customerSnapshot = await _loadCustomerSnapshot(
        txn,
        businessId: businessId,
        customerId: input.customerId,
      );

      final orderNumber = await allocateDocumentNumberInTransaction(
        txn,
        businessId: businessId,
        docType: DocumentType.order,
        deviceCode: deviceCode,
        fiscalYear: fiscalYear,
        uuid: _uuid,
      );

      String? rateLockId;
      String? lockedAt;
      String? confirmedAt;
      String? confirmedBy;
      if (confirmImmediately) {
        confirmedAt = now;
        confirmedBy = actorProfileId;
        lockedAt = now;
        rateLockId = await _createRateLockInTransaction(
          txn,
          businessId: businessId,
          orderNumber: orderNumber,
          customerId: input.customerId,
          silverRateId: input.silverRateId,
          baseRatePaisePerKg: input.baseRatePaisePerKg,
          markupPctX10000: input.markupPctX10000,
          sellingRatePerKg: sellingPerKg.paisePerKg,
          sellingRatePerGram: totals.sellingRatePerGram.microInrPerG,
          fineRateMicroInrPerG: input.fineRateMicroInrPerG,
          rateSource: input.rateSource,
          rateEffectiveAt: input.rateEffectiveAt.toUtc().toIso8601String(),
          lockedAt: now,
          roundingMode: input.roundingMode.dbValue,
          isManualOverride: input.isManualRateOverride,
          overrideReason: input.rateOverrideReason,
          coveredWeightMg: totals.totalWeightMg,
          coveredValuePaise: totals.orderTotalPaise,
          actorProfileId: actorProfileId,
          deviceId: deviceId,
        );
      }

      final orderPayload = <String, Object?>{
        'id': orderId,
        'business_id': businessId,
        'order_number': orderNumber,
        'customer_id': input.customerId,
        'customer_snapshot_json': jsonEncode(customerSnapshot),
        'order_date': input.orderDate.toUtc().toIso8601String(),
        'expected_completion_date': input.expectedCompletionDate
            ?.toUtc()
            .toIso8601String(),
        'status': confirmImmediately ? 'confirmed' : 'draft',
        'rate_policy': input.ratePolicy.dbValue,
        'silver_rate_id': Validators.nullIfBlank(input.silverRateId),
        'rate_lock_id': rateLockId,
        'applied_base_rate_paise_per_kg': input.baseRatePaisePerKg,
        'applied_markup_pct_x10000': input.markupPctX10000,
        'applied_selling_rate_paise_per_kg': sellingPerKg.paisePerKg,
        'applied_selling_rate_micro_inr_per_g':
            totals.sellingRatePerGram.microInrPerG,
        'applied_fine_rate_micro_inr_per_g': input.fineRateMicroInrPerG,
        'rate_source': input.rateSource.trim(),
        'rate_effective_at': input.rateEffectiveAt.toUtc().toIso8601String(),
        'rate_locked_at': lockedAt,
        'rounding_mode': input.roundingMode.dbValue,
        'is_manual_rate_override': input.isManualRateOverride ? 1 : 0,
        'rate_override_reason': Validators.nullIfBlank(
          input.rateOverrideReason,
        ),
        'total_quantity': totals.totalQuantity,
        'total_weight_mg': totals.totalWeightMg,
        'subtotal_paise': totals.subtotalPaise,
        'order_total_paise': totals.orderTotalPaise,
        'customer_instructions': Validators.nullIfBlank(
          input.customerInstructions,
        ),
        'internal_notes': Validators.nullIfBlank(input.internalNotes),
        'confirmed_at': confirmedAt,
        'confirmed_by': confirmedBy,
        'created_at': now,
        'updated_at': now,
        'created_by': actorProfileId,
        'updated_by': actorProfileId,
        'row_version': 1,
        'sync_status': 'pending',
        'is_deleted': 0,
      };
      await txn.insert('orders', orderPayload);

      await _insertOrderItems(
        txn,
        businessId: businessId,
        orderId: orderId,
        items: input.items,
        sellingRatePerGram: totals.sellingRatePerGram,
        roundingMode: input.roundingMode,
        now: now,
        actorProfileId: actorProfileId,
      );

      await _insertStatusHistory(
        txn,
        businessId: businessId,
        orderId: orderId,
        fromStatus: null,
        toStatus: confirmImmediately ? 'confirmed' : 'draft',
        reason: confirmImmediately ? 'Created and confirmed' : 'Draft created',
        changedBy: actorProfileId,
        deviceId: deviceId,
        changedAt: now,
      );

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'orders',
        entityId: orderId,
        operation: 'insert',
        payload: orderPayload,
        uuid: _uuid,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: confirmImmediately ? 'order.confirmed' : 'order.created',
        entityType: 'orders',
        entityId: orderId,
        after: {
          'order_number': orderNumber,
          'customer_id': input.customerId,
          'order_total_paise': totals.orderTotalPaise,
          'selling_rate_paise_per_kg': sellingPerKg.paisePerKg,
          'markup_pct_x10000': input.markupPctX10000,
          'is_manual_override': input.isManualRateOverride,
          'rate_lock_id': rateLockId,
        },
        reason: input.rateOverrideReason,
      );
      if (input.isManualRateOverride) {
        await insertAuditLog(
          txn,
          uuid: _uuid,
          businessId: businessId,
          actorProfileId: actorProfileId,
          deviceId: deviceId,
          action: 'order.manual_rate_override',
          entityType: 'orders',
          entityId: orderId,
          after: {
            'base_rate_paise_per_kg': input.baseRatePaisePerKg,
            'override_selling_rate_paise_per_kg': sellingPerKg.paisePerKg,
          },
          reason: input.rateOverrideReason,
        );
      }
    });

    final created = await getOrderById(
      businessId: businessId,
      orderId: orderId,
    );
    if (created == null) {
      throw StateError('Created order could not be reloaded.');
    }
    return created;
  }

  @override
  Future<WholesaleOrder> updateDraftOrder({
    required String businessId,
    required String orderId,
    required OrderInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    _validateOrderInput(input);
    final now = DateTime.now().toUtc().toIso8601String();

    final sellingPerKg = OrderCalculator.resolveSellingRatePerKg(
      baseRatePaisePerKg: input.baseRatePaisePerKg,
      markupPctX10000: input.markupPctX10000,
      rounding: input.roundingMode,
      isManualOverride: input.isManualRateOverride,
      overrideSellingRatePaisePerKg: input.overrideSellingRatePaisePerKg,
    );
    final totals = OrderCalculator.calculateTotals(
      sellingRatePerKg: sellingPerKg,
      items: input.items,
      rounding: input.roundingMode,
    );

    await _db.transaction((txn) async {
      final rows = await txn.query(
        'orders',
        where: 'business_id = ? AND id = ? AND is_deleted = 0',
        whereArgs: [businessId, orderId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw ArgumentError('Order not found in active business.');
      }
      final existing = rows.first;
      if (existing['status'] != 'draft') {
        throw StateError(
          'Only draft orders can be edited directly. Confirmed orders are locked.',
        );
      }

      final customerSnapshot = await _loadCustomerSnapshot(
        txn,
        businessId: businessId,
        customerId: input.customerId,
      );
      final nextVersion = (existing['row_version'] as int? ?? 1) + 1;

      final updates = <String, Object?>{
        'customer_id': input.customerId,
        'customer_snapshot_json': jsonEncode(customerSnapshot),
        'order_date': input.orderDate.toUtc().toIso8601String(),
        'expected_completion_date': input.expectedCompletionDate
            ?.toUtc()
            .toIso8601String(),
        'rate_policy': input.ratePolicy.dbValue,
        'silver_rate_id': Validators.nullIfBlank(input.silverRateId),
        'applied_base_rate_paise_per_kg': input.baseRatePaisePerKg,
        'applied_markup_pct_x10000': input.markupPctX10000,
        'applied_selling_rate_paise_per_kg': sellingPerKg.paisePerKg,
        'applied_selling_rate_micro_inr_per_g':
            totals.sellingRatePerGram.microInrPerG,
        'applied_fine_rate_micro_inr_per_g': input.fineRateMicroInrPerG,
        'rate_source': input.rateSource.trim(),
        'rate_effective_at': input.rateEffectiveAt.toUtc().toIso8601String(),
        'rounding_mode': input.roundingMode.dbValue,
        'is_manual_rate_override': input.isManualRateOverride ? 1 : 0,
        'rate_override_reason': Validators.nullIfBlank(
          input.rateOverrideReason,
        ),
        'total_quantity': totals.totalQuantity,
        'total_weight_mg': totals.totalWeightMg,
        'subtotal_paise': totals.subtotalPaise,
        'order_total_paise': totals.orderTotalPaise,
        'customer_instructions': Validators.nullIfBlank(
          input.customerInstructions,
        ),
        'internal_notes': Validators.nullIfBlank(input.internalNotes),
        'updated_at': now,
        'updated_by': actorProfileId,
        'row_version': nextVersion,
        'sync_status': 'pending',
      };

      await txn.update(
        'orders',
        updates,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, orderId],
      );

      // Replace draft lines atomically inside the same transaction
      await txn.delete(
        'order_items',
        where: 'business_id = ? AND order_id = ?',
        whereArgs: [businessId, orderId],
      );
      await _insertOrderItems(
        txn,
        businessId: businessId,
        orderId: orderId,
        items: input.items,
        sellingRatePerGram: totals.sellingRatePerGram,
        roundingMode: input.roundingMode,
        now: now,
        actorProfileId: actorProfileId,
      );

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'orders',
        entityId: orderId,
        operation: 'update',
        payload: {'id': orderId, 'business_id': businessId, ...updates},
        uuid: _uuid,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'order.draft_edited',
        entityType: 'orders',
        entityId: orderId,
        before: {'order_total_paise': existing['order_total_paise']},
        after: {
          'order_total_paise': totals.orderTotalPaise,
          'selling_rate_paise_per_kg': sellingPerKg.paisePerKg,
        },
      );
    });

    final updated = await getOrderById(
      businessId: businessId,
      orderId: orderId,
    );
    if (updated == null) {
      throw StateError('Updated order could not be reloaded.');
    }
    return updated;
  }

  @override
  Future<WholesaleOrder> confirmOrder({
    required String businessId,
    required String orderId,
    required String deviceCode,
    required bool includeFiscalYear,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final rows = await txn.query(
        'orders',
        where: 'business_id = ? AND id = ? AND is_deleted = 0',
        whereArgs: [businessId, orderId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw ArgumentError('Order not found in active business.');
      }
      final existing = rows.first;
      if (existing['status'] != 'draft') {
        throw StateError('Only draft orders can be confirmed.');
      }
      final itemCountRows = await txn.rawQuery(
        'SELECT COUNT(*) AS cnt FROM order_items WHERE business_id = ? AND order_id = ?',
        [businessId, orderId],
      );
      if (((itemCountRows.first['cnt'] as int?) ?? 0) == 0) {
        throw ArgumentError('Cannot confirm an order without product lines.');
      }

      final baseRate = existing['applied_base_rate_paise_per_kg'] as int?;
      final sellingKg = existing['applied_selling_rate_paise_per_kg'] as int?;
      final sellingGram =
          existing['applied_selling_rate_micro_inr_per_g'] as int?;
      if (baseRate == null || sellingKg == null || sellingGram == null) {
        throw StateError('Order does not have a valid rate snapshot to lock.');
      }

      final rateLockId = await _createRateLockInTransaction(
        txn,
        businessId: businessId,
        orderNumber: existing['order_number']! as String,
        customerId: existing['customer_id']! as String,
        silverRateId: existing['silver_rate_id'] as String?,
        baseRatePaisePerKg: baseRate,
        markupPctX10000: existing['applied_markup_pct_x10000'] as int? ?? 0,
        sellingRatePerKg: sellingKg,
        sellingRatePerGram: sellingGram,
        fineRateMicroInrPerG:
            existing['applied_fine_rate_micro_inr_per_g'] as int?,
        rateSource: existing['rate_source'] as String? ?? 'manual',
        rateEffectiveAt: existing['rate_effective_at'] as String? ?? now,
        lockedAt: now,
        roundingMode: existing['rounding_mode'] as String? ?? 'half_up',
        isManualOverride:
            (existing['is_manual_rate_override'] as int? ?? 0) == 1,
        overrideReason: existing['rate_override_reason'] as String?,
        coveredWeightMg: existing['total_weight_mg'] as int? ?? 0,
        coveredValuePaise: existing['order_total_paise'] as int? ?? 0,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
      );

      final nextVersion = (existing['row_version'] as int? ?? 1) + 1;
      final updates = <String, Object?>{
        'status': 'confirmed',
        'rate_lock_id': rateLockId,
        'rate_locked_at': now,
        'confirmed_at': now,
        'confirmed_by': actorProfileId,
        'updated_at': now,
        'updated_by': actorProfileId,
        'row_version': nextVersion,
        'sync_status': 'pending',
      };

      await txn.update(
        'orders',
        updates,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, orderId],
      );

      await _insertStatusHistory(
        txn,
        businessId: businessId,
        orderId: orderId,
        fromStatus: 'draft',
        toStatus: 'confirmed',
        reason: 'Rate locked and order confirmed',
        changedBy: actorProfileId,
        deviceId: deviceId,
        changedAt: now,
      );

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'orders',
        entityId: orderId,
        operation: 'update',
        payload: {'id': orderId, 'business_id': businessId, ...updates},
        uuid: _uuid,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'order.confirmed',
        entityType: 'orders',
        entityId: orderId,
        before: {'status': 'draft'},
        after: {
          'status': 'confirmed',
          'rate_lock_id': rateLockId,
          'selling_rate_paise_per_kg': sellingKg,
        },
      );
    });

    final confirmed = await getOrderById(
      businessId: businessId,
      orderId: orderId,
    );
    if (confirmed == null) {
      throw StateError('Confirmed order could not be reloaded.');
    }
    return confirmed;
  }

  @override
  Future<WholesaleOrder> cancelOrder({
    required String businessId,
    required String orderId,
    required String reason,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final trimmedReason = reason.trim();
    if (trimmedReason.isEmpty) {
      throw ArgumentError('Cancellation reason is required.');
    }
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final rows = await txn.query(
        'orders',
        where: 'business_id = ? AND id = ? AND is_deleted = 0',
        whereArgs: [businessId, orderId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw ArgumentError('Order not found in active business.');
      }
      final existing = rows.first;
      final currentStatus = existing['status']! as String;
      if (currentStatus == 'cancelled') {
        throw StateError('Order is already cancelled.');
      }

      final rateLockId = existing['rate_lock_id'] as String?;
      if (rateLockId != null) {
        await txn.update(
          'rate_locks',
          {
            'status': 'cancelled',
            'updated_at': now,
            'updated_by': actorProfileId,
            'sync_status': 'pending',
          },
          where: 'business_id = ? AND id = ?',
          whereArgs: [businessId, rateLockId],
        );
      }

      final nextVersion = (existing['row_version'] as int? ?? 1) + 1;
      final updates = <String, Object?>{
        'status': 'cancelled',
        'cancelled_at': now,
        'cancelled_by': actorProfileId,
        'cancellation_reason': trimmedReason,
        'updated_at': now,
        'updated_by': actorProfileId,
        'row_version': nextVersion,
        'sync_status': 'pending',
      };
      await txn.update(
        'orders',
        updates,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, orderId],
      );

      await _insertStatusHistory(
        txn,
        businessId: businessId,
        orderId: orderId,
        fromStatus: currentStatus,
        toStatus: 'cancelled',
        reason: trimmedReason,
        changedBy: actorProfileId,
        deviceId: deviceId,
        changedAt: now,
      );

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'orders',
        entityId: orderId,
        operation: 'update',
        payload: {'id': orderId, 'business_id': businessId, ...updates},
        uuid: _uuid,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'order.cancelled',
        entityType: 'orders',
        entityId: orderId,
        before: {'status': currentStatus},
        after: {'status': 'cancelled'},
        reason: trimmedReason,
      );
    });

    final cancelled = await getOrderById(
      businessId: businessId,
      orderId: orderId,
    );
    if (cancelled == null) {
      throw StateError('Cancelled order could not be reloaded.');
    }
    return cancelled;
  }

  Future<Map<String, Object?>> _loadCustomerSnapshot(
    DatabaseExecutor txn, {
    required String businessId,
    required String customerId,
  }) async {
    final rows = await txn.query(
      'customers',
      where: 'business_id = ? AND id = ? AND is_deleted = 0',
      whereArgs: [businessId, customerId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw ArgumentError(
        'Selected customer does not belong to this business.',
      );
    }
    final c = rows.first;
    return {
      'id': c['id'],
      'name': c['name'],
      'contact_person': c['contact_person'],
      'phone': c['phone'],
      'gstin': c['gstin'],
      'city': c['city'],
      'state': c['state'],
    };
  }

  Future<void> _insertOrderItems(
    DatabaseExecutor txn, {
    required String businessId,
    required String orderId,
    required List<OrderLineInput> items,
    required dynamic sellingRatePerGram,
    required dynamic roundingMode,
    required String now,
    String? actorProfileId,
  }) async {
    for (final item in items) {
      final prodRows = await txn.rawQuery(
        '''
        SELECT p.id, p.name, p.sku, c.name AS category_name
        FROM products p
        JOIN product_categories c
          ON c.business_id = p.business_id AND c.id = p.category_id
        WHERE p.business_id = ? AND p.id = ? AND p.is_deleted = 0
        LIMIT 1
        ''',
        [businessId, item.productId],
      );
      if (prodRows.isEmpty) {
        throw ArgumentError(
          'Selected product does not belong to this business.',
        );
      }
      final p = prodRows.first;

      final calculated = OrderCalculator.calculateLine(
        line: item,
        sellingRatePerGram: sellingRatePerGram,
        rounding: roundingMode,
      );

      final itemId = _uuid.v4();
      final itemPayload = <String, Object?>{
        'id': itemId,
        'business_id': businessId,
        'order_id': orderId,
        'product_id': item.productId,
        'product_name_snapshot': p['name'],
        'sku_snapshot': p['sku'],
        'category_name_snapshot': p['category_name'],
        'quantity': item.quantity,
        'gross_weight_mg': item.grossWeightMg,
        'touch_x100': item.touchX100,
        'fine_weight_mg': calculated.fineWeightMg,
        'pricing_basis': item.pricingBasis.dbValue,
        'applied_rate_micro_inr_per_g': calculated.appliedRateMicroInrPerG,
        'unit_price_paise': item.unitPricePaise,
        'line_total_paise': calculated.lineTotalPaise,
        'notes': Validators.nullIfBlank(item.notes),
        'created_at': now,
        'updated_at': now,
        'created_by': actorProfileId,
        'updated_by': actorProfileId,
        'row_version': 1,
        'sync_status': 'pending',
      };
      await txn.insert('order_items', itemPayload);
    }
  }

  Future<String> _createRateLockInTransaction(
    DatabaseExecutor txn, {
    required String businessId,
    required String orderNumber,
    required String customerId,
    required String? silverRateId,
    required int baseRatePaisePerKg,
    required int markupPctX10000,
    required int sellingRatePerKg,
    required int sellingRatePerGram,
    required int? fineRateMicroInrPerG,
    required String rateSource,
    required String rateEffectiveAt,
    required String lockedAt,
    required String roundingMode,
    required bool isManualOverride,
    required String? overrideReason,
    required int coveredWeightMg,
    required int coveredValuePaise,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final lockId = _uuid.v4();
    // Derived uniquely from order_number without consuming an extra sequence number.
    final lockNumber = 'RLK-$orderNumber';
    final payload = <String, Object?>{
      'id': lockId,
      'business_id': businessId,
      'lock_number': lockNumber,
      'customer_id': customerId,
      'metal': 'silver',
      'purity_benchmark': '999',
      'silver_rate_id': Validators.nullIfBlank(silverRateId),
      'base_rate_paise_per_kg': baseRatePaisePerKg,
      'markup_pct_x10000': markupPctX10000,
      'locked_rate_paise_per_kg': sellingRatePerKg,
      'locked_rate_micro_inr_per_g': sellingRatePerGram,
      'fine_rate_micro_inr_per_g': fineRateMicroInrPerG,
      'rate_source': rateSource,
      'rate_effective_at': rateEffectiveAt,
      'locked_at': lockedAt,
      'rounding_mode': roundingMode,
      'calculation_version': 'v1',
      'entry_source': isManualOverride
          ? 'manual_override'
          : 'order_confirmation',
      'override_reason': Validators.nullIfBlank(overrideReason),
      'covered_weight_mg': coveredWeightMg,
      'covered_value_paise': coveredValuePaise,
      'remaining_weight_mg': coveredWeightMg,
      'remaining_value_paise': coveredValuePaise,
      'status': 'available',
      'created_at': lockedAt,
      'updated_at': lockedAt,
      'created_by': actorProfileId,
      'updated_by': actorProfileId,
      'row_version': 1,
      'sync_status': 'pending',
    };
    await txn.insert('rate_locks', payload);
    await enqueueOutboxEvent(
      txn,
      businessId: businessId,
      entityType: 'rate_locks',
      entityId: lockId,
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
      action: 'rate_lock.created',
      entityType: 'rate_locks',
      entityId: lockId,
      after: {
        'lock_number': lockNumber,
        'locked_rate_paise_per_kg': sellingRatePerKg,
        'markup_pct_x10000': markupPctX10000,
      },
      reason: overrideReason,
    );
    return lockId;
  }

  Future<void> _insertStatusHistory(
    DatabaseExecutor txn, {
    required String businessId,
    required String orderId,
    required String? fromStatus,
    required String toStatus,
    required String reason,
    String? changedBy,
    String? deviceId,
    required String changedAt,
  }) async {
    await txn.insert('order_status_history', {
      'id': _uuid.v4(),
      'business_id': businessId,
      'order_id': orderId,
      'from_status': fromStatus,
      'to_status': toStatus,
      'reason': reason,
      'changed_by': changedBy,
      'device_id': deviceId,
      'changed_at': changedAt,
      'sync_status': 'pending',
    });
  }

  void _validateOrderInput(OrderInput input) {
    if (input.customerId.trim().isEmpty) {
      throw ArgumentError('Please select a customer.');
    }
    if (input.items.isEmpty) {
      throw ArgumentError('Add at least one product line to the order.');
    }
    if (input.baseRatePaisePerKg <= 0) {
      throw ArgumentError('A valid positive silver market rate is required.');
    }
    if (input.isManualRateOverride) {
      if (input.overrideSellingRatePaisePerKg == null ||
          input.overrideSellingRatePaisePerKg! <= 0) {
        throw ArgumentError('Enter a valid positive override selling rate.');
      }
      if (input.rateOverrideReason == null ||
          input.rateOverrideReason!.trim().isEmpty) {
        throw ArgumentError(
          'A reason is required when manually overriding the selling rate.',
        );
      }
    }
    for (final item in input.items) {
      if (item.productId.trim().isEmpty) {
        throw ArgumentError('Every order line must have a valid product.');
      }
      if (item.quantity <= 0 && item.grossWeightMg <= 0) {
        throw ArgumentError(
          'Each product line must specify quantity or gross weight.',
        );
      }
    }
  }

  /// Indian financial year code (April–March), e.g., Dec 2026 -> `2627`.
  String _computeFiscalYearCode(DateTime date) {
    final startYear = date.month >= 4 ? date.year : date.year - 1;
    final endYear = startYear + 1;
    final s = (startYear % 100).toString().padLeft(2, '0');
    final e = (endYear % 100).toString().padLeft(2, '0');
    return '$s$e';
  }
}
