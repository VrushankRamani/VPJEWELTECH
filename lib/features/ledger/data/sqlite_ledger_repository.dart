import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../shared/models/finance.dart';

class PostLedgerEntryInput {
  const PostLedgerEntryInput({
    required this.businessId,
    required this.customerId,
    required this.entryDate,
    required this.entryType,
    this.debitPaise = 0,
    this.creditPaise = 0,
    this.sourceType,
    this.sourceId,
    required this.description,
    this.reversalOfId,
    this.idempotencyKey,
  });

  final String businessId;
  final String customerId;
  final String entryDate;
  final LedgerEntryType entryType;
  final int debitPaise;
  final int creditPaise;
  final String? sourceType;
  final String? sourceId;
  final String description;
  final String? reversalOfId;
  final String? idempotencyKey;
}

/// Append-only financial ledger repository (separate from fine silver).
///
/// Running customer balance formula:
/// `outstanding_paise = SUM(debit_paise) - SUM(credit_paise)`.
/// Allocated payments are NEVER subtracted a second time.
class SqliteLedgerRepository {
  SqliteLedgerRepository({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
  });

  final AppDatabase _database;
  final IdGenerator _idGenerator;
  final AppClock _clock;
  final LocalMutationRecorder _mutationRecorder;

  Future<LedgerEntry> postEntryInTxn(
    Transaction txn,
    PostLedgerEntryInput input, {
    String? actorProfileId,
  }) async {
    if (input.debitPaise < 0 || input.creditPaise < 0) {
      throw ArgumentError('Ledger debit and credit must be non-negative.');
    }
    if (input.debitPaise == 0 && input.creditPaise == 0) {
      throw ArgumentError('Ledger entry must have a non-zero debit or credit.');
    }

    final now = _clock.nowIsoUtc();
    final key = input.idempotencyKey ?? _idGenerator.newId();
    final entry = LedgerEntry(
      id: _idGenerator.newId(),
      businessId: input.businessId,
      customerId: input.customerId,
      entryDate: input.entryDate,
      entryType: input.entryType,
      debitPaise: input.debitPaise,
      creditPaise: input.creditPaise,
      sourceType: input.sourceType,
      sourceId: input.sourceId,
      description: input.description.trim(),
      reversalOfId: input.reversalOfId,
      idempotencyKey: key,
      createdBy: actorProfileId,
      createdAt: now,
    );

    await txn.insert('ledger_entries', entry.toMap());
    await _mutationRecorder.enqueueOutbox(
      txn,
      businessId: input.businessId,
      entityType: 'ledger_entries',
      entityId: entry.id,
      operation: 'insert',
      payload: entry.toMap(),
      idempotencyKey: key,
    );
    return entry;
  }

