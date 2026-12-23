import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/document_number_service.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../core/utils/precision.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/finance.dart';
import '../../../shared/models/fine_silver.dart';
import '../../../shared/models/silver_rate.dart';
import '../../../shared/models/sync_status.dart';
import '../../ledger/data/sqlite_ledger_repository.dart';
import '../../payments/data/sqlite_payment_repository.dart';

class RecordFineSilverDepositInput {
  const RecordFineSilverDepositInput({
    required this.businessId,
    required this.customerId,
    this.holdingType = FineSilverHoldingType.customerOwned,
    required this.grossWeightMg,
    required this.touchScaled,
    this.assayNote,
    this.verifiedTouchScaled,
    this.rateLockId,
    this.agreedRateE4PerG,
    this.deductionBps = 0,
    this.directAcceptedValuePaise,
    this.manualOverrideReason,
    this.notes,
    this.receivedAtIso,
  });

  final String businessId;
  final String customerId;
  final FineSilverHoldingType holdingType;
  final int grossWeightMg;
  final int touchScaled;
  final String? assayNote;
  final int? verifiedTouchScaled;
  final String? rateLockId;
  final int? agreedRateE4PerG;
  final int deductionBps;
  final int? directAcceptedValuePaise;
  final String? manualOverrideReason;
  final String? notes;
  final String? receivedAtIso;
}

class AllocateFineSilverInput {
  const AllocateFineSilverInput({
    required this.businessId,
    required this.depositId,
    this.orderId,
    required this.consumedFineWeightMg,
    this.notes,
  });

  final String businessId;
  final String depositId;
  final String? orderId;
  final int consumedFineWeightMg;
  final String? notes;
}

