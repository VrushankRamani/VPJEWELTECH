import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/repositories/sqlite_audit_repository.dart';
import '../../../core/sync/sync_outbox_helper.dart';
import '../../../core/utils/validators.dart';
import '../domain/customer_models.dart';
import '../domain/customer_repository.dart';

final class SqliteCustomerRepository implements CustomerRepository {
  SqliteCustomerRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<List<Customer>> listCustomers({
    required String businessId,
    String searchQuery = '',
    CustomerStatusFilter statusFilter = CustomerStatusFilter.active,
    CustomerSortOption sortOption = CustomerSortOption.nameAsc,
  }) async {
    final whereClauses = <String>['c.business_id = ?', 'c.is_deleted = 0'];
    final args = <Object?>[businessId];

    if (statusFilter == CustomerStatusFilter.active) {
      whereClauses.add('c.is_active = 1');
    } else if (statusFilter == CustomerStatusFilter.inactive) {
      whereClauses.add('c.is_active = 0');
    }

    final q = searchQuery.trim();
    if (q.isNotEmpty) {
      final like = '%${q.toLowerCase()}%';
      final phoneDigits = Validators.normalizePhone(q);
      final phoneLike = phoneDigits.isNotEmpty ? '%$phoneDigits%' : like;
      final gstinLike = '%${q.toUpperCase()}%';
      whereClauses.add(
        '(LOWER(c.name) LIKE ? OR LOWER(COALESCE(c.contact_person, \'\')) LIKE ? '
        'OR LOWER(c.phone) LIKE ? OR c.phone_normalized LIKE ? '
        'OR COALESCE(c.gstin_normalized, \'\') LIKE ?)',
      );
      args.addAll([like, like, like, phoneLike, gstinLike]);
    }

    final orderBy = switch (sortOption) {
      CustomerSortOption.nameAsc => 'LOWER(c.name) ASC, c.id ASC',
      CustomerSortOption.nameDesc => 'LOWER(c.name) DESC, c.id ASC',
      CustomerSortOption.balanceHigh =>
        'outstanding_paise DESC, LOWER(c.name) ASC',
      CustomerSortOption.balanceLow =>
        'outstanding_paise ASC, LOWER(c.name) ASC',
    };

    // Single source of truth for balance: derived from append-only ledger_entries.
    final sql =
        '''
      SELECT
        c.*,
        COALESCE(SUM(l.debit_paise - l.credit_paise), 0) AS outstanding_paise
      FROM customers c
      LEFT JOIN ledger_entries l
        ON l.business_id = c.business_id AND l.customer_id = c.id
      WHERE ${whereClauses.join(' AND ')}
      GROUP BY c.id
      ORDER BY $orderBy
    ''';

    final rows = await _db.rawQuery(sql, args);
    return rows
        .map(
          (r) => Customer.fromMap(
            r,
            outstandingPaise: (r['outstanding_paise'] as int?) ?? 0,
          ),
        )
        .toList();
  }

