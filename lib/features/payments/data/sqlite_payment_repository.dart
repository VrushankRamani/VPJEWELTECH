import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/document_number_service.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../shared/models/finance.dart';
import '../../../shared/models/sync_status.dart';
import '../../ledger/data/sqlite_ledger_repository.dart';

class PaymentAllocationInput {
  const PaymentAllocationInput({
    required this.invoiceId,
    required this.allocatedPaise,
  });

  final String invoiceId;
  final int allocatedPaise;
}

class RecordPaymentInput {
  const RecordPaymentInput({
    required this.businessId,
    required this.customerId,
    required this.paymentDate,
    required this.amountPaise,
    required this.method,
    this.referenceNo,
    this.notes,
    this.allocations = const [],
  });

  final String businessId;
  final String customerId;
  final String paymentDate;
  final int amountPaise;
  final PaymentMethod method;
  final String? referenceNo;
  final String? notes;
  final List<PaymentAllocationInput> allocations;
}

class SqlitePaymentRepository {
  SqlitePaymentRepository({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
    required this._ledgerRepository,
    this._documentNumbers = const DocumentNumberService(),
  });

  final AppDatabase _database;
  final IdGenerator _idGenerator;
  final AppClock _clock;
  final LocalMutationRecorder _mutationRecorder;
  final SqliteLedgerRepository _ledgerRepository;
  final DocumentNumberService _documentNumbers;

  Future<List<Payment>> listPayments({
    required String businessId,
    String? customerId,
    int limit = 200,
  }) async {
    final whereParts = <String>['p.business_id = ?'];
    final args = <Object?>[businessId];
    if (customerId != null && customerId.isNotEmpty) {
      whereParts.add('p.customer_id = ?');
      args.add(customerId);
    }
    args.add(limit);

    final rows = await _database.raw.rawQuery('''
      SELECT p.*, c.business_name AS customer_name
      FROM payments p
      JOIN customers c ON c.id = p.customer_id AND c.business_id = p.business_id
      WHERE ${whereParts.join(' AND ')}
      ORDER BY p.payment_date DESC, p.created_at DESC
      LIMIT ?
    ''', args);

    final result = <Payment>[];
    for (final row in rows) {
      final pid = row['id']! as String;
      final allocRows = await _database.raw.rawQuery(
        '''
        SELECT pa.*, i.invoice_number
        FROM payment_allocations pa
        JOIN invoices i ON i.id = pa.invoice_id AND i.business_id = pa.business_id
        WHERE pa.business_id = ? AND pa.payment_id = ?
      ''',
        [businessId, pid],
      );
      result.add(
        Payment.fromMap(
          row,
          allocations: allocRows.map(PaymentAllocation.fromMap).toList(),
        ),
      );
    }
    return result;
  }

  /// Derives paid, credit-notes-applied, and remaining balance due live from
  /// posted payments & issued credit notes (never mutates `invoices`).
  Future<InvoicePaymentSummary> getInvoicePaymentSummary({
    required String businessId,
    required String invoiceId,
  }) async {
    final invRows = await _database.raw.query(
      'invoices',
      columns: ['total_paise'],
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, invoiceId],
      limit: 1,
    );
    if (invRows.isEmpty) {
      return const InvoicePaymentSummary(
        invoiceTotalPaise: 0,
        amountPaidPaise: 0,
        creditNotesAppliedPaise: 0,
      );
    }
    final total = invRows.first['total_paise'] as int? ?? 0;

    final paidRes = await _database.raw.rawQuery(
      '''
      SELECT COALESCE(SUM(pa.allocated_paise), 0) AS paid
      FROM payment_allocations pa
      JOIN payments p ON p.id = pa.payment_id AND p.business_id = pa.business_id
      WHERE pa.business_id = ? AND pa.invoice_id = ? AND p.status = 'posted'
    ''',
      [businessId, invoiceId],
    );
    final cnRes = await _database.raw.rawQuery(
      '''
      SELECT COALESCE(SUM(amount_paise), 0) AS cn
      FROM credit_notes
      WHERE business_id = ? AND invoice_id = ? AND status = 'issued'
    ''',
      [businessId, invoiceId],
    );