/// Manages customer fine-silver deposit lots and metal allocations.
///
/// Strictly separate from cash/financial ledgers and shop-owned raw silver.
class SqliteFineSilverRepository {
  SqliteFineSilverRepository({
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

  Future<FineSilverBalanceSummary> getBalanceSummary({
    required String businessId,
    String? customerId,
  }) async {
    final whereClause = customerId == null
        ? 'business_id = ?'
        : 'business_id = ? AND customer_id = ?';
    final args = customerId == null
        ? <Object?>[businessId]
        : <Object?>[businessId, customerId];

    final res = await _database.raw.rawQuery('''
      SELECT
        COALESCE(SUM(fine_weight_delta_mg), 0) AS total_wt,
        COALESCE(SUM(value_delta_paise), 0) AS total_val,
        COUNT(DISTINCT deposit_id) AS lot_cnt
      FROM fine_silver_movements
      WHERE $whereClause
    ''', args);

    return FineSilverBalanceSummary(
      totalFineWeightMg: res.first['total_wt'] as int? ?? 0,
      totalValuePaise: res.first['total_val'] as int? ?? 0,
      lotCount: res.first['lot_cnt'] as int? ?? 0,
    );
  }

  Future<List<FineSilverDeposit>> listDeposits({
    required String businessId,
    String? customerId,
  }) async {
    final whereParts = <String>['d.business_id = ?'];
    final args = <Object?>[businessId];
    if (customerId != null && customerId.isNotEmpty) {
      whereParts.add('d.customer_id = ?');
      args.add(customerId);
    }

    final rows = await _database.raw.rawQuery('''
      SELECT
        d.*,
        c.business_name AS customer_name,
        rl.lock_number AS rate_lock_number,
        COALESCE((
          SELECT SUM(m.fine_weight_delta_mg)
          FROM fine_silver_movements m
          WHERE m.business_id = d.business_id AND m.deposit_id = d.id
        ), 0) AS remaining_fine_weight_mg,
        COALESCE((
          SELECT SUM(m.value_delta_paise)
          FROM fine_silver_movements m
          WHERE m.business_id = d.business_id AND m.deposit_id = d.id
        ), 0) AS remaining_value_paise
      FROM fine_silver_deposits d
      JOIN customers c ON c.id = d.customer_id AND c.business_id = d.business_id
      LEFT JOIN rate_locks rl ON rl.id = d.rate_lock_id AND rl.business_id = d.business_id
      WHERE ${whereParts.join(' AND ')}
      ORDER BY d.received_at DESC, d.created_at DESC
    ''', args);

    return rows.map(FineSilverDeposit.fromMap).toList();
  }

  Future<FineSilverDeposit> recordDeposit(
    RecordFineSilverDepositInput input, {
    String? actorProfileId,
  }) async {
    if (input.grossWeightMg <= 0) {
      throw ArgumentError('Gross weight must be greater than zero.');
    }
    if (input.touchScaled < 1 || input.touchScaled > 100000) {
      throw RangeError.range(input.touchScaled, 1, 100000, 'touchScaled');
    }
    if (input.deductionBps < 0 || input.deductionBps > 10000) {
      throw RangeError.range(input.deductionBps, 0, 10000, 'deductionBps');
    }
    if (input.directAcceptedValuePaise != null &&
        (input.manualOverrideReason == null ||
            input.manualOverrideReason!.trim().isEmpty)) {
      throw ArgumentError(
        'An audit reason is required for a direct agreed-value override.',
      );
    }

    final now = _clock.nowIsoUtc();
    final receivedAt = input.receivedAtIso ?? now;

    return _database.transaction((txn) async {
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

      final settingsRows = await txn.query(
        'business_settings',
        columns: ['receipt_prefix', 'rounding_policy'],
        where: 'business_id = ?',
        whereArgs: [input.businessId],
        limit: 1,
      );
      final prefix = settingsRows.isEmpty
          ? 'FSD'
          : (settingsRows.first['receipt_prefix'] as String? ?? 'FSD');
      final rounding = RoundingPolicy.fromDb(
        settingsRows.isEmpty
            ? null
            : settingsRows.first['rounding_policy'] as String?,
      );

      int? agreedRateE4 = input.agreedRateE4PerG;
      String? lockNumber;
      if (input.rateLockId != null) {
        final lockRows = await txn.query(
          'rate_locks',
          where: 'business_id = ? AND id = ?',
          whereArgs: [input.businessId, input.rateLockId],
          limit: 1,
        );
        if (lockRows.isEmpty) {
          throw StateError('Rate lock not found in active business.');
        }
        final lockRow = lockRows.first;
        if (lockRow['customer_id'] != input.customerId) {
          throw StateError('Rate lock belongs to a different customer.');
        }
        if (lockRow['status'] == RateLockStatus.cancelled.dbValue) {
          throw StateError('Cannot use a cancelled rate lock.');
        }
        agreedRateE4 = lockRow['locked_rate_e4_per_g'] as int;
        lockNumber = lockRow['lock_number'] as String?;
      }

      final effectiveTouch = input.verifiedTouchScaled ?? input.touchScaled;
      final fineWeightMg = SilverCalculator.calculateFineWeight(
        grossWeight: Weight.fromMilligrams(input.grossWeightMg),
        touch: Touch.fromScaled(effectiveTouch),
        policy: rounding,
      ).milligrams;

      int grossValuePaise = 0;
      int acceptedValuePaise = 0;
      int deductionPaise = 0;

      if (agreedRateE4 != null && agreedRateE4 > 0) {
        grossValuePaise = SilverCalculator.calculateFineValue(
          fineWeight: Weight.fromMilligrams(fineWeightMg),
          ratePerGram: RatePerGram.fromE4(agreedRateE4),
          policy: rounding,
        ).paise;
        acceptedValuePaise = SilverCalculator.applyDeduction(
          grossValue: Money.fromPaise(grossValuePaise),
          deduction: PercentageBps.fromBps(input.deductionBps),
          policy: rounding,
        ).paise;
        deductionPaise = grossValuePaise - acceptedValuePaise;
      }

      if (input.directAcceptedValuePaise != null) {
        acceptedValuePaise = input.directAcceptedValuePaise!;
        if (grossValuePaise > 0) {
          deductionPaise = (grossValuePaise - acceptedValuePaise).clamp(
            0,
            grossValuePaise,
          );
        }
      }

      final receiptNumber = await _documentNumbers.nextNumber(
        txn,
        businessId: input.businessId,
        docType: 'fine_receipt',
        prefix: prefix,
      );

      final depositId = _idGenerator.newId();
      final idempotencyKey = _idGenerator.newId();
      final deposit = FineSilverDeposit(
        id: depositId,
        businessId: input.businessId,
        customerId: input.customerId,
        customerName: custRows.first['business_name'] as String?,
        receiptNumber: receiptNumber,
        receivedAt: receivedAt,
        holdingType: input.holdingType,
        grossWeightMg: input.grossWeightMg,
        touchScaled: input.touchScaled,
        assayNote: _nullIfEmpty(input.assayNote),
        verifiedTouchScaled: input.verifiedTouchScaled,
        fineWeightMg: fineWeightMg,
        rateLockId: input.rateLockId,
        rateLockNumber: lockNumber,
        agreedRateE4PerG: agreedRateE4,
        deductionBps: input.deductionBps,
        deductionPaise: deductionPaise,
        grossFineValuePaise: grossValuePaise,
        acceptedValuePaise: acceptedValuePaise,
        remainingFineWeightMg: fineWeightMg,
        remainingValuePaise: acceptedValuePaise,
        manualOverrideReason: _nullIfEmpty(input.manualOverrideReason),
        notes: _nullIfEmpty(input.notes),
        status: FineSilverLotStatus.active,
        idempotencyKey: idempotencyKey,
        createdAt: now,
        updatedAt: now,
        createdBy: actorProfileId,
        updatedBy: actorProfileId,
      );

      await txn.insert('fine_silver_deposits', deposit.toMap());

      final movementId = _idGenerator.newId();
      final movement = {
        'id': movementId,
        'business_id': input.businessId,
        'customer_id': input.customerId,
        'deposit_id': depositId,
        'movement_date': receivedAt.substring(0, 10),
        'movement_type': 'deposit',
        'fine_weight_delta_mg': fineWeightMg,
        'value_delta_paise': acceptedValuePaise,
        'source_type': 'fine_silver_deposit',
        'source_id': depositId,
        'reversal_of_id': null,
        'notes': 'Deposit $receiptNumber',
        'idempotency_key': _idGenerator.newId(),
        'created_by': actorProfileId,
        'created_at': now,
        'sync_status': SyncStatus.pending.dbValue,
      };
      await txn.insert('fine_silver_movements', movement);

      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'fine_silver_deposits',
        entityId: depositId,
        operation: 'insert',
        payload: deposit.toMap(),
        idempotencyKey: idempotencyKey,
      );
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'fine_silver_movements',
        entityId: movementId,
        operation: 'insert',
        payload: movement,
        idempotencyKey: movement['idempotency_key']! as String,
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action: input.directAcceptedValuePaise != null
            ? 'fine_silver_value_override'
            : 'fine_silver_deposit_recorded',
        entityType: 'fine_silver_deposits',
        entityId: depositId,
        after: deposit.toMap(),
        reason: deposit.manualOverrideReason,
        deviceCode: deviceCode,
      );

      return deposit;
    });
  }