  @override
  Future<Customer?> getById({
    required String businessId,
    required String customerId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        c.*,
        COALESCE(SUM(l.debit_paise - l.credit_paise), 0) AS outstanding_paise
      FROM customers c
      LEFT JOIN ledger_entries l
        ON l.business_id = c.business_id AND l.customer_id = c.id
      WHERE c.business_id = ? AND c.id = ? AND c.is_deleted = 0
      GROUP BY c.id
      LIMIT 1
      ''',
      [businessId, customerId],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return Customer.fromMap(
      row,
      outstandingPaise: (row['outstanding_paise'] as int?) ?? 0,
    );
  }

  @override
  Future<List<DuplicateCustomerMatch>> findDuplicates({
    required String businessId,
    required String phone,
    String? gstin,
    String? excludeCustomerId,
  }) async {
    final normPhone = Validators.normalizePhone(phone);
    final normGstin = Validators.normalizeGstin(gstin);

    if (normPhone.isEmpty && normGstin == null) {
      return const [];
    }

    final orConditions = <String>[];
    final args = <Object?>[businessId];
    if (normPhone.isNotEmpty) {
      orConditions.add('c.phone_normalized = ?');
      args.add(normPhone);
    }
    if (normGstin != null) {
      orConditions.add('c.gstin_normalized = ?');
      args.add(normGstin);
    }

    final excludeClause = excludeCustomerId == null ? '' : 'AND c.id != ?';
    if (excludeCustomerId != null) {
      args.add(excludeCustomerId);
    }

    final rows = await _db.rawQuery('''
      SELECT
        c.*,
        COALESCE(SUM(l.debit_paise - l.credit_paise), 0) AS outstanding_paise
      FROM customers c
      LEFT JOIN ledger_entries l
        ON l.business_id = c.business_id AND l.customer_id = c.id
      WHERE c.business_id = ?
        AND c.is_deleted = 0
        AND (${orConditions.join(' OR ')})
        $excludeClause
      GROUP BY c.id
      ORDER BY LOWER(c.name) ASC
      ''', args);

    return rows.map((row) {
      final customer = Customer.fromMap(
        row,
        outstandingPaise: (row['outstanding_paise'] as int?) ?? 0,
      );
      return DuplicateCustomerMatch(
        customer: customer,
        matchedPhone:
            normPhone.isNotEmpty && customer.phoneNormalized == normPhone,
        matchedGstin:
            normGstin != null && customer.gstinNormalized == normGstin,
      );
    }).toList();
  }

  @override
  Future<Customer> createCustomer({
    required String businessId,
    required CustomerInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    _validateInput(input);
    final now = DateTime.now().toUtc().toIso8601String();
    final customerId = _uuid.v4();
    final payload = _buildPayload(
      id: customerId,
      businessId: businessId,
      input: input,
      now: now,
      createdAt: now,
      createdBy: actorProfileId,
      updatedBy: actorProfileId,
      rowVersion: 1,
    );

    await _db.transaction((txn) async {
      await txn.insert('customers', payload);

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'customers',
        entityId: customerId,
        operation: 'insert',
        payload: payload,
        uuid: _uuid,
      );

      if (input.openingBalancePaise != 0) {
        await _insertOpeningBalanceEntry(
          txn,
          businessId: businessId,
          customerId: customerId,
          signedPaise: input.openingBalancePaise,
          entryDate: now,
          actorProfileId: actorProfileId,
          description: input.openingBalancePaise > 0
              ? 'Opening balance (receivable)'
              : 'Opening balance (advance received)',
        );
      }

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'customer.created',
        entityType: 'customers',
        entityId: customerId,
        after: {
          'name': payload['name'],
          'phone': payload['phone'],
          'gstin': payload['gstin'],
          'opening_balance_paise': input.openingBalancePaise,
        },
      );
    });

    final created = await getById(
      businessId: businessId,
      customerId: customerId,
    );
    if (created == null) {
      throw StateError('Created customer could not be reloaded.');
    }
    return created;
  }

  @override
  Future<Customer> updateCustomer({
    required String businessId,
    required String customerId,
    required CustomerInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    _validateInput(input);
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final existingRows = await txn.query(
        'customers',
        where: 'business_id = ? AND id = ? AND is_deleted = 0',
        whereArgs: [businessId, customerId],
        limit: 1,
      );
      if (existingRows.isEmpty) {
        throw ArgumentError('Customer not found in active business.');
      }

      final existing = existingRows.first;
      final prevOpening = existing['opening_balance_paise'] as int? ?? 0;
      final nextVersion = (existing['row_version'] as int? ?? 1) + 1;

      final payload = _buildPayload(
        id: customerId,
        businessId: businessId,
        input: input,
        now: now,
        createdAt: existing['created_at']! as String,
        createdBy: existing['created_by'] as String?,
        updatedBy: actorProfileId,
        rowVersion: nextVersion,
      );

      await txn.update(
        'customers',
        payload,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, customerId],
      );

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'customers',
        entityId: customerId,
        operation: 'update',
        payload: payload,
        uuid: _uuid,
      );

      // Maintain strict append-only ledger: reverse prior active opening balance
      // entries and post the new opening balance atomically when changed.
      if (input.openingBalancePaise != prevOpening) {
        await _replaceOpeningBalanceViaReversal(
          txn,
          businessId: businessId,
          customerId: customerId,
          newSignedPaise: input.openingBalancePaise,
          now: now,
          actorProfileId: actorProfileId,
        );
      }

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'customer.updated',
        entityType: 'customers',
        entityId: customerId,
        before: {
          'name': existing['name'],
          'phone': existing['phone'],
          'gstin': existing['gstin'],
          'opening_balance_paise': prevOpening,
          'is_active': existing['is_active'],
        },
        after: {
          'name': payload['name'],
          'phone': payload['phone'],
          'gstin': payload['gstin'],
          'opening_balance_paise': input.openingBalancePaise,
          'is_active': payload['is_active'],
        },
      );
    });

    final updated = await getById(
      businessId: businessId,
      customerId: customerId,
    );
    if (updated == null) {
      throw StateError('Updated customer could not be reloaded.');
    }
    return updated;
  }

  @override
  Future<Customer> setCustomerActive({
    required String businessId,
    required String customerId,
    required bool isActive,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final existingRows = await txn.query(
        'customers',
        where: 'business_id = ? AND id = ? AND is_deleted = 0',
        whereArgs: [businessId, customerId],
        limit: 1,
      );
      if (existingRows.isEmpty) {
        throw ArgumentError('Customer not found in active business.');
      }
      final existing = existingRows.first;
      final nextVersion = (existing['row_version'] as int? ?? 1) + 1;
      final updateFields = <String, Object?>{
        'is_active': isActive ? 1 : 0,
        'updated_at': now,
        'updated_by': actorProfileId,
        'row_version': nextVersion,
        'sync_status': 'pending',
      };
      await txn.update(
        'customers',
        updateFields,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, customerId],
      );
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'customers',
        entityId: customerId,
        operation: 'update',
        payload: {'id': customerId, 'business_id': businessId, ...updateFields},
        uuid: _uuid,
      );
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: isActive ? 'customer.activated' : 'customer.deactivated',
        entityType: 'customers',
        entityId: customerId,
        before: {'is_active': existing['is_active']},
        after: {'is_active': isActive ? 1 : 0},
      );
    });

    final updated = await getById(
      businessId: businessId,
      customerId: customerId,
    );
    if (updated == null) {
      throw StateError('Customer could not be reloaded.');
    }
    return updated;
  }

  @override
  Future<void> deleteIfUnused({
    required String businessId,
    required String customerId,
  }) async {
    await _db.transaction((txn) async {
      final ledgerRows = await txn.rawQuery(
        'SELECT COUNT(*) AS cnt FROM ledger_entries WHERE business_id = ? AND customer_id = ?',
        [businessId, customerId],
      );
      final ledgerCount = (ledgerRows.first['cnt'] as int?) ?? 0;
      if (ledgerCount > 0) {
        throw StateError(
          'Cannot permanently delete a customer with ledger/financial history. Deactivate instead.',
        );
      }

      // Guard future Phase 3–6 tables automatically once they exist.
      const futureTables = [
        'orders',
        'invoices',
        'payments',
        'returns',
        'credit_notes',
        'rate_locks',
        'fine_silver_deposits',
        'fine_silver_movements',
      ];
      for (final table in futureTables) {
        final exists = await txn.rawQuery(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
          [table],
        );
        if (exists.isNotEmpty) {
          final cntRows = await txn.rawQuery(
            'SELECT COUNT(*) AS cnt FROM $table WHERE business_id = ? AND customer_id = ?',
            [businessId, customerId],
          );
          if (((cntRows.first['cnt'] as int?) ?? 0) > 0) {
            throw StateError(
              'Cannot permanently delete a customer referenced in $table. Deactivate instead.',
            );
          }
        }
      }

      final deleted = await txn.delete(
        'customers',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, customerId],
      );
      if (deleted == 0) {
        throw ArgumentError('Customer not found in active business.');
      }
    });
  }

  @override
  Future<List<CustomerLedgerEntry>> listLedgerEntries({
    required String businessId,
    required String customerId,
  }) async {
    final rows = await _db.query(
      'ledger_entries',
      where: 'business_id = ? AND customer_id = ?',
      whereArgs: [businessId, customerId],
      orderBy:
          "entry_date ASC, created_at ASC, CASE entry_type WHEN 'reversal' THEN 0 ELSE 1 END, id ASC",
    );
    return rows.map(CustomerLedgerEntry.fromMap).toList();
  }

  @override
  Future<int> computeOutstandingPaise({
    required String businessId,
    required String customerId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT COALESCE(SUM(debit_paise - credit_paise), 0) AS bal
      FROM ledger_entries
      WHERE business_id = ? AND customer_id = ?
      ''',
      [businessId, customerId],
    );
    return (rows.first['bal'] as int?) ?? 0;
  }