  Future<LedgerEntry> addManualAdjustmentOrDebitNote({
    required String businessId,
    required String customerId,
    required LedgerEntryType entryType,
    required int debitPaise,
    required int creditPaise,
    required String reason,
    String? entryDate,
    String? actorProfileId,
  }) async {
    if (reason.trim().isEmpty) {
      throw ArgumentError('A reason is required for manual ledger entries.');
    }
    return _database.transaction((txn) async {
      final custRows = await txn.query(
        'customers',
        columns: ['id'],
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, customerId],
        limit: 1,
      );
      if (custRows.isEmpty) {
        throw StateError('Customer not found in active business.');
      }
      final entry = await postEntryInTxn(
        txn,
        PostLedgerEntryInput(
          businessId: businessId,
          customerId: customerId,
          entryDate: entryDate ?? _clock.nowIsoUtc().substring(0, 10),
          entryType: entryType,
          debitPaise: debitPaise,
          creditPaise: creditPaise,
          sourceType: 'manual_ledger',
          description: reason.trim(),
        ),
        actorProfileId: actorProfileId,
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: 'ledger_${entryType.dbValue}',
        entityType: 'ledger_entries',
        entityId: entry.id,
        after: entry.toMap(),
        reason: reason.trim(),
        deviceCode: await _getDeviceCode(txn),
      );
      return entry;
    });
  }

  /// Returns chronological entries with exact running balance (`SUM(debit) - SUM(credit)`).
  Future<List<LedgerEntry>> getCustomerLedger({
    required String businessId,
    required String customerId,
    String? fromDate,
    String? toDate,
  }) async {
    final whereParts = <String>['business_id = ?', 'customer_id = ?'];
    final args = <Object?>[businessId, customerId];
    if (fromDate != null && fromDate.isNotEmpty) {
      whereParts.add('entry_date >= ?');
      args.add(fromDate);
    }
    if (toDate != null && toDate.isNotEmpty) {
      whereParts.add('entry_date <= ?');
      args.add(toDate);
    }

    final rows = await _database.raw.query(
      'ledger_entries',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'entry_date ASC, created_at ASC, id ASC',
    );

    int running = 0;
    final list = <LedgerEntry>[];
    for (final row in rows) {
      running +=
          (row['debit_paise'] as int? ?? 0) -
          (row['credit_paise'] as int? ?? 0);
      list.add(LedgerEntry.fromMap(row, runningBalancePaise: running));
    }
    return list;
  }

  Future<int> getCustomerOutstandingPaise({
    required String businessId,
    required String customerId,
  }) async {
    final res = await _database.raw.rawQuery(
      '''
      SELECT COALESCE(SUM(debit_paise) - SUM(credit_paise), 0) AS bal
      FROM ledger_entries
      WHERE business_id = ? AND customer_id = ?
    ''',
      [businessId, customerId],
    );
    return res.first['bal'] as int? ?? 0;
  }

  /// Derives the Customer Dues / Outstanding summary reconciling strictly with
  /// individual customer `ledger_entries` balances.
  Future<List<CustomerDueSummary>> getCustomerDuesList({
    required String businessId,
    String searchQuery = '',
    DueStatus? statusFilter,
    String? asOfDate,
    String? fromDate,
    String? toDate,
  }) async {
    final todayStr = asOfDate ?? _clock.nowIsoUtc().substring(0, 10);
    final today = DateTime.tryParse(todayStr) ?? DateTime.now().toUtc();

    final custArgs = <Object?>[businessId];
    final custWhere = <String>['business_id = ?'];
    if (searchQuery.trim().isNotEmpty) {
      final like = '%${searchQuery.trim()}%';
      custWhere.add('(business_name LIKE ? OR phone LIKE ?)');
      custArgs.addAll([like, like]);
    }
    final customers = await _database.raw.query(
      'customers',
      where: custWhere.join(' AND '),
      whereArgs: custArgs,
      orderBy: 'business_name COLLATE NOCASE ASC',
    );

    final results = <CustomerDueSummary>[];
    for (final c in customers) {
      final cid = c['id']! as String;
      final ledgerWhere = <String>['business_id = ?', 'customer_id = ?'];
      final ledgerArgs = <Object?>[businessId, cid];
      if (fromDate != null && fromDate.isNotEmpty) {
        ledgerWhere.add('entry_date >= ?');
        ledgerArgs.add(fromDate);
      }
      if (toDate != null && toDate.isNotEmpty) {
        ledgerWhere.add('entry_date <= ?');
        ledgerArgs.add(toDate);
      }

      final sums = await _database.raw.rawQuery('''
        SELECT
          COALESCE(SUM(debit_paise) - SUM(credit_paise), 0) AS outstanding,
          COALESCE(SUM(CASE WHEN entry_type = 'invoice_debit' THEN debit_paise ELSE 0 END), 0) AS billed,
          COALESCE(SUM(CASE WHEN entry_type = 'payment_credit' THEN credit_paise ELSE 0 END), 0) AS paid,
          COALESCE(SUM(CASE WHEN entry_type = 'credit_note' THEN credit_paise ELSE 0 END), 0) AS cn
        FROM ledger_entries
        WHERE ${ledgerWhere.join(' AND ')}
      ''', ledgerArgs);

      final outstanding = sums.first['outstanding'] as int? ?? 0;
      final billed = sums.first['billed'] as int? ?? 0;
      final paid = sums.first['paid'] as int? ?? 0;
      final cn = sums.first['cn'] as int? ?? 0;

      // Oldest unpaid due date derived from issued non-cancelled invoices.
      final invRows = await _database.raw.rawQuery(
        '''
        SELECT
          i.id,
          i.invoice_date,
          i.due_date,
          i.total_paise,
          COALESCE((
            SELECT SUM(pa.allocated_paise)
            FROM payment_allocations pa
            JOIN payments p ON p.id = pa.payment_id AND p.business_id = pa.business_id
            WHERE pa.business_id = i.business_id
              AND pa.invoice_id = i.id
              AND p.status = 'posted'
          ), 0) AS alloc_paid,
          COALESCE((
            SELECT SUM(cn2.amount_paise)
            FROM credit_notes cn2
            WHERE cn2.business_id = i.business_id
              AND cn2.invoice_id = i.id
              AND cn2.status = 'issued'
          ), 0) AS cn_applied
        FROM invoices i
        WHERE i.business_id = ? AND i.customer_id = ? AND i.status = 'issued'
        ORDER BY COALESCE(i.due_date, i.invoice_date) ASC
      ''',
        [businessId, cid],
      );

      String? oldestDueDate;
      int daysOverdue = 0;
      final termsDays = c['payment_terms_days'] as int? ?? 0;

      if (outstanding > 0) {
        for (final inv in invRows) {
          final rem =
              (inv['total_paise'] as int? ?? 0) -
              (inv['alloc_paid'] as int? ?? 0) -
              (inv['cn_applied'] as int? ?? 0);
          if (rem > 0) {
            final explicitDue = inv['due_date'] as String?;
            final baseDate =
                DateTime.tryParse(inv['invoice_date']! as String) ?? today;
            final dueDt = explicitDue != null && explicitDue.isNotEmpty
                ? (DateTime.tryParse(explicitDue) ??
                      baseDate.add(Duration(days: termsDays)))
                : baseDate.add(Duration(days: termsDays));
            oldestDueDate = dueDt.toIso8601String().substring(0, 10);
            final diff = today.difference(dueDt).inDays;
            if (diff > 0) daysOverdue = diff;
            break;
          }
        }
      }

      final lastPayRows = await _database.raw.rawQuery(
        '''
        SELECT MAX(payment_date) AS last_date
        FROM payments
        WHERE business_id = ? AND customer_id = ? AND status = 'posted'
      ''',
        [businessId, cid],
      );
      final lastPayDate = lastPayRows.first['last_date'] as String?;

      final DueStatus status;
      if (outstanding < 0) {
        status = DueStatus.advance;
      } else if (outstanding == 0) {
        status = DueStatus.clear;
      } else if (daysOverdue > 0) {
        status = DueStatus.overdue;
      } else {
        status = DueStatus.due;
      }

      if (statusFilter != null && status != statusFilter) continue;

      results.add(
        CustomerDueSummary(
          customerId: cid,
          customerName: c['business_name']! as String,
          phone: c['phone'] as String?,
          totalBilledPaise: billed,
          totalPaymentsPaise: paid,
          creditNotesAndAdjPaise: cn,
          outstandingPaise: outstanding,
          oldestDueDate: oldestDueDate,
          daysOverdue: daysOverdue,
          lastPaymentDate: lastPayDate,
          paymentTermsDays: termsDays,
          status: status,
        ),
      );
    }

    return results;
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
}