  /// Partially or fully allocates a fine-silver deposit lot against an order.
  ///
  /// Preserves the original deposit lot's touch and locked rate. Never touches
  /// cash `ledger_entries` or shop-owned `stock_movements`.
  Future<void> allocateToOrder(
    AllocateFineSilverInput input, {
    String? actorProfileId,
  }) async {
    if (input.consumedFineWeightMg <= 0) {
      throw ArgumentError('Consumed fine weight must be greater than zero.');
    }

    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final depRows = await txn.query(
        'fine_silver_deposits',
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, input.depositId],
        limit: 1,
      );
      if (depRows.isEmpty) {
        throw StateError(
          'Fine silver deposit lot not found in active business.',
        );
      }
      final dep = depRows.first;
      if (dep['status'] == FineSilverLotStatus.cancelled.dbValue) {
        throw StateError('Cannot allocate from a cancelled deposit lot.');
      }

      if (input.orderId != null) {
        final orderRows = await txn.query(
          'orders',
          where: 'business_id = ? AND id = ?',
          whereArgs: [input.businessId, input.orderId],
          limit: 1,
        );
        if (orderRows.isEmpty) {
          throw StateError('Order not found in active business.');
        }
      }

      final balRows = await txn.rawQuery(
        '''
        SELECT
          COALESCE(SUM(fine_weight_delta_mg), 0) AS rem_wt,
          COALESCE(SUM(value_delta_paise), 0) AS rem_val
        FROM fine_silver_movements
        WHERE business_id = ? AND deposit_id = ?
      ''',
        [input.businessId, input.depositId],
      );
      final remWt = balRows.first['rem_wt'] as int? ?? 0;
      final remVal = balRows.first['rem_val'] as int? ?? 0;
      if (input.consumedFineWeightMg > remWt) {
        throw StateError(
          'Cannot allocate ${input.consumedFineWeightMg} mg; only $remWt mg remains in this lot.',
        );
      }

