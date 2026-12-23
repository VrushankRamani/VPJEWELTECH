import 'dart:convert';

import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/document_number_service.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/finance.dart';
import '../../../shared/models/invoice.dart';
import '../../../shared/models/order.dart';
import '../../../shared/models/product.dart';
import '../../../shared/models/stock_movement.dart';
import '../../../shared/models/sync_status.dart';
import '../../inventory/data/sqlite_inventory_repository.dart';
import '../../ledger/data/sqlite_ledger_repository.dart';
import '../application/invoice_calculator.dart';

class InvoiceItemInput {
  const InvoiceItemInput({
    this.orderItemId,
    required this.productId,
    this.hsnCode,
    this.quantity = 0,
    required this.grossWeightMg,
    this.touchScaled,
    this.weightBasis = WeightBasis.fine,
    this.rateBasis = RateBasis.perGram,
    required this.baseRateE4PerG,
    this.markupBps = 0,
    required this.appliedRateE4PerG,
    this.rateRuleSource = 'manual',
    this.makingChargePaise = 0,
    this.wastageChargePaise = 0,
    this.otherChargePaise = 0,
    this.discountPaise = 0,
    this.gstBps = 0,
  });

  final String? orderItemId;
  final String productId;
  final String? hsnCode;
  final int quantity;
  final int grossWeightMg;
  final int? touchScaled;
  final WeightBasis weightBasis;
  final RateBasis rateBasis;
  final int baseRateE4PerG;
  final int markupBps;
  final int appliedRateE4PerG;
  final String rateRuleSource;
  final int makingChargePaise;
  final int wastageChargePaise;
  final int otherChargePaise;
  final int discountPaise;
  final int gstBps;
}

class CreateInvoiceInput {
  const CreateInvoiceInput({
    required this.businessId,
    required this.customerId,
    this.orderId,
    required this.invoiceDate,
    this.dueDate,
    this.isGstInvoice = true,
    this.gstMode = InvoiceGstMode.intraState,
    this.roundOffPaise = 0,
    this.paymentTermsDays = 0,
    this.notes,
    this.rateSourceDescription = 'Manual rate',
    this.manualRateOverrideReason,
    this.negativeStockOverrideReason,
    this.issueImmediately = false,
    required this.items,
  });

  final String businessId;
  final String customerId;
  final String? orderId;
  final String invoiceDate;
  final String? dueDate;
  final bool isGstInvoice;
  final InvoiceGstMode gstMode;
  final int roundOffPaise;
  final int paymentTermsDays;
  final String? notes;
  final String rateSourceDescription;
  final String? manualRateOverrideReason;
  final String? negativeStockOverrideReason;
  final bool issueImmediately;
  final List<InvoiceItemInput> items;
}

class SqliteInvoiceRepository {
  SqliteInvoiceRepository({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
    required this._inventoryRepository,
    SqliteLedgerRepository? ledgerRepository,
    this._documentNumbers = const DocumentNumberService(),
  }) : _ledgerRepository =
           ledgerRepository ??
           SqliteLedgerRepository(
             database: _database,
             idGenerator: _idGenerator,
             clock: _clock,
             mutationRecorder: _mutationRecorder,
           );

  final AppDatabase _database;
  final IdGenerator _idGenerator;
  final AppClock _clock;
  final LocalMutationRecorder _mutationRecorder;
  final SqliteInventoryRepository _inventoryRepository;
  final SqliteLedgerRepository _ledgerRepository;
  final DocumentNumberService _documentNumbers;

  Future<List<Invoice>> listInvoices({
    required String businessId,
    String? customerId,
    InvoiceStatus? status,
  }) async {
    final whereParts = <String>['business_id = ?'];
    final args = <Object?>[businessId];
    if (customerId != null && customerId.isNotEmpty) {
      whereParts.add('customer_id = ?');
      args.add(customerId);
    }
    if (status != null) {
      whereParts.add('status = ?');
      args.add(status.dbValue);
    }

    final rows = await _database.raw.query(
      'invoices',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'invoice_date DESC, created_at DESC',
    );

    final result = <Invoice>[];
    for (final row in rows) {
      final invId = row['id']! as String;
      final itemRows = await _database.raw.query(
        'invoice_items',
        where: 'business_id = ? AND invoice_id = ?',
        whereArgs: [businessId, invId],
        orderBy: 'created_at ASC',
      );
      result.add(
        Invoice.fromMap(row, items: itemRows.map(InvoiceItem.fromMap).toList()),
      );
    }
    return result;
  }