  Future<void> _insertOpeningBalanceEntry(
    DatabaseExecutor txn, {
    required String businessId,
    required String customerId,
    required int signedPaise,
    required String entryDate,
    String? actorProfileId,
    required String description,
  }) async {
    final id = _uuid.v4();
    final debit = signedPaise > 0 ? signedPaise : 0;
    final credit = signedPaise < 0 ? signedPaise.abs() : 0;
    final payload = <String, Object?>{
      'id': id,
      'business_id': businessId,
      'customer_id': customerId,
      'entry_date': entryDate,
      'entry_type': 'opening_balance',
      'debit_paise': debit,
      'credit_paise': credit,
      'source_type': 'customer_opening',
      'source_id': customerId,
      'reversal_of_id': null,
      'description': description,
      'created_at': entryDate,
      'created_by': actorProfileId,
      'sync_status': 'pending',
    };
    await txn.insert('ledger_entries', payload);
    await enqueueOutboxEvent(
      txn,
      businessId: businessId,
      entityType: 'ledger_entries',
      entityId: id,
      operation: 'insert',
      payload: payload,
      uuid: _uuid,
    );
  }

  Future<void> _replaceOpeningBalanceViaReversal(
    DatabaseExecutor txn, {
    required String businessId,
    required String customerId,
    required int newSignedPaise,
    required String now,
    String? actorProfileId,
  }) async {
    final activeOpeningRows = await txn.rawQuery(
      '''
      SELECT id, debit_paise, credit_paise
      FROM ledger_entries
      WHERE business_id = ?
        AND customer_id = ?
        AND source_type = 'customer_opening'
        AND source_id = ?
        AND entry_type = 'opening_balance'
        AND id NOT IN (
          SELECT reversal_of_id FROM ledger_entries
          WHERE business_id = ?
            AND customer_id = ?
            AND entry_type = 'reversal'
            AND reversal_of_id IS NOT NULL
        )
      ''',
      [businessId, customerId, customerId, businessId, customerId],
    );

    for (final row in activeOpeningRows) {
      final originalId = row['id']! as String;
      final origDebit = row['debit_paise'] as int? ?? 0;
      final origCredit = row['credit_paise'] as int? ?? 0;
      final revId = _uuid.v4();
      final revPayload = <String, Object?>{
        'id': revId,
        'business_id': businessId,
        'customer_id': customerId,
        'entry_date': now,
        'entry_type': 'reversal',
        'debit_paise': origCredit,
        'credit_paise': origDebit,
        'source_type': 'customer_opening_reversal',
        'source_id': customerId,
        'reversal_of_id': originalId,
        'description': 'Reversal of previous opening balance',
        'created_at': now,
        'created_by': actorProfileId,
        'sync_status': 'pending',
      };
      await txn.insert('ledger_entries', revPayload);
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'ledger_entries',
        entityId: revId,
        operation: 'insert',
        payload: revPayload,
        uuid: _uuid,
      );
    }