      final origFineWt = dep['fine_weight_mg'] as int? ?? 0;
      final consumedValPaise = origFineWt == 0
          ? 0
          : input.consumedFineWeightMg == remWt
          ? remVal
          : (BigInt.from(remVal) *
                    BigInt.from(input.consumedFineWeightMg) ~/
                    BigInt.from(remWt))
                .toInt();

      final allocId = _idGenerator.newId();
      final allocKey = _idGenerator.newId();
      final allocMap = {
        'id': allocId,
        'business_id': input.businessId,
        'deposit_id': input.depositId,
        'order_id': input.orderId,
        'invoice_id': null,
        'consumed_fine_weight_mg': input.consumedFineWeightMg,
        'consumed_value_paise': consumedValPaise,
        'settlement_type': FineSilverSettlementType.metalAgainstOrder.dbValue,
        'linked_payment_id': null,
        'allocated_at': now,
        'notes': _nullIfEmpty(input.notes),
        'idempotency_key': allocKey,
        'created_by': actorProfileId,
        'sync_status': SyncStatus.pending.dbValue,
      };
      await txn.insert('fine_silver_allocations', allocMap);

      final movId = _idGenerator.newId();
      final movKey = _idGenerator.newId();
      final movMap = <String, Object?>{
        'id': movId,
        'business_id': input.businessId,
        'customer_id': dep['customer_id'],
        'deposit_id': input.depositId,
        'movement_date': now.substring(0, 10),
        'movement_type': 'allocation',
        'fine_weight_delta_mg': -input.consumedFineWeightMg,
        'value_delta_paise': -consumedValPaise,
        'source_type': 'fine_silver_allocation',
        'source_id': allocId,
        'reversal_of_id': null,
        'notes': _nullIfEmpty(input.notes) ?? 'Allocated against order',
        'idempotency_key': movKey,
        'created_by': actorProfileId,
        'created_at': now,
        'sync_status': SyncStatus.pending.dbValue,
      };
      await txn.insert('fine_silver_movements', movMap);