  Future<Invoice?> getInvoiceById({
    required String businessId,
    required String invoiceId,
  }) async {
    final rows = await _database.raw.query(
      'invoices',
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, invoiceId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final itemRows = await _database.raw.query(
      'invoice_items',
      where: 'business_id = ? AND invoice_id = ?',
      whereArgs: [businessId, invoiceId],
      orderBy: 'created_at ASC',
    );
    return Invoice.fromMap(
      rows.first,
      items: itemRows.map(InvoiceItem.fromMap).toList(),
    );
  }

  /// Derives Today's Sales and Period Sales strictly from issued non-cancelled
  /// invoices.
  Future<SalesSummary> getSalesSummary({
    required String businessId,
    required String todayIsoDate,
    required String periodStartIsoDate,
    required String periodEndIsoDate,
  }) async {
    final todayRes = await _database.raw.rawQuery(
      '''
      SELECT COALESCE(SUM(total_paise), 0) AS total, COUNT(*) AS cnt
      FROM invoices
      WHERE business_id = ? AND status = 'issued' AND invoice_date = ?
    ''',
      [businessId, todayIsoDate],
    );
    final periodRes = await _database.raw.rawQuery(
      '''
      SELECT COALESCE(SUM(total_paise), 0) AS total, COUNT(*) AS cnt
      FROM invoices
      WHERE business_id = ? AND status = 'issued'
        AND invoice_date >= ? AND invoice_date <= ?
    ''',
      [businessId, periodStartIsoDate, periodEndIsoDate],
    );
    return SalesSummary(
      todaySalesPaise: todayRes.first['total'] as int? ?? 0,
      todayBillCount: todayRes.first['cnt'] as int? ?? 0,
      periodSalesPaise: periodRes.first['total'] as int? ?? 0,
      periodBillCount: periodRes.first['cnt'] as int? ?? 0,
    );
  }

  Future<Invoice> createInvoice(
    CreateInvoiceInput input, {
    String? actorProfileId,
  }) async {
    if (input.items.isEmpty) {
      throw ArgumentError('Add at least one line item to the invoice.');
    }

    final now = _clock.nowIsoUtc();
    final invoiceId = _idGenerator.newId();
    final idempotencyKey = _idGenerator.newId();

    return _database.transaction((txn) async {
      final bizRows = await txn.query(
        'businesses',
        where: 'id = ?',
        whereArgs: [input.businessId],
        limit: 1,
      );
      if (bizRows.isEmpty) {
        throw StateError('Business not found.');
      }
      final biz = bizRows.first;

      final custRows = await txn.query(
        'customers',
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, input.customerId],
        limit: 1,
      );
      if (custRows.isEmpty) {
        throw StateError('Customer not found in active business.');
      }
      final cust = custRows.first;

      final settingsRows = await txn.query(
        'business_settings',
        where: 'business_id = ?',
        whereArgs: [input.businessId],
        limit: 1,
      );
      final settings = settingsRows.isEmpty ? null : settingsRows.first;
      final invoicePrefix = (settings?['invoice_prefix'] as String?) ?? 'INV';
      final rounding = RoundingPolicy.fromDb(
        settings?['rounding_policy'] as String?,
      );
      final termsSnapshot = settings?['bill_footer_terms'] as String?;

      // Drafts use a temporary label so cancelled drafts never consume numbers.
      final invoiceNumber = input.issueImmediately
          ? await _documentNumbers.nextNumber(
              txn,
              businessId: input.businessId,
              docType: 'invoice',
              prefix: invoicePrefix,
            )
          : 'DRAFT-${invoiceId.substring(0, 8).toUpperCase()}';

      final effectiveGstMode = input.isGstInvoice
          ? (input.gstMode == InvoiceGstMode.none
                ? InvoiceGstMode.intraState
                : input.gstMode)
          : InvoiceGstMode.none;

      final calcLines = <CalculatedInvoiceLine>[];
      final itemModels = <InvoiceItem>[];
      int totalDiscount = 0;

      for (final line in input.items) {
        final prodRows = await txn.query(
          'products',
          where: 'business_id = ? AND id = ?',
          whereArgs: [input.businessId, line.productId],
          limit: 1,
        );
        if (prodRows.isEmpty) {
          throw StateError('Product not found in active business.');
        }
        final prod = prodRows.first;
        final calc = InvoiceCalculator.calculateLine(
          quantity: line.quantity,
          grossWeightMg: line.grossWeightMg,
          touchScaled: line.touchScaled,
          weightBasis: line.weightBasis,
          rateBasis: line.rateBasis,
          appliedRateE4PerG: line.appliedRateE4PerG,
          makingChargePaise: line.makingChargePaise,
          wastageChargePaise: line.wastageChargePaise,
          otherChargePaise: line.otherChargePaise,
          discountPaise: line.discountPaise,
          isGstInvoice: input.isGstInvoice,
          gstBps: line.gstBps,
          policy: rounding,
        );
        calcLines.add(calc);
        totalDiscount += line.discountPaise;

        itemModels.add(
          InvoiceItem(
            id: _idGenerator.newId(),
            businessId: input.businessId,
            invoiceId: invoiceId,
            orderItemId: line.orderItemId,
            productId: line.productId,
            productNameSnapshot: prod['name']! as String,
            skuSnapshot: prod['sku'] as String?,
            hsnCode: _nullIfEmpty(line.hsnCode),
            quantity: line.quantity,
            grossWeightMg: line.grossWeightMg,
            touchScaled: line.touchScaled,
            fineWeightMg: calc.fineWeightMg,
            rateBasis: line.rateBasis,
            baseRateE4PerG: line.baseRateE4PerG,
            markupBps: line.markupBps,
            appliedRateE4PerG: line.appliedRateE4PerG,
            rateRuleSnapshotJson: jsonEncode({
              'source': line.rateRuleSource,
              'weight_basis': line.weightBasis.dbValue,
              'base_rate_e4_per_g': line.baseRateE4PerG,
              'markup_bps': line.markupBps,
              'applied_rate_e4_per_g': line.appliedRateE4PerG,
              'rounding_policy': rounding.dbValue,
            }),
            metalValuePaise: calc.metalValuePaise,
            makingChargePaise: line.makingChargePaise,
            wastageChargePaise: line.wastageChargePaise,
            otherChargePaise: line.otherChargePaise,
            discountPaise: line.discountPaise,
            taxableValuePaise: calc.taxableValuePaise,
            gstBps: input.isGstInvoice ? line.gstBps : 0,
            gstPaise: calc.gstPaise,
            lineTotalPaise: calc.lineTotalPaise,
            createdAt: now,
            updatedAt: now,
            createdBy: actorProfileId,
            updatedBy: actorProfileId,
          ),
        );
      }

      final totals = InvoiceCalculator.calculateTotals(
        lines: calcLines,
        totalDiscountPaise: totalDiscount,
        gstMode: effectiveGstMode,
        roundOffPaise: input.roundOffPaise,
      );

      final businessSnapshotJson = jsonEncode({
        'name': biz['name'],
        'legal_name': biz['legal_name'],
        'address': biz['address'],
        'city': biz['city'],
        'state': biz['state'],
        'pin_code': biz['pin_code'],
        'phone': biz['phone'],
        'email': biz['email'],
        'gstin': biz['gstin'],
      });
      final customerSnapshotJson = jsonEncode({
        'business_name': cust['business_name'],
        'contact_person': cust['contact_person'],
        'phone': cust['phone'],
        'email': cust['email'],
        'gstin': cust['gstin'],
        'billing_address': cust['billing_address'],
        'shipping_address': cust['shipping_address'],
        'city': cust['city'],
        'state': cust['state'],
        'pin_code': cust['pin_code'],
      });
      final rateSnapshotJson = jsonEncode({
        'description': input.rateSourceDescription,
        'manual_override_reason': input.manualRateOverrideReason,
        'captured_at': now,
        'rounding_policy': rounding.dbValue,
      });

      final invoice = Invoice(
        id: invoiceId,
        businessId: input.businessId,
        customerId: input.customerId,
        orderId: input.orderId,
        invoiceNumber: invoiceNumber,
        invoiceDate: input.invoiceDate,
        dueDate: _nullIfEmpty(input.dueDate),
        isGstInvoice: input.isGstInvoice,
        gstMode: effectiveGstMode,
        status: input.issueImmediately
            ? InvoiceStatus.issued
            : InvoiceStatus.draft,
        businessSnapshotJson: businessSnapshotJson,
        customerSnapshotJson: customerSnapshotJson,
        rateSnapshotJson: rateSnapshotJson,
        subtotalPaise: totals.subtotalPaise,
        discountPaise: totals.discountPaise,
        taxableValuePaise: totals.taxableValuePaise,
        cgstPaise: totals.cgstPaise,
        sgstPaise: totals.sgstPaise,
        igstPaise: totals.igstPaise,
        roundOffPaise: totals.roundOffPaise,
        totalPaise: totals.totalPaise,
        paymentTermsDays: input.paymentTermsDays,
        notes: _nullIfEmpty(input.notes),
        termsSnapshot: termsSnapshot,
        idempotencyKey: idempotencyKey,
        items: itemModels,
        createdAt: now,
        updatedAt: now,
        createdBy: actorProfileId,
        updatedBy: actorProfileId,
      );

      await txn.insert('invoices', invoice.toMap());
      for (final item in itemModels) {
        await txn.insert('invoice_items', item.toMap());
      }

      final deviceCode = await _getDeviceCode(txn);
      // Enqueue parent `invoices` and child `invoice_items` BEFORE
      // post-issue side effects so FIFO sync satisfies FK order.
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'invoices',
        entityId: invoiceId,
        operation: 'insert',
        payload: invoice.toMap(),
        idempotencyKey: idempotencyKey,
      );
      for (final item in itemModels) {
        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: input.businessId,
          entityType: 'invoice_items',
          entityId: item.id,
          operation: 'insert',
          payload: item.toMap(),
        );
      }

      if (input.issueImmediately) {
        await _postIssueEffects(
          txn,
          invoice: invoice,
          items: itemModels,
          negativeStockOverrideReason: input.negativeStockOverrideReason,
          actorProfileId: actorProfileId,
          now: now,
        );
      }

      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action: input.issueImmediately
            ? 'invoice_issued'
            : 'invoice_draft_created',
        entityType: 'invoices',
        entityId: invoiceId,
        after: invoice.toMap(),
        reason: input.manualRateOverrideReason,
        deviceCode: deviceCode,
      );