    if (newSignedPaise != 0) {
      await _insertOpeningBalanceEntry(
        txn,
        businessId: businessId,
        customerId: customerId,
        signedPaise: newSignedPaise,
        entryDate: now,
        actorProfileId: actorProfileId,
        description: newSignedPaise > 0
            ? 'Updated opening balance (receivable)'
            : 'Updated opening balance (advance received)',
      );
    }
  }

  void _validateInput(CustomerInput input) {
    if (input.name.trim().isEmpty) {
      throw ArgumentError('Customer / business name is required.');
    }
    final phoneErr = Validators.validatePhone(input.phone);
    if (phoneErr != null) {
      throw ArgumentError(phoneErr);
    }
    if (input.alternatePhone != null &&
        input.alternatePhone!.trim().isNotEmpty) {
      final altErr = Validators.validatePhone(
        input.alternatePhone,
        required: false,
      );
      if (altErr != null) {
        throw ArgumentError('Alternate phone: $altErr');
      }
    }
    final emailErr = Validators.validateEmail(input.email);
    if (emailErr != null) {
      throw ArgumentError(emailErr);
    }
    final gstinErr = Validators.validateGstin(input.gstin);
    if (gstinErr != null) {
      throw ArgumentError(gstinErr);
    }
    final pinErr = Validators.validatePinCode(input.pinCode);
    if (pinErr != null) {
      throw ArgumentError(pinErr);
    }
    if (input.creditLimitPaise != null && input.creditLimitPaise! < 0) {
      throw ArgumentError('Credit limit cannot be negative.');
    }
    if (input.paymentTermsDays != null && input.paymentTermsDays! < 0) {
      throw ArgumentError('Payment terms cannot be negative.');
    }
  }

  Map<String, Object?> _buildPayload({
    required String id,
    required String businessId,
    required CustomerInput input,
    required String now,
    required String createdAt,
    required String? createdBy,
    required String? updatedBy,
    required int rowVersion,
  }) {
    final normGstin = Validators.normalizeGstin(input.gstin);
    return <String, Object?>{
      'id': id,
      'business_id': businessId,
      'name': input.name.trim(),
      'contact_person': Validators.nullIfBlank(input.contactPerson),
      'phone': input.phone.trim(),
      'phone_normalized': Validators.normalizePhone(input.phone),
      'alternate_phone': Validators.nullIfBlank(input.alternatePhone),
      'email': Validators.nullIfBlank(input.email),
      'gstin': normGstin,
      'gstin_normalized': normGstin,
      'billing_address': Validators.nullIfBlank(input.billingAddress),
      'shipping_address': Validators.nullIfBlank(input.shippingAddress),
      'city': Validators.nullIfBlank(input.city),
      'state': Validators.nullIfBlank(input.state),
      'pin_code': Validators.nullIfBlank(input.pinCode),
      'opening_balance_paise': input.openingBalancePaise,
      'credit_limit_paise': input.creditLimitPaise,
      'payment_terms_days': input.paymentTermsDays,
      'notes': Validators.nullIfBlank(input.notes),
      'is_active': input.isActive ? 1 : 0,
      'created_at': createdAt,
      'updated_at': now,
      'created_by': createdBy,
      'updated_by': updatedBy,
      'row_version': rowVersion,
      'sync_status': 'pending',
      'is_deleted': 0,
    };
  }
}
