import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/repositories/sqlite_audit_repository.dart';
import '../../../core/database/repositories/sqlite_sequence_repository.dart';
import '../../../core/sync/sync_outbox_helper.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';
import '../../billing/data/sqlite_billing_repository.dart';
import '../domain/payment_models.dart';
import '../domain/payment_repository.dart';

String _fiscalYearCode(DateTime date) {
  final startYear = date.month >= 4 ? date.year : date.year - 1;
  final endYear = startYear + 1;
  return '${(startYear % 100).toString().padLeft(2, '0')}'
      '${(endYear % 100).toString().padLeft(2, '0')}';
}

final class SqlitePaymentRepository implements PaymentRepository {
  SqlitePaymentRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<List<PaymentRecord>> listPayments({
    required String businessId,
    String? customerId,
    String searchQuery = '',
  }) async {
    final whereClauses = <String>['p.business_id = ?'];
    final args = <Object?>[businessId];
    if (customerId != null && customerId.isNotEmpty) {
      whereClauses.add('p.customer_id = ?');
      args.add(customerId);
    }
    final q = searchQuery.trim();
    if (q.isNotEmpty) {
      final like = '%${q.toLowerCase()}%';
      whereClauses.add(
        '(LOWER(p.payment_number) LIKE ? OR LOWER(c.name) LIKE ?)',
      );
      args.addAll([like, like]);
    }

    final rows = await _db.rawQuery('''
      SELECT
        p.*,
        c.name AS customer_name,
        COALESCE((
          SELECT SUM(CASE WHEN pa.is_reversal = 0 THEN pa.amount_paise ELSE -pa.amount_paise END)
          FROM payment_allocations pa
          WHERE pa.business_id = p.business_id AND pa.payment_id = p.id
        ), 0) AS allocated_amount_paise
      FROM payments p
      INNER JOIN customers c
        ON c.business_id = p.business_id AND c.id = p.customer_id
      WHERE ${whereClauses.join(' AND ')}
      ORDER BY p.payment_date DESC, p.created_at DESC
      ''', args);

    return rows.map(PaymentRecord.fromMap).toList();
  }

