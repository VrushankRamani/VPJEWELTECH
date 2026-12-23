import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/document_number_service.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../shared/models/finance.dart';
import '../../../shared/models/order.dart';
import '../../../shared/models/returns.dart';
import '../../../shared/models/stock_movement.dart';
import '../../../shared/models/sync_status.dart';
import '../../inventory/data/sqlite_inventory_repository.dart';
import '../../ledger/data/sqlite_ledger_repository.dart';

class CreateReturnItemInput {
  const CreateReturnItemInput({
    required this.invoiceItemId,
    required this.returnedQuantity,
    required this.returnedWeightMg,
    this.overrideReason,
  });

  final String invoiceItemId;
  final int returnedQuantity;
  final int returnedWeightMg;
  final String? overrideReason;
}

class CreateReturnInput {
  const CreateReturnInput({
    required this.businessId,
    required this.invoiceId,
    required this.returnDate,
    required this.reasonCategory,
    this.reasonNotes,
    required this.items,
  });

  final String businessId;
  final String invoiceId;
  final String returnDate;
  final ReturnReason reasonCategory;
  final String? reasonNotes;
  final List<CreateReturnItemInput> items;
}

class ResolveReturnItemInput {
  const ResolveReturnItemInput({
    required this.businessId,
    required this.returnId,
    required this.returnItemId,
    required this.acceptedQuantity,
    required this.acceptedWeightMg,
    required this.rejectedQuantity,
    required this.rejectedWeightMg,
    required this.outcome,
    this.inspectionNotes,
    this.creditNoteAmountPaise,
  });

  final String businessId;
  final String returnId;
  final String returnItemId;
  final int acceptedQuantity;
  final int acceptedWeightMg;
  final int rejectedQuantity;
  final int rejectedWeightMg;
  final ReturnOutcome outcome;
  final String? inspectionNotes;
  final int? creditNoteAmountPaise;
}

class SqliteReturnsRepository {
  SqliteReturnsRepository({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
    required this._inventoryRepository,
    required this._ledgerRepository,
    this._documentNumbers = const DocumentNumberService(),
  });

  final AppDatabase _database;
  final IdGenerator _idGenerator;
  final AppClock _clock;
  final LocalMutationRecorder _mutationRecorder;
  final SqliteInventoryRepository _inventoryRepository;
  final SqliteLedgerRepository _ledgerRepository;
  final DocumentNumberService _documentNumbers;

  Future<List<ProductReturn>> listReturns({required String businessId}) async {
    final rows = await _database.raw.rawQuery(
      '''
      SELECT r.*, c.business_name AS customer_name, i.invoice_number
      FROM returns r
      JOIN customers c ON c.id = r.customer_id AND c.business_id = r.business_id
      JOIN invoices i ON i.id = r.invoice_id AND i.business_id = r.business_id
      WHERE r.business_id = ?
      ORDER BY r.return_date DESC, r.created_at DESC
    ''',
      [businessId],
    );

    final result = <ProductReturn>[];
    for (final row in rows) {
      final rid = row['id']! as String;
      final itemRows = await _database.raw.rawQuery(
        '''
        SELECT ri.*, p.name AS product_name
        FROM return_items ri
        JOIN products p ON p.id = ri.product_id AND p.business_id = ri.business_id
        WHERE ri.business_id = ? AND ri.return_id = ?
      ''',
        [businessId, rid],
      );
      result.add(
        ProductReturn.fromMap(
          row,
          items: itemRows.map(ReturnItem.fromMap).toList(),
        ),
      );
    }
    return result;
  }

