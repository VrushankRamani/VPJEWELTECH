import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/document_number_service.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../core/utils/precision.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/order.dart';
import '../../../shared/models/product.dart';
import '../../../shared/models/sync_status.dart';

class OrderItemInput {
  const OrderItemInput({
    required this.productId,
    this.quantity = 0,
    this.targetPieceWeightMg,
    required this.targetGrossWeightMg,
    this.touchScaled,
    this.rateBasis = RateBasis.perGram,
    this.makingChargeMode = MakingChargeMode.perGram,
    this.makingChargePaise = 0,
    this.makingChargeBps = 0,
    this.notes,
  });

  final String productId;
  final int quantity;
  final int? targetPieceWeightMg;
  final int targetGrossWeightMg;
  final int? touchScaled;
  final RateBasis rateBasis;
  final MakingChargeMode makingChargeMode;
  final int makingChargePaise;
  final int makingChargeBps;
  final String? notes;
}

class CreateOrderInput {
  const CreateOrderInput({
    required this.businessId,
    required this.customerId,
    required this.orderDate,
    this.expectedCompletionDate,
    this.rateRuleType = RateRuleType.atBilling,
    this.rateLockId,
    this.agreedBaseRateE4PerG,
    this.agreedMarkupBps,
    this.agreedSellingRateE4PerG,
    this.notes,
    required this.items,
  });

  final String businessId;
  final String customerId;
  final String orderDate;
  final String? expectedCompletionDate;
  final RateRuleType rateRuleType;
  final String? rateLockId;
  final int? agreedBaseRateE4PerG;
  final int? agreedMarkupBps;
  final int? agreedSellingRateE4PerG;
  final String? notes;
  final List<OrderItemInput> items;
}

class SqliteOrderRepository {
  SqliteOrderRepository({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
    this._documentNumbers = const DocumentNumberService(),
  });

  final AppDatabase _database;
  final IdGenerator _idGenerator;
  final AppClock _clock;
  final LocalMutationRecorder _mutationRecorder;
  final DocumentNumberService _documentNumbers;

  Future<List<CustomerOrder>> listOrders({
    required String businessId,
    String? customerId,
    OrderStatus? status,
    String searchQuery = '',
  }) async {
    final whereParts = <String>['o.business_id = ?'];
    final args = <Object?>[businessId];

    if (customerId != null && customerId.isNotEmpty) {
      whereParts.add('o.customer_id = ?');
      args.add(customerId);
    }
    if (status != null) {
      whereParts.add('o.status = ?');
      args.add(status.dbValue);
    }
    final q = searchQuery.trim();
    if (q.isNotEmpty) {
      final like = '%$q%';
      whereParts.add('(o.order_number LIKE ? OR c.business_name LIKE ?)');
      args.addAll([like, like]);
    }

    final rows = await _database.raw.rawQuery('''
      SELECT o.*, c.business_name AS customer_name
      FROM orders o
      JOIN customers c ON c.id = o.customer_id AND c.business_id = o.business_id
      WHERE ${whereParts.join(' AND ')}
      ORDER BY o.order_date DESC, o.created_at DESC
    ''', args);

    final result = <CustomerOrder>[];
    for (final row in rows) {
      final orderId = row['id']! as String;
      final itemRows = await _database.raw.rawQuery(
        '''
        SELECT oi.*, p.name AS product_name
        FROM order_items oi
        JOIN products p ON p.id = oi.product_id AND p.business_id = oi.business_id
        WHERE oi.business_id = ? AND oi.order_id = ?
        ORDER BY oi.created_at ASC
      ''',
        [businessId, orderId],
      );
      final items = itemRows.map(OrderItem.fromMap).toList();
      result.add(CustomerOrder.fromMap(row, items: items));
    }
    return result;
  }

  Future<CustomerOrder?> getOrderById({
    required String businessId,
    required String orderId,
  }) async {
    final rows = await _database.raw.rawQuery(
      '''
      SELECT o.*, c.business_name AS customer_name
      FROM orders o
      JOIN customers c ON c.id = o.customer_id AND c.business_id = o.business_id
      WHERE o.business_id = ? AND o.id = ?
      LIMIT 1
    ''',
      [businessId, orderId],
    );
    if (rows.isEmpty) return null;

    final itemRows = await _database.raw.rawQuery(
      '''
      SELECT oi.*, p.name AS product_name
      FROM order_items oi
      JOIN products p ON p.id = oi.product_id AND p.business_id = oi.business_id
      WHERE oi.business_id = ? AND oi.order_id = ?
      ORDER BY oi.created_at ASC
    ''',
      [businessId, orderId],
    );
    return CustomerOrder.fromMap(
      rows.first,
      items: itemRows.map(OrderItem.fromMap).toList(),
    );
  }

