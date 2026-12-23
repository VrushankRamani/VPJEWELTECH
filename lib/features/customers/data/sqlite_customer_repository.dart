import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../shared/models/customer.dart';
import '../../../shared/models/finance.dart';
import '../../../shared/models/sync_status.dart';
import '../../../shared/repositories/customer_repository.dart';
import '../../ledger/data/sqlite_ledger_repository.dart';

class SqliteCustomerRepository implements CustomerRepository {
  SqliteCustomerRepository({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
    SqliteLedgerRepository? ledgerRepository,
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
  final SqliteLedgerRepository _ledgerRepository;

  @override
  Future<List<Customer>> listCustomers({
    required String businessId,
    String searchQuery = '',
    bool? isActive,
  }) async {
    final whereParts = <String>['business_id = ?'];
    final args = <Object?>[businessId];

    if (isActive != null) {
      whereParts.add('is_active = ?');
      args.add(isActive ? 1 : 0);
    }

    final trimmed = searchQuery.trim();
    if (trimmed.isNotEmpty) {
      final like = '%$trimmed%';
      whereParts.add(
        '(business_name LIKE ? OR contact_person LIKE ? OR phone LIKE ? OR city LIKE ? OR gstin LIKE ? OR customer_code LIKE ?)',
      );
      args.addAll([like, like, like, like, like, like]);
    }

    final rows = await _database.raw.query(
      'customers',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'is_active DESC, business_name COLLATE NOCASE ASC',
    );
    return rows.map(Customer.fromMap).toList();
  }

  @override
  Future<Customer?> getCustomerById({
    required String businessId,
    required String customerId,
  }) async {
    final rows = await _database.raw.query(
      'customers',
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, customerId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Customer.fromMap(rows.first);
  }

  @override
  Future<Customer> createCustomer(
    CustomerInput input, {
    String? actorProfileId,
  }) async {
    if (input.businessName.trim().isEmpty) {
      throw ArgumentError('Customer business name is required.');
    }
    if (input.creditLimitPaise != null && input.creditLimitPaise! < 0) {
      throw ArgumentError('Credit limit cannot be negative.');
    }
    if (input.paymentTermsDays < 0) {
      throw ArgumentError('Payment terms days cannot be negative.');
    }

    final now = _clock.nowIsoUtc();
    final customer = Customer(
      id: _idGenerator.newId(),
      businessId: input.businessId,
      customerCode: _nullIfEmpty(input.customerCode)?.toUpperCase(),
      businessName: input.businessName.trim(),
      contactPerson: _nullIfEmpty(input.contactPerson),
      phone: _nullIfEmpty(input.phone),
      altPhone: _nullIfEmpty(input.altPhone),
      email: _nullIfEmpty(input.email),
      gstin: _nullIfEmpty(input.gstin)?.toUpperCase(),
      billingAddress: _nullIfEmpty(input.billingAddress),
      shippingAddress: _nullIfEmpty(input.shippingAddress),
      city: _nullIfEmpty(input.city),
      state: _nullIfEmpty(input.state),
      pinCode: _nullIfEmpty(input.pinCode),
      openingBalancePaise: input.openingBalancePaise,
      creditLimitPaise: input.creditLimitPaise,
      paymentTermsDays: input.paymentTermsDays,
      notes: _nullIfEmpty(input.notes),
      isActive: true,
      createdAt: now,
      updatedAt: now,
      createdBy: actorProfileId,
      updatedBy: actorProfileId,
    );

    return _database.transaction((txn) async {
      await txn.insert('customers', customer.toMap());
      if (customer.openingBalancePaise != 0) {
        final ob = customer.openingBalancePaise;
        await _ledgerRepository.postEntryInTxn(
          txn,
          PostLedgerEntryInput(
            businessId: customer.businessId,
            customerId: customer.id,
            entryDate: now.substring(0, 10),
            entryType: LedgerEntryType.openingBalance,
            debitPaise: ob > 0 ? ob : 0,
            creditPaise: ob < 0 ? ob.abs() : 0,
            sourceType: 'customer_opening',
            sourceId: customer.id,
            description: 'Opening balance',
            idempotencyKey: 'ob_${customer.id}',
          ),
          actorProfileId: actorProfileId,
        );
      }
      final deviceCode = await _getDeviceCode(txn);

      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: customer.businessId,
        entityType: 'customers',
        entityId: customer.id,
        operation: 'insert',
        payload: customer.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: customer.businessId,
        actorProfileId: actorProfileId,
        action: 'customer_created',
        entityType: 'customers',
        entityId: customer.id,
        after: customer.toMap(),
        deviceCode: deviceCode,
      );
      return customer;
    });
  }

  @override
  Future<Customer> updateCustomer(
    Customer customer, {
    String? actorProfileId,
  }) async {
    if (customer.businessName.trim().isEmpty) {
      throw ArgumentError('Customer business name is required.');
    }
    if (customer.creditLimitPaise != null && customer.creditLimitPaise! < 0) {
      throw ArgumentError('Credit limit cannot be negative.');
    }
    if (customer.paymentTermsDays < 0) {
      throw ArgumentError('Payment terms days cannot be negative.');
    }

    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'customers',
        where: 'business_id = ? AND id = ?',
        whereArgs: [customer.businessId, customer.id],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Customer not found in active business.');
      }
      final before = rows.first;
      final prevOb = before['opening_balance_paise'] as int? ?? 0;
      if (customer.openingBalancePaise != prevOb) {
        final otherLedger = await txn.rawQuery(
          '''
          SELECT 1 FROM ledger_entries
          WHERE business_id = ? AND customer_id = ? AND entry_type != 'opening_balance'
          LIMIT 1
        ''',
          [customer.businessId, customer.id],
        );
        if (otherLedger.isNotEmpty) {
          throw StateError(
            'Cannot edit opening balance after financial transactions exist. Post a manual ledger adjustment instead.',
          );
        }
        final diff = customer.openingBalancePaise - prevOb;
        await _ledgerRepository.postEntryInTxn(
          txn,
          PostLedgerEntryInput(
            businessId: customer.businessId,
            customerId: customer.id,
            entryDate: now.substring(0, 10),
            entryType: LedgerEntryType.adjustment,
            debitPaise: diff > 0 ? diff : 0,
            creditPaise: diff < 0 ? diff.abs() : 0,
            sourceType: 'opening_balance_edit',
            sourceId: customer.id,
            description: 'Opening balance updated prior to transactions',
          ),
          actorProfileId: actorProfileId,
        );
      }
      final updated = customer.copyWith(
        businessName: customer.businessName.trim(),
        customerCode: _nullIfEmpty(customer.customerCode)?.toUpperCase(),
        gstin: _nullIfEmpty(customer.gstin)?.toUpperCase(),
        updatedAt: now,
        updatedBy: actorProfileId ?? customer.updatedBy,
        syncStatus: SyncStatus.pending,
        version: (before['version'] as int? ?? 1) + 1,
      );

      await txn.update(
        'customers',
        updated.toMap(),
        where: 'business_id = ? AND id = ?',
        whereArgs: [customer.businessId, customer.id],
      );

      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: updated.businessId,
        entityType: 'customers',
        entityId: updated.id,
        operation: 'update',
        payload: updated.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: updated.businessId,
        actorProfileId: actorProfileId,
        action: 'customer_updated',
        entityType: 'customers',
        entityId: updated.id,
        before: before,
        after: updated.toMap(),
        deviceCode: deviceCode,
      );
      return updated;
    });
  }

  @override
  Future<Customer> setCustomerActive({
    required String businessId,
    required String customerId,
    required bool isActive,
    String? actorProfileId,
  }) async {
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'customers',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, customerId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Customer not found in active business.');
      }
      final before = rows.first;
      final current = Customer.fromMap(before);
      final updated = current.copyWith(
        isActive: isActive,
        updatedAt: now,
        updatedBy: actorProfileId ?? current.updatedBy,
        syncStatus: SyncStatus.pending,
        version: current.version + 1,
      );

      await txn.update(
        'customers',
        updated.toMap(),
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, customerId],
      );

      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'customers',
        entityId: customerId,
        operation: 'update',
        payload: updated.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: isActive ? 'customer_reactivated' : 'customer_deactivated',
        entityType: 'customers',
        entityId: customerId,
        before: before,
        after: updated.toMap(),
        deviceCode: deviceCode,
      );
      return updated;
    });
  }

  @override
  Future<bool> hasLinkedTransactions({
    required String businessId,
    required String customerId,
  }) async {
    final orders = await _database.raw.rawQuery(
      'SELECT 1 FROM orders WHERE business_id = ? AND customer_id = ? LIMIT 1',
      [businessId, customerId],
    );
    if (orders.isNotEmpty) return true;
    final locks = await _database.raw.rawQuery(
      'SELECT 1 FROM rate_locks WHERE business_id = ? AND customer_id = ? LIMIT 1',
      [businessId, customerId],
    );
    if (locks.isNotEmpty) return true;
    final deposits = await _database.raw.rawQuery(
      'SELECT 1 FROM fine_silver_deposits WHERE business_id = ? AND customer_id = ? LIMIT 1',
      [businessId, customerId],
    );
    if (deposits.isNotEmpty) return true;
    final invoices = await _database.raw.rawQuery(
      'SELECT 1 FROM invoices WHERE business_id = ? AND customer_id = ? LIMIT 1',
      [businessId, customerId],
    );
    if (invoices.isNotEmpty) return true;
    for (final table in [
      'payments',
      'ledger_entries',
      'returns',
      'credit_notes',
    ]) {
      final res = await _database.raw.rawQuery(
        'SELECT 1 FROM $table WHERE business_id = ? AND customer_id = ? LIMIT 1',
        [businessId, customerId],
      );
      if (res.isNotEmpty) return true;
    }
    return false;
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
    final trimmed = raw?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}