  /// Creates an invoice-linked return in `pending` inspection state.
  ///
  /// NEVER restocks or refunds automatically upon creation (`RET-03`, `STOCK-04`).
  Future<ProductReturn> createReturn(
    CreateReturnInput input, {
    String? actorProfileId,
  }) async {
    if (input.items.isEmpty) {
      throw ArgumentError('Add at least one item to return.');
    }
    final now = _clock.nowIsoUtc();

    return _database.transaction((txn) async {
      final invRows = await txn.query(
        'invoices',
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, input.invoiceId],
        limit: 1,
      );
      if (invRows.isEmpty) {
        throw StateError('Invoice not found in active business.');
      }
      final inv = invRows.first;
      if (inv['status'] != 'issued') {
        throw StateError(
          'Returns can only be recorded against issued invoices.',
        );
      }

      final returnNumber = await _documentNumbers.nextNumber(
        txn,
        businessId: input.businessId,
        docType: 'return',
        prefix: 'RET',
      );
      final returnId = _idGenerator.newId();
      final returnMap = {
        'id': returnId,
        'business_id': input.businessId,
        'customer_id': inv['customer_id'],
        'invoice_id': input.invoiceId,
        'order_id': inv['order_id'],
        'return_number': returnNumber,
        'return_date': input.returnDate,
        'reason_category': input.reasonCategory.dbValue,
        'reason_notes': _nullIfEmpty(input.reasonNotes),
        'inspection_status': ReturnInspectionStatus.pending.dbValue,
        'replacement_order_id': null,
        'status': 'open',
        'created_at': now,
        'updated_at': now,
        'created_by': actorProfileId,
        'updated_by': actorProfileId,
        'sync_status': SyncStatus.pending.dbValue,
        'version': 1,
      };
      await txn.insert('returns', returnMap);

      final items = <ReturnItem>[];
      final riMaps = <Map<String, Object?>>[];
      for (final line in input.items) {
        final iiRows = await txn.query(
          'invoice_items',
          where: 'business_id = ? AND invoice_id = ? AND id = ?',
          whereArgs: [input.businessId, input.invoiceId, line.invoiceItemId],
          limit: 1,
        );
        if (iiRows.isEmpty) {
          throw StateError('Invoice line item not found.');
        }
        final ii = iiRows.first;
        final invoicedQty = ii['quantity'] as int? ?? 0;
        final invoicedWt = ii['gross_weight_mg'] as int? ?? 0;

        final prevRes = await txn.rawQuery(
          '''
          SELECT
            COALESCE(SUM(ri.returned_quantity), 0) AS prev_qty,
            COALESCE(SUM(ri.returned_weight_mg), 0) AS prev_wt
          FROM return_items ri
          JOIN returns r ON r.id = ri.return_id AND r.business_id = ri.business_id
          WHERE ri.business_id = ? AND ri.invoice_item_id = ? AND r.status != 'cancelled'
        ''',
          [input.businessId, line.invoiceItemId],
        );
        final prevQty = prevRes.first['prev_qty'] as int? ?? 0;
        final prevWt = prevRes.first['prev_wt'] as int? ?? 0;
        final hasOverride =
            line.overrideReason != null &&
            line.overrideReason!.trim().isNotEmpty;

        // RET-07: block over-invoiced return unless authorized override reason.
        if ((line.returnedQuantity + prevQty > invoicedQty ||
                line.returnedWeightMg + prevWt > invoicedWt) &&
            !hasOverride) {
          throw ArgumentError(
            'Return exceeds remaining invoiced quantity/weight. An authorized override reason is required.',
          );
        }

        final riId = _idGenerator.newId();
        final riMap = {
          'id': riId,
          'business_id': input.businessId,
          'return_id': returnId,
          'invoice_item_id': line.invoiceItemId,
          'product_id': ii['product_id'],
          'returned_quantity': line.returnedQuantity,
          'returned_weight_mg': line.returnedWeightMg,
          'touch_scaled': ii['touch_scaled'],
          'accepted_quantity': 0,
          'accepted_weight_mg': 0,
          'rejected_quantity': 0,
          'rejected_weight_mg': 0,
          'outcome': null,
          'inspection_notes': null,
          'override_reason': _nullIfEmpty(line.overrideReason),
          'created_at': now,
          'updated_at': now,
          'created_by': actorProfileId,
          'updated_by': actorProfileId,
          'sync_status': SyncStatus.pending.dbValue,
          'version': 1,
        };
        await txn.insert('return_items', riMap);
        riMaps.add(riMap);
        items.add(ReturnItem.fromMap(riMap));
      }

      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'returns',
        entityId: returnId,
        operation: 'insert',
        payload: returnMap,
      );
      for (final riMap in riMaps) {
        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: input.businessId,
          entityType: 'return_items',
          entityId: riMap['id']! as String,
          operation: 'insert',
          payload: riMap,
        );
      }
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action: 'return_created',
        entityType: 'returns',
        entityId: returnId,
        after: returnMap,
        deviceCode: await _getDeviceCode(txn),
      );
      return ProductReturn.fromMap(returnMap, items: items);
    });
  }

  /// Inspects and resolves a return item with explicit outcome handling.
  Future<void> resolveReturnItem(
    ResolveReturnItemInput input, {
    String? actorProfileId,
  }) async {
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final retRows = await txn.query(
        'returns',
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, input.returnId],
        limit: 1,
      );
      if (retRows.isEmpty) {
        throw StateError('Return not found in active business.');
      }
      final ret = retRows.first;

      final riRows = await txn.query(
        'return_items',
        where: 'business_id = ? AND return_id = ? AND id = ?',
        whereArgs: [input.businessId, input.returnId, input.returnItemId],
        limit: 1,
      );
      if (riRows.isEmpty) {
        throw StateError('Return item not found.');
      }
      final ri = riRows.first;
      if (ri['outcome'] != null) {
        throw StateError('Return item is already resolved.');
      }

      if (input.outcome == ReturnOutcome.creditNote &&
          (input.creditNoteAmountPaise == null ||
              input.creditNoteAmountPaise! <= 0)) {
        throw ArgumentError('Credit note amount must be greater than zero.');
      }

      await txn.update(
        'return_items',
        {
          'accepted_quantity': input.acceptedQuantity,
          'accepted_weight_mg': input.acceptedWeightMg,
          'rejected_quantity': input.rejectedQuantity,
          'rejected_weight_mg': input.rejectedWeightMg,
          'outcome': input.outcome.dbValue,
          'inspection_notes': _nullIfEmpty(input.inspectionNotes),
          'updated_at': now,
          'updated_by': actorProfileId,
          'sync_status': SyncStatus.pending.dbValue,
          'version': (ri['version'] as int? ?? 1) + 1,
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, input.returnItemId],
      );

      String? replacementOrderId = ret['replacement_order_id'] as String?;

      // Outcome side effects:
      if (input.outcome == ReturnOutcome.restock &&
          (input.acceptedQuantity > 0 || input.acceptedWeightMg > 0)) {
        await _inventoryRepository.postMovementInTxn(
          txn,
          PostStockMovementInput(
            businessId: input.businessId,
            movementDate: now.substring(0, 10),
            stockBucket: StockBucket.finishedGoods,
            productId: ri['product_id'] as String?,
            movementType: StockMovementType.returnRestock,
            direction: MovementDirection.stockIn,
            quantity: input.acceptedQuantity,
            weightMg: input.acceptedWeightMg,
            touchScaled: ri['touch_scaled'] as int?,
            sourceType: 'return',
            sourceId: input.returnId,
            notes: 'Accepted restock from ${ret['return_number']}',
          ),
          actorProfileId: actorProfileId,
        );
      } else if (input.outcome == ReturnOutcome.replace) {
        // RET-06: create a linked draft replacement order.
        final orderNum = await _documentNumbers.nextNumber(
          txn,
          businessId: input.businessId,
          docType: 'order',
          prefix: 'ORD',
        );
        final newOrderId = _idGenerator.newId();
        final newOrderMap = <String, Object?>{
          'id': newOrderId,
          'business_id': input.businessId,
          'customer_id': ret['customer_id'],
          'order_number': orderNum,
          'order_date': now.substring(0, 10),
          'status': OrderStatus.draft.dbValue,
          'rate_rule_type': RateRuleType.atBilling.dbValue,
          'notes': 'Replacement for return ${ret['return_number']}',
          'created_at': now,
          'updated_at': now,
          'created_by': actorProfileId,
          'updated_by': actorProfileId,
          'sync_status': SyncStatus.pending.dbValue,
          'version': 1,
        };
        await txn.insert('orders', newOrderMap);
        final newOrderItemId = _idGenerator.newId();
        final newOrderItemMap = <String, Object?>{
          'id': newOrderItemId,
          'business_id': input.businessId,
          'order_id': newOrderId,
          'product_id': ri['product_id'],
          'quantity': input.acceptedQuantity,
          'target_gross_weight_mg': input.acceptedWeightMg,
          'touch_scaled': ri['touch_scaled'],
          'fine_weight_mg': 0,
          'created_at': now,
          'updated_at': now,
          'created_by': actorProfileId,
          'updated_by': actorProfileId,
          'sync_status': SyncStatus.pending.dbValue,
          'version': 1,
        };
        await txn.insert('order_items', newOrderItemMap);
        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: input.businessId,
          entityType: 'orders',
          entityId: newOrderId,
          operation: 'insert',
          payload: newOrderMap,
        );
        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: input.businessId,
          entityType: 'order_items',
          entityId: newOrderItemId,
          operation: 'insert',
          payload: newOrderItemMap,
        );
        replacementOrderId = newOrderId;
      } else if (input.outcome == ReturnOutcome.creditNote) {
        final cnNumber = await _documentNumbers.nextNumber(
          txn,
          businessId: input.businessId,
          docType: 'credit_note',
          prefix: 'CN',
        );
        final cnId = _idGenerator.newId();
        final cnKey = _idGenerator.newId();
        final cnMap = {
          'id': cnId,
          'business_id': input.businessId,
          'customer_id': ret['customer_id'],
          'invoice_id': ret['invoice_id'],
          'return_id': input.returnId,
          'credit_note_number': cnNumber,
          'issue_date': now.substring(0, 10),
          'amount_paise': input.creditNoteAmountPaise!,
          'reason':
              _nullIfEmpty(input.inspectionNotes) ??
              'Return ${ret['return_number']}',
          'status': 'issued',
          'idempotency_key': cnKey,
          'created_at': now,
          'updated_at': now,
          'created_by': actorProfileId,
          'updated_by': actorProfileId,
          'sync_status': SyncStatus.pending.dbValue,
          'version': 1,
        };
        await txn.insert('credit_notes', cnMap);
        await _ledgerRepository.postEntryInTxn(
          txn,
          PostLedgerEntryInput(
            businessId: input.businessId,
            customerId: ret['customer_id']! as String,
            entryDate: now.substring(0, 10),
            entryType: LedgerEntryType.creditNote,
            creditPaise: input.creditNoteAmountPaise!,
            sourceType: 'credit_note',
            sourceId: cnId,
            description: 'Credit Note $cnNumber (${ret['return_number']})',
          ),
          actorProfileId: actorProfileId,
        );
        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: input.businessId,
          entityType: 'credit_notes',
          entityId: cnId,
          operation: 'insert',
          payload: cnMap,
          idempotencyKey: cnKey,
        );
      }

      // Check if all items in return are resolved.
      final pendingCountRes = await txn.rawQuery(
        '''
        SELECT COUNT(*) AS cnt
        FROM return_items
        WHERE business_id = ? AND return_id = ? AND outcome IS NULL
      ''',
        [input.businessId, input.returnId],
      );
      final allResolved = (pendingCountRes.first['cnt'] as int? ?? 0) == 0;

      final updatedReturnMap = <String, Object?>{
        ...ret,
        'inspection_status': allResolved
            ? ReturnInspectionStatus.resolved.dbValue
            : ReturnInspectionStatus.inspected.dbValue,
        'status': allResolved ? 'resolved' : 'open',
        'replacement_order_id': replacementOrderId,
        'updated_at': now,
        'updated_by': actorProfileId,
        'sync_status': SyncStatus.pending.dbValue,
        'version': (ret['version'] as int? ?? 1) + 1,
      };
      await txn.update(
        'returns',
        updatedReturnMap,
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, input.returnId],
      );
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'returns',
        entityId: input.returnId,
        operation: 'update',
        payload: updatedReturnMap,
      );
      final updatedRiRows = await txn.query(
        'return_items',
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, input.returnItemId],
        limit: 1,
      );
      if (updatedRiRows.isNotEmpty) {
        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: input.businessId,
          entityType: 'return_items',
          entityId: input.returnItemId,
          operation: 'update',
          payload: updatedRiRows.first,
        );
      }

      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action: 'return_item_resolved',
        entityType: 'return_items',
        entityId: input.returnItemId,
        after: {
          'outcome': input.outcome.dbValue,
          'accepted_qty': input.acceptedQuantity,
          'accepted_wt_mg': input.acceptedWeightMg,
          'rejected_qty': input.rejectedQuantity,
          'rejected_wt_mg': input.rejectedWeightMg,
          'replacement_order_id': replacementOrderId,
        },
        reason: _nullIfEmpty(input.inspectionNotes),
        deviceCode: await _getDeviceCode(txn),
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