  @override
  Future<PaymentRecord> recordPayment({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreatePaymentInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (input.amountPaise <= 0) {
      throw ArgumentError('Payment amount must be greater than zero.');
    }

    var totalAlloc = 0;
    for (final a in input.allocations) {
      if (a.amountPaise <= 0) {
        throw ArgumentError('Allocation amount must be positive.');
      }
      totalAlloc += a.amountPaise;
    }
    if (totalAlloc > input.amountPaise) {
      throw StateError(
        'Total allocations (${MoneyPaise(totalAlloc).formatInr()}) cannot exceed payment amount (${MoneyPaise(input.amountPaise).formatInr()}).',
      );
    }

    final paymentId = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final custRows = await txn.query(
        'customers',
        where: 'business_id = ? AND id = ? AND is_deleted = 0',
        whereArgs: [businessId, input.customerId],
        limit: 1,
      );
      if (custRows.isEmpty) {
        throw ArgumentError('Customer not found in active business.');
      }

      final fy = includeFiscalYear ? _fiscalYearCode(input.paymentDate) : '';
      final payNumber = await allocateDocumentNumberInTransaction(
        txn,
        businessId: businessId,
        docType: DocumentType.payment,
        deviceCode: deviceCode,
        fiscalYear: fy,
        uuid: _uuid,
      );

      // ONE append-only ledger credit per payment (allocations NEVER post extra ledger rows!).
      final ledgerId = _uuid.v4();
      final ledgerPayload = <String, Object?>{
        'id': ledgerId,
        'business_id': businessId,
        'customer_id': input.customerId,
        'entry_date': input.paymentDate.toUtc().toIso8601String(),
        'entry_type': 'payment_credit',
        'debit_paise': 0,
        'credit_paise': input.amountPaise,
        'source_type': 'payment',
        'source_id': paymentId,
        'description': 'Payment $payNumber (${input.method.label})',
        'created_at': now,
        'created_by': actorProfileId,
        'sync_status': 'pending',
      };
      await txn.insert('ledger_entries', ledgerPayload);

      final payPayload = <String, Object?>{
        'id': paymentId,
        'business_id': businessId,
        'payment_number': payNumber,
        'customer_id': input.customerId,
        'payment_date': input.paymentDate.toUtc().toIso8601String(),
        'amount_paise': input.amountPaise,
        'payment_method': input.method.dbValue,
        'reference_number': Validators.nullIfBlank(input.referenceNumber),
        'notes': Validators.nullIfBlank(input.notes),
        'status': PaymentStatus.posted.dbValue,
        'ledger_entry_id': ledgerId,
        'created_at': now,
        'updated_at': now,
        'created_by': actorProfileId,
        'updated_by': actorProfileId,
        'row_version': 1,
        'sync_status': 'pending',
      };
      await txn.insert('payments', payPayload);

      for (final alloc in input.allocations) {
        await _insertValidatedAllocation(
          txn,
          businessId: businessId,
          customerId: input.customerId,
          paymentId: paymentId,
          invoiceId: alloc.invoiceId,
          amountPaise: alloc.amountPaise,
          now: now,
          actorProfileId: actorProfileId,
        );
      }

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'payments',
        entityId: paymentId,
        operation: 'insert',
        payload: payPayload,
        uuid: _uuid,
      );
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'ledger_entries',
        entityId: ledgerId,
        operation: 'insert',
        payload: ledgerPayload,
        uuid: _uuid,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'payment.received',
        entityType: 'payments',
        entityId: paymentId,
        after: {
          'payment_number': payNumber,
          'amount_paise': input.amountPaise,
          'allocated_paise': totalAlloc,
          'method': input.method.dbValue,
        },
      );
    });

    final rows = await _db.rawQuery(
      '''
      SELECT
        p.*,
        c.name AS customer_name,
        COALESCE((
          SELECT SUM(CASE WHEN pa.is_reversal = 0 THEN pa.amount_paise ELSE -pa.amount_paise END)
          FROM payment_allocations pa
          WHERE pa.business_id = p.business_id AND pa.payment_id = p.id
        ), 0) AS allocated_amount_paise
      FROM payments p
      INNER JOIN customers c
        ON c.business_id = p.business_id AND c.id = p.customer_id
      WHERE p.business_id = ? AND p.id = ?
      LIMIT 1
      ''',
      [businessId, paymentId],
    );
    return PaymentRecord.fromMap(rows.first);
  }

  @override
  Future<void> allocateAdvance({
    required String businessId,
    required String paymentId,
    required String invoiceId,
    required int amountPaise,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (amountPaise <= 0) {
      throw ArgumentError('Allocation amount must be positive.');
    }
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final pRows = await txn.rawQuery(
        '''
        SELECT
          p.*,
          COALESCE((
            SELECT SUM(CASE WHEN pa.is_reversal = 0 THEN pa.amount_paise ELSE -pa.amount_paise END)
            FROM payment_allocations pa
            WHERE pa.business_id = p.business_id AND pa.payment_id = p.id
          ), 0) AS allocated_paise
        FROM payments p
        WHERE p.business_id = ? AND p.id = ?
        LIMIT 1
        ''',
        [businessId, paymentId],
      );
      if (pRows.isEmpty) {
        throw ArgumentError('Payment not found in active business.');
      }
      final payment = pRows.first;
      if (payment['status'] != 'posted') {
        throw StateError('Cannot allocate a reversed payment.');
      }
      final payAmt = payment['amount_paise']! as int;
      final alreadyAlloc = (payment['allocated_paise'] as int?) ?? 0;
      final availableAdvance = payAmt - alreadyAlloc;
      if (amountPaise > availableAdvance) {
        throw StateError(
          'Over-allocation blocked: only ${MoneyPaise(availableAdvance).formatInr()} unallocated advance remaining.',
        );
      }

      await _insertValidatedAllocation(
        txn,
        businessId: businessId,
        customerId: payment['customer_id']! as String,
        paymentId: paymentId,
        invoiceId: invoiceId,
        amountPaise: amountPaise,
        now: now,
        actorProfileId: actorProfileId,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'payment.advance_allocated',
        entityType: 'payment_allocations',
        entityId: paymentId,
        after: {'invoice_id': invoiceId, 'amount_paise': amountPaise},
      );
    });
  }

  @override
  Future<PaymentRecord> reversePayment({
    required String businessId,
    required String paymentId,
    required String reason,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (reason.trim().isEmpty) {
      throw ArgumentError('A reason is required to reverse a payment.');
    }
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final pRows = await txn.query(
        'payments',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, paymentId],
        limit: 1,
      );
      if (pRows.isEmpty) {
        throw ArgumentError('Payment not found in active business.');
      }
      final p = pRows.first;
      if (p['status'] == 'reversed') {
        throw StateError('Payment is already reversed.');
      }

      // Reverse original ledger credit via debit entry.
      final revLedgerId = _uuid.v4();
      await txn.insert('ledger_entries', {
        'id': revLedgerId,
        'business_id': businessId,
        'customer_id': p['customer_id']! as String,
        'entry_date': now,
        'entry_type': 'reversal',
        'debit_paise': p['amount_paise']! as int,
        'credit_paise': 0,
        'source_type': 'payment_reversal',
        'source_id': paymentId,
        'reversal_of_id': p['ledger_entry_id'] as String?,
        'description': 'Reversal of ${p['payment_number']}: ${reason.trim()}',
        'created_at': now,
        'created_by': actorProfileId,
        'sync_status': 'pending',
      });

      // Append reversal rows for all non-reversed allocations & refresh affected invoices.
      final allocRows = await txn.query(
        'payment_allocations',
        where: 'business_id = ? AND payment_id = ? AND is_reversal = 0',
        whereArgs: [businessId, paymentId],
      );
      final touchedInvoices = <String>{};
      for (final a in allocRows) {
        final invId = a['invoice_id']! as String;
        touchedInvoices.add(invId);
        await txn.insert('payment_allocations', {
          'id': _uuid.v4(),
          'business_id': businessId,
          'payment_id': paymentId,
          'invoice_id': invId,
          'amount_paise': a['amount_paise']! as int,
          'is_reversal': 1,
          'reversal_of_id': a['id']! as String,
          'allocated_at': now,
          'notes': 'Payment reversed: ${reason.trim()}',
          'created_at': now,
          'created_by': actorProfileId,
          'sync_status': 'pending',
        });
      }

      await txn.update(
        'payments',
        {
          'status': PaymentStatus.reversed.dbValue,
          'reversal_ledger_entry_id': revLedgerId,
          'reversed_at': now,
          'reversed_by': actorProfileId,
          'reversal_reason': reason.trim(),
          'updated_at': now,
          'updated_by': actorProfileId,
          'sync_status': 'pending',
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, paymentId],
      );

      for (final invId in touchedInvoices) {
        await recalculateInvoiceStatusInTransaction(
          txn,
          businessId: businessId,
          invoiceId: invId,
        );
      }

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'payment.reversed',
        entityType: 'payments',
        entityId: paymentId,
        reason: reason.trim(),
      );
    });

    final rows = await _db.rawQuery(
      '''
      SELECT p.*, c.name AS customer_name, 0 AS allocated_amount_paise
      FROM payments p
      INNER JOIN customers c ON c.business_id = p.business_id AND c.id = p.customer_id
      WHERE p.business_id = ? AND p.id = ?
      LIMIT 1
      ''',
      [businessId, paymentId],
    );
    return PaymentRecord.fromMap(rows.first);
  }

  @override
  Future<List<CustomerDueSummary>> listCustomerDues({
    required String businessId,
    String searchQuery = '',
    CustomerDueStatus? statusFilter,
  }) async {
    final q = searchQuery.trim().toLowerCase();
    final where = <String>['c.business_id = ?', 'c.is_deleted = 0'];
    final args = <Object?>[businessId];
    if (q.isNotEmpty) {
      where.add('(LOWER(c.name) LIKE ? OR LOWER(c.phone) LIKE ?)');
      args.addAll(['%$q%', '%$q%']);
    }

    // Overall balance comes STRICTLY from append-only ledger_entries
    // (opening + debits - credits). Allocations are NEVER subtracted again.
    final rows = await _db.rawQuery('''
      SELECT
        c.id,
        c.name,
        c.phone,
        c.credit_limit_paise,
        COALESCE((
          SELECT SUM(l.debit_paise - l.credit_paise)
          FROM ledger_entries l
          WHERE l.business_id = c.business_id AND l.customer_id = c.id
        ), 0) AS outstanding_paise,
        COALESCE((
          SELECT SUM(i.grand_total_paise)
          FROM invoices i
          WHERE i.business_id = c.business_id
            AND i.customer_id = c.id
            AND i.status NOT IN ('draft', 'cancelled')
        ), 0) AS total_billed_paise,
        COALESCE((
          SELECT SUM(p.amount_paise)
          FROM payments p
          WHERE p.business_id = c.business_id
            AND p.customer_id = c.id
            AND p.status = 'posted'
        ), 0) AS total_collected_paise,
        (
          SELECT MAX(p.payment_date)
          FROM payments p
          WHERE p.business_id = c.business_id
            AND p.customer_id = c.id
            AND p.status = 'posted'
        ) AS last_payment_date
      FROM customers c
      WHERE ${where.join(' AND ')}
      ORDER BY outstanding_paise DESC, LOWER(c.name) ASC
      ''', args);

    final today = DateTime.now().toUtc();
    final todayDate = DateTime(today.year, today.month, today.day);
    final result = <CustomerDueSummary>[];

    for (final r in rows) {
      final customerId = r['id']! as String;
      // Compute invoice-level overdue amount strictly from allocations & credit notes.
      final openInvRows = await _db.rawQuery(
        '''
        SELECT
          i.invoice_number,
          i.due_date,
          i.grand_total_paise,
          COALESCE((
            SELECT SUM(CASE WHEN pa.is_reversal = 0 THEN pa.amount_paise ELSE -pa.amount_paise END)
            FROM payment_allocations pa
            WHERE pa.business_id = i.business_id AND pa.invoice_id = i.id
          ), 0) AS paid_paise,
          COALESCE((
            SELECT SUM(cn.total_amount_paise)
            FROM credit_notes cn
            WHERE cn.business_id = i.business_id AND cn.invoice_id = i.id
          ), 0) AS credited_paise
        FROM invoices i
        WHERE i.business_id = ?
          AND i.customer_id = ?
          AND i.status NOT IN ('draft', 'cancelled', 'paid')
        ORDER BY i.due_date ASC
        ''',
        [businessId, customerId],
      );

      var overduePaise = 0;
      String? oldestInvNum;
      String? oldestDueDate;
      for (final inv in openInvRows) {
        final due =
            (inv['grand_total_paise']! as int) -
            ((inv['paid_paise'] as int?) ?? 0) -
            ((inv['credited_paise'] as int?) ?? 0);
        if (due <= 0) continue;
        oldestInvNum ??= inv['invoice_number'] as String?;
        oldestDueDate ??= inv['due_date'] as String?;
        final parsedDue = DateTime.tryParse(inv['due_date'] as String? ?? '');
        if (parsedDue != null &&
            todayDate.isAfter(
              DateTime(parsedDue.year, parsedDue.month, parsedDue.day),
            )) {
          overduePaise += due;
        }
      }

      final summary = CustomerDueSummary(
        customerId: customerId,
        customerName: r['name']! as String,
        phone: r['phone']! as String,
        creditLimitPaise: r['credit_limit_paise'] as int?,
        totalBilledPaise: (r['total_billed_paise'] as int?) ?? 0,
        totalCollectedPaise: (r['total_collected_paise'] as int?) ?? 0,
        outstandingPaise: (r['outstanding_paise'] as int?) ?? 0,
        overduePaise: overduePaise,
        oldestUnpaidInvoiceNumber: oldestInvNum,
        oldestUnpaidDueDate: oldestDueDate,
        lastPaymentDate: r['last_payment_date'] as String?,
      );
      if (statusFilter == null || summary.dueStatus == statusFilter) {
        result.add(summary);
      }
    }

    return result;
  }

  Future<void> _insertValidatedAllocation(
    DatabaseExecutor txn, {
    required String businessId,
    required String customerId,
    required String paymentId,
    required String invoiceId,
    required int amountPaise,
    required String now,
    String? actorProfileId,
  }) async {
    final invRows = await txn.query(
      'invoices',
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, invoiceId],
      limit: 1,
    );
    if (invRows.isEmpty) {
      throw ArgumentError('Invoice not found in active business.');
    }
    final inv = invRows.first;
    if (inv['customer_id'] != customerId) {
      throw StateError(
        'Cannot allocate a payment to another customer\'s invoice.',
      );
    }
    final status = inv['status'] as String?;
    if (status == 'draft' || status == 'cancelled') {
      throw StateError(
        'Cannot allocate payments to a draft or cancelled invoice.',
      );
    }

    final allocRows = await txn.rawQuery(
      '''
      SELECT COALESCE(SUM(CASE WHEN is_reversal = 0 THEN amount_paise ELSE -amount_paise END), 0) AS paid
      FROM payment_allocations
      WHERE business_id = ? AND invoice_id = ?
      ''',
      [businessId, invoiceId],
    );
    final paid = (allocRows.first['paid'] as int?) ?? 0;

    final cnRows = await txn.rawQuery(
      'SELECT COALESCE(SUM(total_amount_paise), 0) AS credited FROM credit_notes WHERE business_id = ? AND invoice_id = ?',
      [businessId, invoiceId],
    );
    final credited = (cnRows.first['credited'] as int?) ?? 0;
    final due = (inv['grand_total_paise']! as int) - paid - credited;
    if (amountPaise > due) {
      throw StateError(
        'Over-allocation blocked for ${inv['invoice_number']}: remaining due is ${MoneyPaise(due).formatInr()}.',
      );
    }

    await txn.insert('payment_allocations', {
      'id': _uuid.v4(),
      'business_id': businessId,
      'payment_id': paymentId,
      'invoice_id': invoiceId,
      'amount_paise': amountPaise,
      'is_reversal': 0,
      'allocated_at': now,
      'created_at': now,
      'created_by': actorProfileId,
      'sync_status': 'pending',
    });

    await recalculateInvoiceStatusInTransaction(
      txn,
      businessId: businessId,
      invoiceId: invoiceId,
    );
  }
}