      final newStatus = (remWt - input.consumedFineWeightMg) == 0
          ? FineSilverLotStatus.fullyUsed
          : FineSilverLotStatus.partiallyUsed;
      await txn.update(
        'fine_silver_deposits',
        {
          'status': newStatus.dbValue,
          'updated_at': now,
          'updated_by': actorProfileId,
          'sync_status': SyncStatus.pending.dbValue,
          'version': (dep['version'] as int? ?? 1) + 1,
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [input.businessId, input.depositId],
      );

      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'fine_silver_allocations',
        entityId: allocId,
        operation: 'insert',
        payload: allocMap,
        idempotencyKey: allocKey,
      );
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'fine_silver_movements',
        entityId: movId,
        operation: 'insert',
        payload: movMap,
        idempotencyKey: movKey,
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action: 'fine_silver_allocated',
        entityType: 'fine_silver_allocations',
        entityId: allocId,
        after: allocMap,
        deviceCode: await _getDeviceCode(txn),
      );
    });
  }

  /// Explicit cash settlement of a fine-silver lot (`LED-08`).
  ///
  /// Only when the user explicitly settles does this atomically create a
  /// `payments` row (`method = 'metal_settlement'`), link
  /// `fine_silver_allocations.linked_payment_id`, and post `'payment_credit'`
  /// to `ledger_entries`.
  Future<Payment> settleToCashAccount({
    required String businessId,
    required String depositId,
    required int consumedFineWeightMg,
    required int settlementAmountPaise,
    String? notes,
    String? actorProfileId,
  }) async {
    if (consumedFineWeightMg <= 0 || settlementAmountPaise <= 0) {
      throw ArgumentError(
        'Settlement fine weight and amount must both be greater than zero.',
      );
    }

    final ledgerRepo = SqliteLedgerRepository(
      database: _database,
      idGenerator: _idGenerator,
      clock: _clock,
      mutationRecorder: _mutationRecorder,
    );
    final paymentRepo = SqlitePaymentRepository(
      database: _database,
      idGenerator: _idGenerator,
      clock: _clock,
      mutationRecorder: _mutationRecorder,
      ledgerRepository: ledgerRepo,
      documentNumbers: _documentNumbers,
    );

    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final depRows = await txn.query(
        'fine_silver_deposits',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, depositId],
        limit: 1,
      );
      if (depRows.isEmpty) {
        throw StateError('Fine silver lot not found in active business.');
      }
      final dep = depRows.first;
      final balRows = await txn.rawQuery(
        '''
        SELECT COALESCE(SUM(fine_weight_delta_mg), 0) AS rem_wt
        FROM fine_silver_movements
        WHERE business_id = ? AND deposit_id = ?
      ''',
        [businessId, depositId],
      );
      final remWt = balRows.first['rem_wt'] as int? ?? 0;
      if (consumedFineWeightMg > remWt) {
        throw StateError('Settlement weight exceeds remaining metal in lot.');
      }

      final payment = await paymentRepo.recordPaymentInTxn(
        txn,
        RecordPaymentInput(
          businessId: businessId,
          customerId: dep['customer_id']! as String,
          paymentDate: now.substring(0, 10),
          amountPaise: settlementAmountPaise,
          method: PaymentMethod.metalSettlement,
          referenceNo: dep['receipt_number'] as String?,
          notes:
              _nullIfEmpty(notes) ??
              'Explicit metal settlement from ${dep['receipt_number']}',
        ),
        actorProfileId: actorProfileId,
      );

      final allocId = _idGenerator.newId();
      final allocKey = _idGenerator.newId();
      final allocMap = {
        'id': allocId,
        'business_id': businessId,
        'deposit_id': depositId,
        'order_id': null,
        'invoice_id': null,
        'consumed_fine_weight_mg': consumedFineWeightMg,
        'consumed_value_paise': settlementAmountPaise,
        'settlement_type':
            FineSilverSettlementType.explicitCashSettlement.dbValue,
        'linked_payment_id': payment.id,
        'allocated_at': now,
        'notes': _nullIfEmpty(notes),
        'idempotency_key': allocKey,
        'created_by': actorProfileId,
        'sync_status': SyncStatus.pending.dbValue,
      };
      await txn.insert('fine_silver_allocations', allocMap);

      final settleMovId = _idGenerator.newId();
      final settleMovKey = _idGenerator.newId();
      final settleMovMap = <String, Object?>{
        'id': settleMovId,
        'business_id': businessId,
        'customer_id': dep['customer_id'],
        'deposit_id': depositId,
        'movement_date': now.substring(0, 10),
        'movement_type': 'allocation',
        'fine_weight_delta_mg': -consumedFineWeightMg,
        'value_delta_paise': -settlementAmountPaise,
        'source_type': 'metal_settlement',
        'source_id': payment.id,
        'reversal_of_id': null,
        'notes': 'Settled to ${payment.paymentNumber}',
        'idempotency_key': settleMovKey,
        'created_by': actorProfileId,
        'created_at': now,
        'sync_status': SyncStatus.pending.dbValue,
      };
      await txn.insert('fine_silver_movements', settleMovMap);

      final newStatus = (remWt - consumedFineWeightMg) == 0
          ? FineSilverLotStatus.fullyUsed
          : FineSilverLotStatus.partiallyUsed;
      await txn.update(
        'fine_silver_deposits',
        {
          'status': newStatus.dbValue,
          'updated_at': now,
          'updated_by': actorProfileId,
          'sync_status': SyncStatus.pending.dbValue,
          'version': (dep['version'] as int? ?? 1) + 1,
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, depositId],
      );

      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'fine_silver_allocations',
        entityId: allocId,
        operation: 'insert',
        payload: allocMap,
        idempotencyKey: allocKey,
      );
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'fine_silver_movements',
        entityId: settleMovId,
        operation: 'insert',
        payload: settleMovMap,
        idempotencyKey: settleMovKey,
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: 'fine_silver_cash_settlement',
        entityType: 'fine_silver_allocations',
        entityId: allocId,
        after: allocMap,
        reason: _nullIfEmpty(notes),
        deviceCode: await _getDeviceCode(txn),
      );
      return payment;
    });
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