  Future<CustomerOrder> createOrder(
    CreateOrderInput input, {
    String? actorProfileId,
  }) async {
    if (input.items.isEmpty) {
      throw ArgumentError('Add at least one product line item to the order.');
    }
    if (input.rateRuleType == RateRuleType.rateLock &&
        (input.rateLockId == null || input.rateLockId!.isEmpty)) {
      throw ArgumentError('Select a rate lock when using the Rate Lock rule.');
    }

    final now = _clock.nowIsoUtc();
    final orderId = _idGenerator.newId();

    return _database.transaction((txn) async {
      // Ensure customer belongs to same business.
      final custRows = await txn.query(
        'customers',
        columns: ['id', 'business_name'],
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, input.customerId],
        limit: 1,
      );
      if (custRows.isEmpty) {
        throw StateError('Customer not found in active business.');
      }

      int? agreedSellingE4 = input.agreedSellingRateE4PerG;
      if (input.rateLockId != null && input.rateLockId!.isNotEmpty) {
        final lockRows = await txn.query(
          'rate_locks',
          where: 'business_id = ? AND id = ?',
          whereArgs: [input.businessId, input.rateLockId],
          limit: 1,
        );
        if (lockRows.isEmpty) {
          throw StateError('Selected rate lock not found in active business.');
        }
        if (lockRows.first['customer_id'] != input.customerId) {
          throw StateError('Selected rate lock belongs to another customer.');
        }
        if (lockRows.first['status'] == 'cancelled') {
          throw StateError('Cannot attach a cancelled rate lock.');
        }
        agreedSellingE4 = lockRows.first['locked_rate_e4_per_g'] as int?;
      }

      final settingsRows = await txn.query(
        'business_settings',
        columns: ['order_prefix', 'rounding_policy'],
        where: 'business_id = ?',
        whereArgs: [input.businessId],
        limit: 1,
      );
      final prefix = settingsRows.isEmpty
          ? 'ORD'
          : (settingsRows.first['order_prefix'] as String? ?? 'ORD');
      final rounding = RoundingPolicy.fromDb(
        settingsRows.isEmpty
            ? null
            : settingsRows.first['rounding_policy'] as String?,
      );

      final orderNumber = await _documentNumbers.nextNumber(
        txn,
        businessId: input.businessId,
        docType: 'order',
        prefix: prefix,
      );

      final order = CustomerOrder(
        id: orderId,
        businessId: input.businessId,
        customerId: input.customerId,
        customerName: custRows.first['business_name'] as String?,
        orderNumber: orderNumber,
        orderDate: input.orderDate,
        expectedCompletionDate: _nullIfEmpty(input.expectedCompletionDate),
        status: OrderStatus.draft,
        rateRuleType: input.rateRuleType,
        rateLockId: _nullIfEmpty(input.rateLockId),
        agreedBaseRateE4PerG: input.agreedBaseRateE4PerG,
        agreedMarkupBps: input.agreedMarkupBps,
        agreedSellingRateE4PerG: agreedSellingE4,
        notes: _nullIfEmpty(input.notes),
        createdAt: now,
        updatedAt: now,
        createdBy: actorProfileId,
        updatedBy: actorProfileId,
      );

      await txn.insert('orders', order.toMap());

      final builtItems = <OrderItem>[];
      for (final line in input.items) {
        final item = _buildOrderItem(
          businessId: input.businessId,
          orderId: orderId,
          line: line,
          rounding: rounding,
          now: now,
          actorProfileId: actorProfileId,
        );
        await txn.insert('order_items', item.toMap());
        builtItems.add(item);
      }

      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'orders',
        entityId: orderId,
        operation: 'insert',
        payload: order.toMap(),
      );
      for (final item in builtItems) {
        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: input.businessId,
          entityType: 'order_items',
          entityId: item.id,
          operation: 'insert',
          payload: item.toMap(),
        );
      }
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action: 'order_created',
        entityType: 'orders',
        entityId: orderId,
        after: order.toMap(),
        deviceCode: deviceCode,
      );

      return CustomerOrder.fromMap(
        order.toMap(),
        customerName: order.customerName,
        items: builtItems,
      );
    });
  }

  /// Edits a **draft** order and replaces its line items inside one transaction.
  Future<CustomerOrder> updateDraftOrder({
    required String businessId,
    required String orderId,
    required String orderDate,
    String? expectedCompletionDate,
    RateRuleType rateRuleType = RateRuleType.atBilling,
    String? rateLockId,
    int? agreedBaseRateE4PerG,
    int? agreedMarkupBps,
    int? agreedSellingRateE4PerG,
    String? notes,
    required List<OrderItemInput> items,
    String? actorProfileId,
  }) async {
    if (items.isEmpty) {
      throw ArgumentError('Order must contain at least one line item.');
    }
    if (rateRuleType == RateRuleType.rateLock &&
        (rateLockId == null || rateLockId.trim().isEmpty)) {
      throw ArgumentError(
        'Select a valid rate lock when using rate_lock pricing.',
      );
    }

    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'orders',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, orderId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Order not found in active business.');
      }
      final before = rows.first;
      final currentStatus = OrderStatus.fromDb(before['status'] as String?);
      if (!currentStatus.isEditable) {
        throw StateError('Only draft orders can be edited.');
      }

      final settingsRows = await txn.query(
        'business_settings',
        columns: ['rounding_policy'],
        where: 'business_id = ?',
        whereArgs: [businessId],
        limit: 1,
      );
      final rounding = RoundingPolicy.fromDb(
        settingsRows.isEmpty
            ? null
            : settingsRows.first['rounding_policy'] as String?,
      );

      final updatedOrderMap = <String, Object?>{
        ...before,
        'order_date': orderDate,
        'expected_completion_date': _nullIfEmpty(expectedCompletionDate),
        'rate_rule_type': rateRuleType.dbValue,
        'agreed_base_rate_e4_per_g': agreedBaseRateE4PerG,
        'agreed_markup_bps': agreedMarkupBps,
        'agreed_selling_rate_e4_per_g': agreedSellingRateE4PerG,
        'notes': _nullIfEmpty(notes),
        'updated_at': now,
        'updated_by': actorProfileId ?? before['updated_by'],
        'sync_status': SyncStatus.pending.dbValue,
        'version': (before['version'] as int? ?? 1) + 1,
      };
      await txn.update(
        'orders',
        updatedOrderMap,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, orderId],
      );

      await txn.delete(
        'order_items',
        where: 'business_id = ? AND order_id = ?',
        whereArgs: [businessId, orderId],
      );

      final builtItems = <OrderItem>[];
      for (final line in items) {
        final item = _buildOrderItem(
          businessId: businessId,
          orderId: orderId,
          line: line,
          rounding: rounding,
          now: now,
          actorProfileId: actorProfileId,
        );
        await txn.insert('order_items', item.toMap());
        builtItems.add(item);
      }

      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'orders',
        entityId: orderId,
        operation: 'update',
        payload: updatedOrderMap,
      );
      for (final item in builtItems) {
        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: businessId,
          entityType: 'order_items',
          entityId: item.id,
          operation: 'insert',
          payload: item.toMap(),
        );
      }
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: 'order_draft_updated',
        entityType: 'orders',
        entityId: orderId,
        before: before,
        after: updatedOrderMap,
        deviceCode: deviceCode,
      );

      return CustomerOrder.fromMap(updatedOrderMap, items: builtItems);
    });
  }

  Future<CustomerOrder> transitionStatus({
    required String businessId,
    required String orderId,
    required OrderStatus targetStatus,
    String? reason,
    String? actorProfileId,
  }) async {
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'orders',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, orderId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Order not found in active business.');
      }
      final before = rows.first;
      final current = OrderStatus.fromDb(before['status'] as String?);
      if (!current.allowedNextStatuses.contains(targetStatus)) {
        throw StateError(
          'Cannot transition order from ${current.label} to ${targetStatus.label}.',
        );
      }

      final updated = <String, Object?>{
        ...before,
        'status': targetStatus.dbValue,
        'updated_at': now,
        'updated_by': actorProfileId ?? before['updated_by'],
        'sync_status': SyncStatus.pending.dbValue,
        'version': (before['version'] as int? ?? 1) + 1,
      };
      await txn.update(
        'orders',
        updated,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, orderId],
      );

      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'orders',
        entityId: orderId,
        operation: 'update',
        payload: updated,
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: 'order_status_changed',
        entityType: 'orders',
        entityId: orderId,
        before: before,
        after: updated,
        reason: reason,
        deviceCode: deviceCode,
      );

      return CustomerOrder.fromMap(updated);
    });
  }

  OrderItem _buildOrderItem({
    required String businessId,
    required String orderId,
    required OrderItemInput line,
    required RoundingPolicy rounding,
    required String now,
    String? actorProfileId,
  }) {
    if (line.quantity < 0 || line.targetGrossWeightMg < 0) {
      throw ArgumentError('Quantity and target weight cannot be negative.');
    }
    int fineWeightMg = 0;
    if (line.touchScaled != null && line.targetGrossWeightMg > 0) {
      fineWeightMg = SilverCalculator.calculateFineWeight(
        grossWeight: Weight.fromMilligrams(line.targetGrossWeightMg),
        touch: Touch.fromScaled(line.touchScaled!),
        policy: rounding,
      ).milligrams;
    }

    return OrderItem(
      id: _idGenerator.newId(),
      businessId: businessId,
      orderId: orderId,
      productId: line.productId,
      quantity: line.quantity,
      targetPieceWeightMg: line.targetPieceWeightMg,
      targetGrossWeightMg: line.targetGrossWeightMg,
      touchScaled: line.touchScaled,
      fineWeightMg: fineWeightMg,
      rateBasis: line.rateBasis,
      makingChargeMode: line.makingChargeMode,
      makingChargePaise: line.makingChargePaise,
      makingChargeBps: line.makingChargeBps,
      notes: _nullIfEmpty(line.notes),
      createdAt: now,
      updatedAt: now,
      createdBy: actorProfileId,
      updatedBy: actorProfileId,
    );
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
