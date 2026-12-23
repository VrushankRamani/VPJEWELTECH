import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/repositories/sqlite_audit_repository.dart';
import '../../../core/database/repositories/sqlite_sequence_repository.dart';
import '../../../core/security/roles.dart';
import '../../../core/sync/sync_outbox_helper.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';
import '../../inventory/data/sqlite_inventory_repository.dart';
import '../../inventory/domain/inventory_models.dart';
import '../domain/return_models.dart';
import '../domain/return_repository.dart';

String _fiscalYearCode(DateTime date) {
  final startYear = date.month >= 4 ? date.year : date.year - 1;
  final endYear = startYear + 1;
  return '${(startYear % 100).toString().padLeft(2, '0')}'
      '${(endYear % 100).toString().padLeft(2, '0')}';
}

final class SqliteReturnRepository implements ReturnRepository {
  SqliteReturnRepository(this._db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<List<SalesReturnRecord>> listReturns({
    required String businessId,
    String? customerId,
    String? invoiceId,
    ReturnStatus? statusFilter,
  }) async {
    final where = <String>['r.business_id = ?'];
    final args = <Object?>[businessId];
    if (customerId != null && customerId.isNotEmpty) {
      where.add('r.customer_id = ?');
      args.add(customerId);
    }
    if (invoiceId != null && invoiceId.isNotEmpty) {
      where.add('r.invoice_id = ?');
      args.add(invoiceId);
    }
    if (statusFilter != null) {
      where.add('r.status = ?');
      args.add(statusFilter.dbValue);
    }

    final rows = await _db.rawQuery('''
      SELECT r.*, i.invoice_number, c.name AS customer_name
      FROM sales_returns r
      INNER JOIN invoices i ON i.business_id = r.business_id AND i.id = r.invoice_id
      INNER JOIN customers c ON c.business_id = r.business_id AND c.id = r.customer_id
      WHERE ${where.join(' AND ')}
      ORDER BY r.return_date DESC, r.created_at DESC
      ''', args);

    final out = <SalesReturnRecord>[];
    for (final row in rows) {
      final items = await _loadItems(businessId, row['id']! as String);
      out.add(SalesReturnRecord.fromMap(row, items: items));
    }
    return out;
  }

  @override
  Future<SalesReturnRecord?> getReturnById({
    required String businessId,
    required String returnId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT r.*, i.invoice_number, c.name AS customer_name
      FROM sales_returns r
      INNER JOIN invoices i ON i.business_id = r.business_id AND i.id = r.invoice_id
      INNER JOIN customers c ON c.business_id = r.business_id AND c.id = r.customer_id
      WHERE r.business_id = ? AND r.id = ?
      LIMIT 1
      ''',
      [businessId, returnId],
    );
    if (rows.isEmpty) return null;
    final items = await _loadItems(businessId, returnId);
    return SalesReturnRecord.fromMap(rows.first, items: items);
  }

  @override
  Future<List<ReturnableInvoiceLine>> getReturnableLines({
    required String businessId,
    required String invoiceId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        ii.id AS invoice_item_id,
        ii.product_id,
        ii.product_name_snapshot,
        ii.sku_snapshot,
        ii.quantity AS billed_qty,
        ii.gross_weight_mg AS billed_weight_mg,
        ii.touch_x100,
        COALESCE((
          SELECT SUM(ri.returned_qty)
          FROM sales_return_items ri
          INNER JOIN sales_returns r
            ON r.business_id = ri.business_id AND r.id = ri.return_id
          WHERE ri.business_id = ii.business_id
            AND ri.invoice_item_id = ii.id
            AND r.status != 'rejected'
        ), 0) AS returned_qty,
        COALESCE((
          SELECT SUM(ri.returned_gross_weight_mg)
          FROM sales_return_items ri
          INNER JOIN sales_returns r
            ON r.business_id = ri.business_id AND r.id = ri.return_id
          WHERE ri.business_id = ii.business_id
            AND ri.invoice_item_id = ii.id
            AND r.status != 'rejected'
        ), 0) AS returned_weight_mg
      FROM invoice_items ii
      WHERE ii.business_id = ? AND ii.invoice_id = ?
      ORDER BY ii.created_at ASC
      ''',
      [businessId, invoiceId],
    );

    return rows
        .map(
          (r) => ReturnableInvoiceLine(
            invoiceItemId: r['invoice_item_id']! as String,
            productId: r['product_id']! as String,
            productName: r['product_name_snapshot']! as String,
            sku: r['sku_snapshot']! as String,
            billedQty: (r['billed_qty'] as int?) ?? 0,
            returnedQty: (r['returned_qty'] as int?) ?? 0,
            billedWeightMg: (r['billed_weight_mg'] as int?) ?? 0,
            returnedWeightMg: (r['returned_weight_mg'] as int?) ?? 0,
            touchX100: r['touch_x100'] as int?,
          ),
        )
        .toList();
  }

  @override
  Future<SalesReturnRecord> createReturn({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateReturnInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (input.customerReason.trim().isEmpty) {
      throw ArgumentError('Customer reason is required for a sales return.');
    }
    if (input.lines.isEmpty) {
      throw ArgumentError('Select at least one line item to return.');
    }

    final returnId = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final invRows = await txn.query(
        'invoices',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, input.invoiceId],
        limit: 1,
      );
      if (invRows.isEmpty) {
        throw ArgumentError('Invoice not found in active business.');
      }
      final inv = invRows.first;
      final invStatus = inv['status'] as String?;
      if (invStatus == 'draft' || invStatus == 'cancelled') {
        throw StateError('Only finalized invoices can have sales returns.');
      }

      // Validate returnable qty & weight on each line (prevents over-return).
      final itemPayloads = <Map<String, Object?>>[];
      final seenInvoiceItems = <String>{};
      for (final line in input.lines) {
        if (line.returnedQty <= 0 && line.returnedGrossWeightMg <= 0) {
          throw ArgumentError('Returned quantity or weight must be positive.');
        }
        if (!seenInvoiceItems.add(line.invoiceItemId)) {
          throw ArgumentError('Duplicate invoice line in return request.');
        }

        final iiRows = await txn.query(
          'invoice_items',
          where: 'business_id = ? AND invoice_id = ? AND id = ?',
          whereArgs: [businessId, input.invoiceId, line.invoiceItemId],
          limit: 1,
        );
        if (iiRows.isEmpty) {
          throw ArgumentError('Invoice line not found on selected invoice.');
        }
        final ii = iiRows.first;
        final billedQty = (ii['quantity'] as int?) ?? 0;
        final billedWeight = (ii['gross_weight_mg'] as int?) ?? 0;

        final prevRows = await txn.rawQuery(
          '''
          SELECT
            COALESCE(SUM(ri.returned_qty), 0) AS qty,
            COALESCE(SUM(ri.returned_gross_weight_mg), 0) AS wt
          FROM sales_return_items ri
          INNER JOIN sales_returns r
            ON r.business_id = ri.business_id AND r.id = ri.return_id
          WHERE ri.business_id = ?
            AND ri.invoice_item_id = ?
            AND r.status != 'rejected'
          ''',
          [businessId, line.invoiceItemId],
        );
        final prevQty = (prevRows.first['qty'] as int?) ?? 0;
        final prevWt = (prevRows.first['wt'] as int?) ?? 0;

        if (line.returnedQty > billedQty - prevQty) {
          throw StateError(
            'Cannot over-return quantity for ${ii['product_name_snapshot']}: only ${billedQty - prevQty} pc(s) remaining.',
          );
        }
        if (line.returnedGrossWeightMg > billedWeight - prevWt) {
          throw StateError(
            'Cannot over-return weight for ${ii['product_name_snapshot']}: only ${WeightMg(billedWeight - prevWt).formatGrams(trimTrailingZeros: true)} remaining.',
          );
        }

        itemPayloads.add({
          'id': _uuid.v4(),
          'business_id': businessId,
          'return_id': returnId,
          'invoice_item_id': line.invoiceItemId,
          'product_id': ii['product_id']! as String,
          'product_name_snapshot': ii['product_name_snapshot']! as String,
          'sku_snapshot': ii['sku_snapshot']! as String,
          'returned_qty': line.returnedQty,
          'returned_gross_weight_mg': line.returnedGrossWeightMg,
          'touch_x100': line.touchX100 ?? ii['touch_x100'] as int?,
          'outcome': ReturnOutcome.pending.dbValue,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'pending',
        });
      }

      final fy = includeFiscalYear ? _fiscalYearCode(input.returnDate) : '';
      final returnNumber = await allocateDocumentNumberInTransaction(
        txn,
        businessId: businessId,
        docType: DocumentType.returnDoc,
        deviceCode: deviceCode,
        fiscalYear: fy,
        uuid: _uuid,
      );

      final retPayload = <String, Object?>{
        'id': returnId,
        'business_id': businessId,
        'return_number': returnNumber,
        'invoice_id': input.invoiceId,
        'customer_id': inv['customer_id']! as String,
        'return_date': input.returnDate.toUtc().toIso8601String(),
        'customer_reason': input.customerReason.trim(),
        'internal_notes': Validators.nullIfBlank(input.internalNotes),
        'status': ReturnStatus.received.dbValue,
        'created_at': now,
        'updated_at': now,
        'created_by': actorProfileId,
        'updated_by': actorProfileId,
        'row_version': 1,
        'sync_status': 'pending',
      };
      await txn.insert('sales_returns', retPayload);
      for (final ip in itemPayloads) {
        await txn.insert('sales_return_items', ip);
      }

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'sales_returns',
        entityId: returnId,
        operation: 'insert',
        payload: retPayload,
        uuid: _uuid,
      );
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'return.created',
        entityType: 'sales_returns',
        entityId: returnId,
        after: {
          'return_number': returnNumber,
          'invoice_id': input.invoiceId,
          'line_count': itemPayloads.length,
        },
        reason: input.customerReason.trim(),
      );
    });

    return (await getReturnById(businessId: businessId, returnId: returnId))!;
  }

  @override
  Future<SalesReturnRecord> inspectItem({
    required String businessId,
    required String returnId,
    required InspectReturnItemInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (input.outcome == ReturnOutcome.pending) {
      throw ArgumentError('Select a confirmed inspection outcome.');
    }
    if (input.decisionReason.trim().isEmpty) {
      throw ArgumentError('A decision reason is required for inspection.');
    }
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final riRows = await txn.query(
        'sales_return_items',
        where: 'business_id = ? AND return_id = ? AND id = ?',
        whereArgs: [businessId, returnId, input.returnItemId],
        limit: 1,
      );
      if (riRows.isEmpty) {
        throw ArgumentError('Return item not found in active business.');
      }
      final ri = riRows.first;
      if (ri['stock_movement_id'] != null ||
          ri['outcome'] != ReturnOutcome.pending.dbValue) {
        throw StateError('This returned item has already been inspected.');
      }

      final returnedQty = (ri['returned_qty'] as int?) ?? 0;
      final returnedWt = (ri['returned_gross_weight_mg'] as int?) ?? 0;
      if (input.inspectedQty > returnedQty ||
          input.inspectedGrossWeightMg > returnedWt) {
        throw ArgumentError(
          'Inspected quantity/weight cannot exceed returned quantity/weight.',
        );
      }

      // Create stock movement ONLY for approved `restock` or `scrap` outcomes.
      String? movementId;
      if (input.outcome.addsStock) {
        final bucket = input.outcome == ReturnOutcome.restock
            ? StockBucket.finishedGoods
            : StockBucket.recoverableScrap;
        final touch = input.inspectedTouchX100 ?? ri['touch_x100'] as int?;
        final productId = ri['product_id']! as String;
        final codePrefix = bucket == StockBucket.finishedGoods
            ? 'FG-$productId'
            : 'SCR-RET-${input.returnItemId.substring(0, 8)}';
        final itemCode = codePrefix.substring(
          0,
          codePrefix.length > 24 ? 24 : codePrefix.length,
        );

        // Reuse existing finished goods item or create a dedicated return stock item.
        final existing = await txn.query(
          'stock_items',
          where: 'business_id = ? AND stock_bucket = ? AND product_id = ?',
          whereArgs: [businessId, bucket.dbValue, productId],
          limit: 1,
        );
        final String stockItemId;
        if (existing.isNotEmpty && bucket == StockBucket.finishedGoods) {
          stockItemId = existing.first['id']! as String;
        } else {
          stockItemId = _uuid.v4();
          await txn.insert('stock_items', {
            'id': stockItemId,
            'business_id': businessId,
            'stock_bucket': bucket.dbValue,
            'product_id': productId,
            'item_code': itemCode.toUpperCase(),
            'item_name': bucket == StockBucket.finishedGoods
                ? ri['product_name_snapshot']! as String
                : 'Return Scrap (${ri['product_name_snapshot']})',
            'default_touch_x100': touch,
            'is_active': 1,
            'created_at': now,
            'updated_at': now,
            'created_by': actorProfileId,
            'row_version': 1,
            'sync_status': 'pending',
          });
        }

        final fineMg = calculateFineWeightMg(
          grossWeightMg: input.inspectedGrossWeightMg,
          touchX100: touch,
        );
        movementId = await insertStockMovementInTransaction(
          txn,
          businessId: businessId,
          stockItemId: stockItemId,
          stockBucket: bucket,
          movementType: bucket == StockBucket.finishedGoods
              ? StockMovementType.stockReceived
              : StockMovementType.scrapGenerated,
          productId: productId,
          quantityDelta: input.inspectedQty,
          grossWeightDeltaMg: input.inspectedGrossWeightMg,
          touchX100: touch,
          fineWeightDeltaMg: fineMg,
          sourceType: 'sales_return_inspection',
          sourceId: input.returnItemId,
          reason: '${input.outcome.label}: ${input.decisionReason.trim()}',
          actorRole: BusinessRole.owner,
          actorProfileId: actorProfileId,
          deviceId: deviceId,
          uuid: _uuid,
        );
      }

      await txn.update(
        'sales_return_items',
        {
          'outcome': input.outcome.dbValue,
          'inspected_qty': input.inspectedQty,
          'inspected_gross_weight_mg': input.inspectedGrossWeightMg,
          'inspected_touch_x100': input.inspectedTouchX100,
          'inspection_notes': Validators.nullIfBlank(input.inspectionNotes),
          'decision_reason': input.decisionReason.trim(),
          'stock_movement_id': movementId,
          'inspected_at': now,
          'inspected_by': actorProfileId,
          'updated_at': now,
          'sync_status': 'pending',
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, input.returnItemId],
      );

      // Update parent return status from inspected line outcomes.
      final allLines = await txn.query(
        'sales_return_items',
        columns: ['outcome'],
        where: 'business_id = ? AND return_id = ?',
        whereArgs: [businessId, returnId],
      );
      final outcomes = allLines
          .map((r) => ReturnOutcome.fromDbValue(r['outcome'] as String?))
          .toList();
      final ReturnStatus nextStatus;
      if (outcomes.any((o) => o == ReturnOutcome.pending)) {
        nextStatus = ReturnStatus.underInspection;
      } else if (outcomes.every((o) => o == ReturnOutcome.reject)) {
        nextStatus = ReturnStatus.rejected;
      } else if (outcomes.any((o) => o == ReturnOutcome.reject)) {
        nextStatus = ReturnStatus.partiallyApproved;
      } else {
        nextStatus = ReturnStatus.completed;
      }

      await txn.update(
        'sales_returns',
        {
          'status': nextStatus.dbValue,
          'updated_at': now,
          'updated_by': actorProfileId,
          'sync_status': 'pending',
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, returnId],
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'return.item_inspected',
        entityType: 'sales_return_items',
        entityId: input.returnItemId,
        after: {
          'outcome': input.outcome.dbValue,
          'inspected_qty': input.inspectedQty,
          'inspected_gross_mg': input.inspectedGrossWeightMg,
          'stock_movement_id': movementId,
        },
        reason: input.decisionReason.trim(),
      );
    });

    return (await getReturnById(businessId: businessId, returnId: returnId))!;
  }

  Future<List<SalesReturnItemRecord>> _loadItems(
    String businessId,
    String returnId,
  ) async {
    final rows = await _db.query(
      'sales_return_items',
      where: 'business_id = ? AND return_id = ?',
      whereArgs: [businessId, returnId],
      orderBy: 'created_at ASC',
    );
    return rows.map(SalesReturnItemRecord.fromMap).toList();
  }
}