    return InvoicePaymentSummary(
      invoiceTotalPaise: total,
      amountPaidPaise: paidRes.first['paid'] as int? ?? 0,
      creditNotesAppliedPaise: cnRes.first['cn'] as int? ?? 0,
    );
  }

  Future<Payment> recordPayment(
    RecordPaymentInput input, {
    String? actorProfileId,
  }) {
    return _database.transaction(
      (txn) => recordPaymentInTxn(txn, input, actorProfileId: actorProfileId),
    );
  }

  /// Atomically posts ONE `'payment_credit'` row for the full `amountPaise`
  /// plus optional `payment_allocations` (zero double-subtraction!).
  Future<Payment> recordPaymentInTxn(
    Transaction txn,
    RecordPaymentInput input, {
    String? actorProfileId,
  }) async {
    if (input.amountPaise <= 0) {
      throw ArgumentError('Payment amount must be greater than zero.');
    }
    final allocSum = input.allocations.fold<int>(
      0,
      (sum, a) => sum + a.allocatedPaise,
    );
    if (allocSum > input.amountPaise) {
      throw ArgumentError('Total allocations cannot exceed payment amount.');
    }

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

    final now = _clock.nowIsoUtc();
    final paymentNumber = await _documentNumbers.nextNumber(
      txn,
      businessId: input.businessId,
      docType: 'payment',
      prefix: 'PAY',
    );
    final paymentId = _idGenerator.newId();
    final idemKey = _idGenerator.newId();

    final payment = Payment(
      id: paymentId,
      businessId: input.businessId,
      customerId: input.customerId,
      customerName: custRows.first['business_name'] as String?,
      paymentNumber: paymentNumber,
      paymentDate: input.paymentDate,
      amountPaise: input.amountPaise,
      method: input.method,
      referenceNo: _nullIfEmpty(input.referenceNo),
      notes: _nullIfEmpty(input.notes),
      status: PaymentStatus.posted,
      idempotencyKey: idemKey,
      createdAt: now,
      updatedAt: now,
      createdBy: actorProfileId,
      updatedBy: actorProfileId,
    );
    await txn.insert('payments', payment.toMap());

    final savedAllocs = <PaymentAllocation>[];
    for (final alloc in input.allocations) {
      if (alloc.allocatedPaise <= 0) {
        throw ArgumentError('Allocation amount must be greater than zero.');
      }
      final invRows = await txn.query(
        'invoices',
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, alloc.invoiceId],
        limit: 1,
      );
      if (invRows.isEmpty) {
        throw StateError('Invoice not found in active business.');
      }
      final inv = invRows.first;
      if (inv['customer_id'] != input.customerId) {
        throw StateError('Invoice belongs to a different customer.');
      }
      if (inv['status'] != 'issued') {
        throw StateError('Can only allocate payments to issued invoices.');
      }

      // Compute remaining invoice balance due inside transaction.
      final paidRes = await txn.rawQuery(
        '''
        SELECT COALESCE(SUM(pa.allocated_paise), 0) AS paid
        FROM payment_allocations pa
        JOIN payments p ON p.id = pa.payment_id AND p.business_id = pa.business_id
        WHERE pa.business_id = ? AND pa.invoice_id = ? AND p.status = 'posted'
      ''',
        [input.businessId, alloc.invoiceId],
      );
      final cnRes = await txn.rawQuery(
        '''
        SELECT COALESCE(SUM(amount_paise), 0) AS cn
        FROM credit_notes
        WHERE business_id = ? AND invoice_id = ? AND status = 'issued'
      ''',
        [input.businessId, alloc.invoiceId],
      );
      final remDue =
          (inv['total_paise'] as int? ?? 0) -
          (paidRes.first['paid'] as int? ?? 0) -
          (cnRes.first['cn'] as int? ?? 0);
      if (alloc.allocatedPaise > remDue) {
        throw StateError(
          'Allocation exceeds remaining balance due for ${inv['invoice_number']}.',
        );
      }

      final allocId = _idGenerator.newId();
      final allocMap = <String, Object?>{
        'id': allocId,
        'business_id': input.businessId,
        'payment_id': paymentId,
        'invoice_id': alloc.invoiceId,
        'allocated_paise': alloc.allocatedPaise,
        'allocated_at': now,
        'created_by': actorProfileId,
        'sync_status': SyncStatus.pending.dbValue,
      };
      await txn.insert('payment_allocations', allocMap);
      savedAllocs.add(
        PaymentAllocation(
          id: allocId,
          businessId: input.businessId,
          paymentId: paymentId,
          invoiceId: alloc.invoiceId,
          invoiceNumber: inv['invoice_number'] as String?,
          allocatedPaise: alloc.allocatedPaise,
          allocatedAt: now,
        ),
      );
    }

    // Post ONE credit entry for the FULL payment amount (never sum allocations).
    await _ledgerRepository.postEntryInTxn(
      txn,
      PostLedgerEntryInput(
        businessId: input.businessId,
        customerId: input.customerId,
        entryDate: input.paymentDate,
        entryType: LedgerEntryType.paymentCredit,
        creditPaise: input.amountPaise,
        sourceType: 'payment',
        sourceId: paymentId,
        description:
            'Payment $paymentNumber (${input.method.label})'
            '${input.referenceNo == null || input.referenceNo!.trim().isEmpty ? '' : ' Ref: ${input.referenceNo!.trim()}'}',
      ),
      actorProfileId: actorProfileId,
    );

    // Enqueue parent `payments` BEFORE child `payment_allocations` for FK order.
    await _mutationRecorder.enqueueOutbox(
      txn,
      businessId: input.businessId,
      entityType: 'payments',
      entityId: paymentId,
      operation: 'insert',
      payload: payment.toMap(),
      idempotencyKey: idemKey,
    );
    for (final alloc in savedAllocs) {
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'payment_allocations',
        entityId: alloc.id,
        operation: 'insert',
        payload: {
          'id': alloc.id,
          'business_id': alloc.businessId,
          'payment_id': alloc.paymentId,
          'invoice_id': alloc.invoiceId,
          'allocated_paise': alloc.allocatedPaise,
          'allocated_at': alloc.allocatedAt,
          'created_by': actorProfileId,
          'sync_status': SyncStatus.pending.dbValue,
        },
      );
    }
    await _mutationRecorder.writeAuditLog(
      txn,
      businessId: input.businessId,
      actorProfileId: actorProfileId,
      action: 'payment_recorded',
      entityType: 'payments',
      entityId: paymentId,
      after: payment.toMap(),
      deviceCode: await _getDeviceCode(txn),
    );

    return Payment.fromMap(payment.toMap(), allocations: savedAllocs);
  }

  /// Reverses a posted payment without deleting original rows.
  Future<Payment> reversePayment({
    required String businessId,
    required String paymentId,
    required String reason,
    String? actorProfileId,
  }) async {
    if (reason.trim().isEmpty) {
      throw ArgumentError('A reason is required to reverse a payment.');
    }
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'payments',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, paymentId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Payment not found in active business.');
      }
      final before = rows.first;
      if (before['status'] == PaymentStatus.reversed.dbValue) {
        throw StateError('Payment is already reversed.');
      }

      final updatedMap = <String, Object?>{
        ...before,
        'status': PaymentStatus.reversed.dbValue,
        'reversal_reason': reason.trim(),
        'updated_at': now,
        'updated_by': actorProfileId,
        'sync_status': SyncStatus.pending.dbValue,
        'version': (before['version'] as int? ?? 1) + 1,
      };
      await txn.update(
        'payments',
        updatedMap,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, paymentId],
      );

      final origLedger = await txn.query(
        'ledger_entries',
        columns: ['id'],
        where:
            "business_id = ? AND source_type = 'payment' AND source_id = ? AND entry_type = 'payment_credit'",
        whereArgs: [businessId, paymentId],
        limit: 1,
      );
      await _ledgerRepository.postEntryInTxn(
        txn,
        PostLedgerEntryInput(
          businessId: businessId,
          customerId: before['customer_id']! as String,
          entryDate: now.substring(0, 10),
          entryType: LedgerEntryType.reversal,
          debitPaise: before['amount_paise']! as int,
          sourceType: 'payment_reversal',
          sourceId: paymentId,
          reversalOfId: origLedger.isEmpty
              ? null
              : origLedger.first['id'] as String?,
          description: 'Reversed ${before['payment_number']}: ${reason.trim()}',
        ),
        actorProfileId: actorProfileId,
      );

      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'payments',
        entityId: paymentId,
        operation: 'update',
        payload: updatedMap,
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: 'payment_reversed',
        entityType: 'payments',
        entityId: paymentId,
        before: before,
        after: updatedMap,
        reason: reason.trim(),
        deviceCode: await _getDeviceCode(txn),
      );

      return Payment.fromMap(updatedMap);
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