      return invoice;
    });
  }

  /// Edits a **draft** invoice (replacing items and recalculating totals).
  /// Strictly rejects issued or cancelled invoices (`BILL-06`).
  Future<Invoice> updateDraftInvoice({
    required String invoiceId,
    required CreateInvoiceInput input,
    String? actorProfileId,
  }) async {
    if (input.items.isEmpty) {
      throw ArgumentError('Invoice must contain at least one item row.');
    }
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'invoices',
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, invoiceId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Invoice not found in active business.');
      }
      final before = rows.first;
      if (before['status'] != InvoiceStatus.draft.dbValue) {
        throw StateError(
          'Only draft invoices can be edited. Issued snapshots are immutable.',
        );
      }

      final settingsRows = await txn.query(
        'business_settings',
        where: 'business_id = ?',
        whereArgs: [input.businessId],
        limit: 1,
      );
      final rounding = RoundingPolicy.fromDb(
        settingsRows.isEmpty
            ? null
            : settingsRows.first['rounding_policy'] as String?,
      );
      final effectiveGstMode = input.isGstInvoice
          ? (input.gstMode == InvoiceGstMode.none
                ? InvoiceGstMode.intraState
                : input.gstMode)
          : InvoiceGstMode.none;

      await txn.delete(
        'invoice_items',
        where: 'business_id = ? AND invoice_id = ?',
        whereArgs: [input.businessId, invoiceId],
      );

      final calcLines = <CalculatedInvoiceLine>[];
      final itemModels = <InvoiceItem>[];
      var totalDiscount = 0;

      for (final line in input.items) {
        final prodRows = await txn.query(
          'products',
          where: 'business_id = ? AND id = ?',
          whereArgs: [input.businessId, line.productId],
          limit: 1,
        );
        if (prodRows.isEmpty) {
          throw StateError('Product not found in active business.');
        }
        final prod = prodRows.first;
        final calc = InvoiceCalculator.calculateLine(
          quantity: line.quantity,
          grossWeightMg: line.grossWeightMg,
          touchScaled: line.touchScaled,
          weightBasis: line.weightBasis,
          rateBasis: line.rateBasis,
          appliedRateE4PerG: line.appliedRateE4PerG,
          makingChargePaise: line.makingChargePaise,
          wastageChargePaise: line.wastageChargePaise,
          otherChargePaise: line.otherChargePaise,
          discountPaise: line.discountPaise,
          isGstInvoice: input.isGstInvoice,
          gstBps: line.gstBps,
          policy: rounding,
        );
        calcLines.add(calc);
        totalDiscount += line.discountPaise;

        final item = InvoiceItem(
          id: _idGenerator.newId(),
          businessId: input.businessId,
          invoiceId: invoiceId,
          orderItemId: line.orderItemId,
          productId: line.productId,
          productNameSnapshot: prod['name']! as String,
          skuSnapshot: prod['sku'] as String?,
          hsnCode: _nullIfEmpty(line.hsnCode),
          quantity: line.quantity,
          grossWeightMg: line.grossWeightMg,
          touchScaled: line.touchScaled,
          fineWeightMg: calc.fineWeightMg,
          rateBasis: line.rateBasis,
          baseRateE4PerG: line.baseRateE4PerG,
          markupBps: line.markupBps,
          appliedRateE4PerG: line.appliedRateE4PerG,
          rateRuleSnapshotJson: jsonEncode({
            'source': line.rateRuleSource,
            'weight_basis': line.weightBasis.dbValue,
            'base_rate_e4_per_g': line.baseRateE4PerG,
            'markup_bps': line.markupBps,
            'applied_rate_e4_per_g': line.appliedRateE4PerG,
            'rounding_policy': rounding.dbValue,
          }),
          metalValuePaise: calc.metalValuePaise,
          makingChargePaise: line.makingChargePaise,
          wastageChargePaise: line.wastageChargePaise,
          otherChargePaise: line.otherChargePaise,
          discountPaise: line.discountPaise,
          taxableValuePaise: calc.taxableValuePaise,
          gstBps: input.isGstInvoice ? line.gstBps : 0,
          gstPaise: calc.gstPaise,
          lineTotalPaise: calc.lineTotalPaise,
          createdAt: now,
          updatedAt: now,
          createdBy: actorProfileId,
          updatedBy: actorProfileId,
        );
        await txn.insert('invoice_items', item.toMap());
        itemModels.add(item);
      }

      final totals = InvoiceCalculator.calculateTotals(
        lines: calcLines,
        totalDiscountPaise: totalDiscount,
        gstMode: effectiveGstMode,
        roundOffPaise: input.roundOffPaise,
      );

      final updatedMap = <String, Object?>{
        ...before,
        'customer_id': input.customerId,
        'order_id': input.orderId,
        'invoice_date': input.invoiceDate,
        'due_date': _nullIfEmpty(input.dueDate),
        'is_gst_invoice': input.isGstInvoice ? 1 : 0,
        'gst_mode': effectiveGstMode.dbValue,
        'subtotal_paise': totals.subtotalPaise,
        'discount_paise': totals.discountPaise,
        'taxable_value_paise': totals.taxableValuePaise,
        'cgst_paise': totals.cgstPaise,
        'sgst_paise': totals.sgstPaise,
        'igst_paise': totals.igstPaise,
        'round_off_paise': totals.roundOffPaise,
        'total_paise': totals.totalPaise,
        'payment_terms_days': input.paymentTermsDays,
        'notes': _nullIfEmpty(input.notes),
        'updated_at': now,
        'updated_by': actorProfileId ?? before['updated_by'],
        'sync_status': SyncStatus.pending.dbValue,
        'version': (before['version'] as int? ?? 1) + 1,
      };
      await txn.update(
        'invoices',
        updatedMap,
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, invoiceId],
      );
      final updated = Invoice.fromMap(updatedMap, items: itemModels);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'invoices',
        entityId: invoiceId,
        operation: 'update',
        payload: updatedMap,
      );
      for (final item in itemModels) {
        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: input.businessId,
          entityType: 'invoice_items',
          entityId: item.id,
          operation: 'insert',
          payload: item.toMap(),
        );
      }
      return updated;
    });
  }

  /// Issues an existing draft invoice, assigning a permanent unique invoice
  /// number and posting sale stock movements atomically.
  Future<Invoice> issueDraftInvoice({
    required String businessId,
    required String invoiceId,
    String? negativeStockOverrideReason,
    String? actorProfileId,
  }) async {
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'invoices',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, invoiceId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Invoice not found in active business.');
      }
      final before = rows.first;
      if (before['status'] != InvoiceStatus.draft.dbValue) {
        throw StateError('Only draft invoices can be issued.');
      }

      final settingsRows = await txn.query(
        'business_settings',
        columns: ['invoice_prefix'],
        where: 'business_id = ?',
        whereArgs: [businessId],
        limit: 1,
      );
      final prefix = settingsRows.isEmpty
          ? 'INV'
          : (settingsRows.first['invoice_prefix'] as String? ?? 'INV');
      final invoiceNumber = await _documentNumbers.nextNumber(
        txn,
        businessId: businessId,
        docType: 'invoice',
        prefix: prefix,
      );

      final updatedMap = <String, Object?>{
        ...before,
        'invoice_number': invoiceNumber,
        'status': InvoiceStatus.issued.dbValue,
        'updated_at': now,
        'updated_by': actorProfileId ?? before['updated_by'],
        'sync_status': SyncStatus.pending.dbValue,
        'version': (before['version'] as int? ?? 1) + 1,
      };
      await txn.update(
        'invoices',
        updatedMap,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, invoiceId],
      );

      final itemRows = await txn.query(
        'invoice_items',
        where: 'business_id = ? AND invoice_id = ?',
        whereArgs: [businessId, invoiceId],
      );
      final items = itemRows.map(InvoiceItem.fromMap).toList();
      final issued = Invoice.fromMap(updatedMap, items: items);

      await _postIssueEffects(
        txn,
        invoice: issued,
        items: items,
        negativeStockOverrideReason: negativeStockOverrideReason,
        actorProfileId: actorProfileId,
        now: now,
      );

      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'invoices',
        entityId: invoiceId,
        operation: 'update',
        payload: updatedMap,
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: 'invoice_issued',
        entityType: 'invoices',
        entityId: invoiceId,
        before: before,
        after: updatedMap,
        deviceCode: await _getDeviceCode(txn),
      );
      return issued;
    });
  }

  /// Cancels an issued invoice (`BILL-07`) with required reason.
  ///
  /// Never deletes rows; posts opposing `'reversal'` entries in
  /// `stock_movements` and reverts linked `order_items.billed_*`.
  Future<Invoice> cancelIssuedInvoice({
    required String businessId,
    required String invoiceId,
    required String reason,
    String? actorProfileId,
  }) async {
    if (reason.trim().isEmpty) {
      throw ArgumentError('A cancellation reason is required.');
    }

    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'invoices',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, invoiceId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Invoice not found in active business.');
      }
      final before = rows.first;
      if (before['status'] != InvoiceStatus.issued.dbValue) {
        throw StateError('Only issued invoices can be cancelled.');
      }

      final updatedMap = <String, Object?>{
        ...before,
        'status': InvoiceStatus.cancelled.dbValue,
        'cancellation_reason': reason.trim(),
        'cancelled_at': now,
        'cancelled_by': actorProfileId,
        'updated_at': now,
        'updated_by': actorProfileId,
        'sync_status': SyncStatus.pending.dbValue,
        'version': (before['version'] as int? ?? 1) + 1,
      };
      await txn.update(
        'invoices',
        updatedMap,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, invoiceId],
      );

      // Post reversal stock movements for every sale row from this invoice.
      final saleRows = await txn.query(
        'stock_movements',
        where:
            "business_id = ? AND source_type = 'invoice' AND source_id = ? AND movement_type = 'sale'",
        whereArgs: [businessId, invoiceId],
      );
      for (final sale in saleRows) {
        await _inventoryRepository.postMovementInTxn(
          txn,
          PostStockMovementInput(
            businessId: businessId,
            movementDate: now.substring(0, 10),
            stockBucket: StockBucket.fromDb(sale['stock_bucket'] as String?),
            productId: sale['product_id'] as String?,
            orderId: sale['order_id'] as String?,
            movementType: StockMovementType.reversal,
            direction: MovementDirection.stockIn,
            quantity: (sale['quantity_delta'] as int? ?? 0).abs(),
            weightMg: (sale['weight_delta_mg'] as int? ?? 0).abs(),
            touchScaled: sale['touch_scaled'] as int?,
            sourceType: 'invoice_cancellation',
            sourceId: invoiceId,
            reversalOfId: sale['id'] as String?,
            notes: 'Cancelled ${before['invoice_number']}: ${reason.trim()}',
          ),
          actorProfileId: actorProfileId,
        );
      }

      // Post reversal credit entry to ledger_entries for the cancelled invoice.
      if ((before['total_paise'] as int? ?? 0) > 0) {
        final origDebit = await txn.query(
          'ledger_entries',
          columns: ['id'],
          where:
              "business_id = ? AND source_type = 'invoice' AND source_id = ? AND entry_type = 'invoice_debit'",
          whereArgs: [businessId, invoiceId],
          limit: 1,
        );
        await _ledgerRepository.postEntryInTxn(
          txn,
          PostLedgerEntryInput(
            businessId: businessId,
            customerId: before['customer_id']! as String,
            entryDate: now.substring(0, 10),
            entryType: LedgerEntryType.reversal,
            creditPaise: before['total_paise']! as int,
            sourceType: 'invoice_cancellation',
            sourceId: invoiceId,
            reversalOfId: origDebit.isEmpty
                ? null
                : origDebit.first['id'] as String?,
            description:
                'Cancelled ${before['invoice_number']}: ${reason.trim()}',
          ),
          actorProfileId: actorProfileId,
        );
      }

      // Revert linked order_items billed totals.
      final itemRows = await txn.query(
        'invoice_items',
        where: 'business_id = ? AND invoice_id = ?',
        whereArgs: [businessId, invoiceId],
      );
      for (final item in itemRows) {
        final orderItemId = item['order_item_id'] as String?;
        if (orderItemId != null) {
          await txn.rawUpdate(
            '''
            UPDATE order_items
            SET billed_quantity = MAX(0, billed_quantity - ?),
                billed_weight_mg = MAX(0, billed_weight_mg - ?),
                updated_at = ?,
                updated_by = ?,
                sync_status = ?,
                version = version + 1
            WHERE business_id = ? AND id = ?
          ''',
            [
              item['quantity'] as int? ?? 0,
              item['gross_weight_mg'] as int? ?? 0,
              now,
              actorProfileId,
              SyncStatus.pending.dbValue,
              businessId,
              orderItemId,
            ],
          );
          final updatedOi = await txn.query(
            'order_items',
            where: 'business_id = ? AND id = ?',
            whereArgs: [businessId, orderItemId],
            limit: 1,
          );
          if (updatedOi.isNotEmpty) {
            await _mutationRecorder.enqueueOutbox(
              txn,
              businessId: businessId,
              entityType: 'order_items',
              entityId: orderItemId,
              operation: 'update',
              payload: updatedOi.first,
            );
          }
        }
      }

      final orderId = before['order_id'] as String?;
      if (orderId != null) {
        await txn.rawUpdate(
          '''
          UPDATE orders
          SET status = 'packed',
              updated_at = ?,
              updated_by = ?,
              sync_status = ?,
              version = version + 1
          WHERE business_id = ? AND id = ? AND status = 'completed'
        ''',
          [
            now,
            actorProfileId,
            SyncStatus.pending.dbValue,
            businessId,
            orderId,
          ],
        );
        final updatedOrder = await txn.query(
          'orders',
          where: 'business_id = ? AND id = ?',
          whereArgs: [businessId, orderId],
          limit: 1,
        );
        if (updatedOrder.isNotEmpty) {
          await _mutationRecorder.enqueueOutbox(
            txn,
            businessId: businessId,
            entityType: 'orders',
            entityId: orderId,
            operation: 'update',
            payload: updatedOrder.first,
          );
        }
      }

      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'invoices',
        entityId: invoiceId,
        operation: 'update',
        payload: updatedMap,
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: 'invoice_cancelled',
        entityType: 'invoices',
        entityId: invoiceId,
        before: before,
        after: updatedMap,
        reason: reason.trim(),
        deviceCode: await _getDeviceCode(txn),
      );

      return Invoice.fromMap(
        updatedMap,
        items: itemRows.map(InvoiceItem.fromMap).toList(),
      );
    });
  }

  Future<void> _postIssueEffects(
    dynamic txn, {
    required Invoice invoice,
    required List<InvoiceItem> items,
    String? negativeStockOverrideReason,
    String? actorProfileId,
    required String now,
  }) async {
    // Post invoice debit to append-only financial ledger.
    if (invoice.totalPaise > 0) {
      await _ledgerRepository.postEntryInTxn(
        txn,
        PostLedgerEntryInput(
          businessId: invoice.businessId,
          customerId: invoice.customerId,
          entryDate: invoice.invoiceDate,
          entryType: LedgerEntryType.invoiceDebit,
          debitPaise: invoice.totalPaise,
          sourceType: 'invoice',
          sourceId: invoice.id,
          description: 'Invoice ${invoice.invoiceNumber}',
        ),
        actorProfileId: actorProfileId,
      );
    }

    for (final item in items) {
      await _inventoryRepository.postMovementInTxn(
        txn,
        PostStockMovementInput(
          businessId: invoice.businessId,
          movementDate: invoice.invoiceDate,
          stockBucket: StockBucket.finishedGoods,
          productId: item.productId,
          orderId: invoice.orderId,
          movementType: StockMovementType.sale,
          direction: MovementDirection.stockOut,
          quantity: item.quantity,
          weightMg: item.grossWeightMg,
          touchScaled: item.touchScaled,
          sourceType: 'invoice',
          sourceId: invoice.id,
          overrideReason: negativeStockOverrideReason,
          notes: 'Billed on ${invoice.invoiceNumber}',
        ),
        actorProfileId: actorProfileId,
      );

      if (item.orderItemId != null) {
        await txn.rawUpdate(
          '''
          UPDATE order_items
          SET billed_quantity = billed_quantity + ?,
              billed_weight_mg = billed_weight_mg + ?,
              updated_at = ?,
              updated_by = ?,
              sync_status = ?,
              version = version + 1
          WHERE business_id = ? AND id = ?
        ''',
          [
            item.quantity,
            item.grossWeightMg,
            now,
            actorProfileId,
            SyncStatus.pending.dbValue,
            invoice.businessId,
            item.orderItemId,
          ],
        );
        final updatedOi = await txn.query(
          'order_items',
          where: 'business_id = ? AND id = ?',
          whereArgs: [invoice.businessId, item.orderItemId],
          limit: 1,
        );
        if (updatedOi.isNotEmpty) {
          await _mutationRecorder.enqueueOutbox(
            txn,
            businessId: invoice.businessId,
            entityType: 'order_items',
            entityId: item.orderItemId!,
            operation: 'update',
            payload: updatedOi.first,
          );
        }
      }
    }

    if (invoice.orderId != null) {
      final orderItems =
          await txn.query(
                'order_items',
                where: 'business_id = ? AND order_id = ?',
                whereArgs: [invoice.businessId, invoice.orderId],
              )
              as List<Map<String, Object?>>;
      final fullyBilled =
          orderItems.isNotEmpty &&
          orderItems.every((r) {
            final targetWt = r['target_gross_weight_mg'] as int? ?? 0;
            final billedWt = r['billed_weight_mg'] as int? ?? 0;
            final targetQty = r['quantity'] as int? ?? 0;
            final billedQty = r['billed_quantity'] as int? ?? 0;
            return (targetWt > 0 && billedWt >= targetWt) ||
                (targetWt == 0 && targetQty > 0 && billedQty >= targetQty);
          });
      if (fullyBilled) {
        await txn.rawUpdate(
          '''
          UPDATE orders
          SET status = ?,
              updated_at = ?,
              updated_by = ?,
              sync_status = ?,
              version = version + 1
          WHERE business_id = ? AND id = ?
        ''',
          [
            OrderStatus.completed.dbValue,
            now,
            actorProfileId,
            SyncStatus.pending.dbValue,
            invoice.businessId,
            invoice.orderId,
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
