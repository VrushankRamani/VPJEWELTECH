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
import '../domain/fine_silver_calculator.dart';
import '../domain/fine_silver_models.dart';
import '../domain/fine_silver_repository.dart';

String _fiscalYearCode(DateTime date) {
  final startYear = date.month >= 4 ? date.year : date.year - 1;
  final endYear = startYear + 1;
  return '${(startYear % 100).toString().padLeft(2, '0')}'
      '${(endYear % 100).toString().padLeft(2, '0')}';
}

final class SqliteFineSilverRepository implements FineSilverRepository {
  SqliteFineSilverRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  String _lotBalanceSelectSql(String whereClause) =>
      '''
    SELECT
      d.*,
      c.name AS customer_name,
      COALESCE((
        SELECT SUM(CASE WHEN m.movement_type IN ('partial_usage', 'full_usage', 'manufacturing_consumption') THEN ABS(m.fine_weight_delta_mg) ELSE 0 END)
        FROM fine_silver_movements m
        WHERE m.business_id = d.business_id AND m.deposit_id = d.id
      ), 0) AS used_fine_mg,
      COALESCE((
        SELECT SUM(CASE WHEN m.movement_type = 'returned_to_customer' THEN ABS(m.fine_weight_delta_mg) ELSE 0 END)
        FROM fine_silver_movements m
        WHERE m.business_id = d.business_id AND m.deposit_id = d.id
      ), 0) AS returned_fine_mg,
      COALESCE((
        SELECT SUM(m.fine_weight_delta_mg)
        FROM fine_silver_movements m
        WHERE m.business_id = d.business_id AND m.deposit_id = d.id
      ), 0) AS remaining_fine_mg
    FROM fine_silver_deposits d
    INNER JOIN customers c ON c.business_id = d.business_id AND c.id = d.customer_id
    WHERE $whereClause
  ''';

  @override
  Future<List<FineSilverDepositLot>> listDeposits({
    required String businessId,
    String? customerId,
    FineSilverOwnershipMode? ownershipFilter,
  }) async {
    final where = <String>['d.business_id = ?'];
    final args = <Object?>[businessId];
    if (customerId != null && customerId.isNotEmpty) {
      where.add('d.customer_id = ?');
      args.add(customerId);
    }
    if (ownershipFilter != null) {
      where.add('d.ownership_mode = ?');
      args.add(ownershipFilter.dbValue);
    }

    final rows = await _db.rawQuery(
      '${_lotBalanceSelectSql(where.join(' AND '))} ORDER BY d.deposit_date DESC, d.created_at DESC',
      args,
    );
    return rows.map(FineSilverDepositLot.fromMap).toList();
  }

  @override
  Future<FineSilverDepositLot?> getDepositById({
    required String businessId,
    required String depositId,
  }) async {
    final rows = await _db.rawQuery(
      '${_lotBalanceSelectSql('d.business_id = ? AND d.id = ?')} LIMIT 1',
      [businessId, depositId],
    );
    if (rows.isEmpty) return null;
    return FineSilverDepositLot.fromMap(rows.first);
  }

  @override
  Future<List<FineSilverMovementRecord>> listMovements({
    required String businessId,
    String? depositId,
    String? customerId,
  }) async {
    final where = <String>['business_id = ?'];
    final args = <Object?>[businessId];
    if (depositId != null && depositId.isNotEmpty) {
      where.add('deposit_id = ?');
      args.add(depositId);
    }
    if (customerId != null && customerId.isNotEmpty) {
      where.add('customer_id = ?');
      args.add(customerId);
    }
    final rows = await _db.query(
      'fine_silver_movements',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'movement_date DESC, created_at DESC',
    );
    return rows.map(FineSilverMovementRecord.fromMap).toList();
  }

  @override
  Future<int> getCustomerMetalBalanceFineMg({
    required String businessId,
    required String customerId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT COALESCE(SUM(m.fine_weight_delta_mg), 0) AS bal
      FROM fine_silver_movements m
      INNER JOIN fine_silver_deposits d
        ON d.business_id = m.business_id AND d.id = m.deposit_id
      WHERE m.business_id = ?
        AND m.customer_id = ?
        AND d.ownership_mode = 'customer_owned'
      ''',
      [businessId, customerId],
    );
    return (rows.first['bal'] as int?) ?? 0;
  }

  @override
  Future<FineSilverDepositLot> createDeposit({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateFineSilverDepositInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (input.grossWeightMg <= 0) {
      throw ArgumentError('Gross weight must be greater than zero.');
    }
    if (input.appliedRateMicroInrPerG <= 0) {
      throw ArgumentError('Fine silver rate must be positive.');
    }
    TouchX100(input.declaredTouchX100);
    if (input.testedTouchX100 != null) TouchX100(input.testedTouchX100!);
    if (input.manualOverrideTouchX100 != null) {
      TouchX100(input.manualOverrideTouchX100!);
      if (input.overrideReason == null ||
          input.overrideReason!.trim().isEmpty) {
        throw ArgumentError('A reason is required for manual touch override.');
      }
    }

    // Clearly distinguish declared vs tested vs manual override touch.
    final TouchBasis basis;
    final String verificationStatus;
    final int appliedTouch;
    if (input.manualOverrideTouchX100 != null) {
      basis = TouchBasis.manualOverride;
      verificationStatus = 'overridden';
      appliedTouch = input.manualOverrideTouchX100!;
    } else if (input.testedTouchX100 != null) {
      basis = TouchBasis.tested;
      verificationStatus = 'verified';
      appliedTouch = input.testedTouchX100!;
    } else {
      basis = TouchBasis.declared;
      verificationStatus = 'declared_only';
      appliedTouch = input.declaredTouchX100;
    }

    final calc = FineSilverCalculator.calculate(
      grossWeightMg: input.grossWeightMg,
      appliedTouchX100: appliedTouch,
      appliedRateMicroInrPerG: input.appliedRateMicroInrPerG,
      valuationMode: input.valuationMode,
      deductionBasis: input.deductionBasis,
      deductionPctX10000: input.deductionPctX10000,
      directAgreedValuePaise: input.directAgreedValuePaise,
    );

    final depositId = _uuid.v4();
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

      final fy = includeFiscalYear ? _fiscalYearCode(input.depositDate) : '';
      final depositNumber = await allocateDocumentNumberInTransaction(
        txn,
        businessId: businessId,
        docType: DocumentType.fineReceipt,
        deviceCode: deviceCode,
        fiscalYear: fy,
        uuid: _uuid,
      );

      // Lock the fine silver rate snapshot in `rate_locks`.
      final lockId = _uuid.v4();
      final ratePerKg = input.appliedRateMicroInrPerG ~/ 10;
      await txn.insert('rate_locks', {
        'id': lockId,
        'business_id': businessId,
        'lock_number': 'RLK-$depositNumber',
        'customer_id': input.customerId,
        'metal': 'silver',
        'purity_benchmark': '999',
        'base_rate_paise_per_kg': ratePerKg > 0 ? ratePerKg : 1,
        'markup_pct_x10000': 0,
        'locked_rate_paise_per_kg': ratePerKg > 0 ? ratePerKg : 1,
        'locked_rate_micro_inr_per_g': input.appliedRateMicroInrPerG,
        'fine_rate_micro_inr_per_g': input.appliedRateMicroInrPerG,
        'rate_source': input.rateSource.trim().isEmpty
            ? 'Manual'
            : input.rateSource.trim(),
        'rate_effective_at': input.rateEffectiveAt.toUtc().toIso8601String(),
        'locked_at': now,
        'rounding_mode': 'half_up',
        'calculation_version': 'v1',
        'entry_source': input.manualOverrideTouchX100 != null
            ? 'manual_override'
            : 'order_confirmation',
        'override_reason': Validators.nullIfBlank(input.overrideReason),
        'covered_weight_mg': calc.acceptedFineWeightMg,
        'covered_value_paise': calc.acceptedValuePaise,
        'remaining_weight_mg': calc.acceptedFineWeightMg,
        'remaining_value_paise': calc.acceptedValuePaise,
        'status': 'available',
        'created_at': now,
        'updated_at': now,
        'created_by': actorProfileId,
        'row_version': 1,
        'sync_status': 'pending',
      });

      // Mode B (Outright Purchase): explicit ledger credit + optional business stock.
      // Mode A (Customer-Owned): NEVER touches cash ledger or business inventory!
      String? ledgerId;
      String? stockMovementId;
      if (input.ownershipMode == FineSilverOwnershipMode.outrightPurchase) {
        if (calc.acceptedValuePaise > 0) {
          ledgerId = _uuid.v4();
          await txn.insert('ledger_entries', {
            'id': ledgerId,
            'business_id': businessId,
            'customer_id': input.customerId,
            'entry_date': input.depositDate.toUtc().toIso8601String(),
            'entry_type': 'fine_silver_settlement',
            'debit_paise': 0,
            'credit_paise': calc.acceptedValuePaise,
            'source_type': 'fine_silver_purchase',
            'source_id': depositId,
            'description': 'Outright silver purchase $depositNumber',
            'created_at': now,
            'created_by': actorProfileId,
            'sync_status': 'pending',
          });
        }

        if (input.addPurchasedToBusinessStock) {
          final stockItemId = _uuid.v4();
          await txn.insert('stock_items', {
            'id': stockItemId,
            'business_id': businessId,
            'stock_bucket': StockBucket.rawSilver.dbValue,
            'item_code': 'PUR-$depositNumber',
            'item_name': 'Purchased Silver ($depositNumber)',
            'default_touch_x100': appliedTouch,
            'is_active': 1,
            'created_at': now,
            'updated_at': now,
            'created_by': actorProfileId,
            'row_version': 1,
            'sync_status': 'pending',
          });
          stockMovementId = await insertStockMovementInTransaction(
            txn,
            businessId: businessId,
            stockItemId: stockItemId,
            stockBucket: StockBucket.rawSilver,
            movementType: StockMovementType.stockReceived,
            quantityDelta: 1,
            grossWeightDeltaMg: input.grossWeightMg,
            touchX100: appliedTouch,
            fineWeightDeltaMg: calc.acceptedFineWeightMg,
            sourceType: 'fine_silver_purchase',
            sourceId: depositId,
            reason: 'Outright purchase $depositNumber',
            actorRole: BusinessRole.owner,
            actorProfileId: actorProfileId,
            deviceId: deviceId,
            uuid: _uuid,
          );
        }
      }

      final depositPayload = <String, Object?>{
        'id': depositId,
        'business_id': businessId,
        'deposit_number': depositNumber,
        'customer_id': input.customerId,
        'deposit_date': input.depositDate.toUtc().toIso8601String(),
        'ownership_mode': input.ownershipMode.dbValue,
        'gross_weight_mg': input.grossWeightMg,
        'declared_touch_x100': input.declaredTouchX100,
        'tested_touch_x100': input.testedTouchX100,
        'applied_touch_x100': appliedTouch,
        'applied_touch_basis': basis.dbValue,
        'touch_verification_status': verificationStatus,
        'override_reason': Validators.nullIfBlank(input.overrideReason),
        'fine_weight_mg': calc.fineWeightMg,
        'rate_lock_id': lockId,
        'applied_rate_micro_inr_per_g': input.appliedRateMicroInrPerG,
        'rate_source': input.rateSource.trim().isEmpty
            ? 'Manual'
            : input.rateSource.trim(),
        'rate_effective_at': input.rateEffectiveAt.toUtc().toIso8601String(),
        'valuation_mode': input.valuationMode.dbValue,
        'deduction_basis': input.deductionBasis.dbValue,
        'deduction_pct_x10000': input.deductionPctX10000,
        'gross_fine_value_paise': calc.grossFineValuePaise,
        'deduction_amount_paise': calc.deductionAmountPaise,
        'accepted_fine_weight_mg': calc.acceptedFineWeightMg,
        'accepted_value_paise': calc.acceptedValuePaise,
        'ledger_entry_id': ledgerId,
        'stock_movement_id': stockMovementId,
        'status':
            input.ownershipMode == FineSilverOwnershipMode.outrightPurchase
            ? FineSilverLotStatus.fullyUsed.dbValue
            : FineSilverLotStatus.available.dbValue,
        'notes': Validators.nullIfBlank(input.notes),
        'created_at': now,
        'updated_at': now,
        'created_by': actorProfileId,
        'updated_by': actorProfileId,
        'row_version': 1,
        'sync_status': 'pending',
      };
      await txn.insert('fine_silver_deposits', depositPayload);

      // Record opening deposit entry on the append-only metal ledger.
      final movId = _uuid.v4();
      await txn.insert('fine_silver_movements', {
        'id': movId,
        'business_id': businessId,
        'customer_id': input.customerId,
        'deposit_id': depositId,
        'movement_date': input.depositDate.toUtc().toIso8601String(),
        'movement_type': FineSilverMovementType.deposit.dbValue,
        'gross_weight_delta_mg': input.grossWeightMg,
        'fine_weight_delta_mg': calc.acceptedFineWeightMg,
        'source_type': 'fine_silver_deposit',
        'source_id': depositId,
        'reason': input.ownershipMode == FineSilverOwnershipMode.customerOwned
            ? 'Customer-owned metal deposited'
            : 'Outright purchase recorded',
        'created_at': now,
        'created_by': actorProfileId,
        'sync_status': 'pending',
      });

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'fine_silver_deposits',
        entityId: depositId,
        operation: 'insert',
        payload: depositPayload,
        uuid: _uuid,
      );
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'fine_silver.deposited',
        entityType: 'fine_silver_deposits',
        entityId: depositId,
        after: {
          'deposit_number': depositNumber,
          'ownership_mode': input.ownershipMode.dbValue,
          'fine_weight_mg': calc.fineWeightMg,
          'accepted_value_paise': calc.acceptedValuePaise,
        },
        reason: input.overrideReason,
      );
    });

    return (await getDepositById(
      businessId: businessId,
      depositId: depositId,
    ))!;
  }

  @override
  Future<FineSilverDepositLot> recordLotUsage({
    required String businessId,
    required String depositId,
    required FineSilverMovementType movementType,
    required int fineWeightMg,
    String? sourceType,
    String? sourceId,
    required String reason,
    String? notes,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (fineWeightMg <= 0) {
      throw ArgumentError('Fine weight must be greater than zero.');
    }
    if (reason.trim().isEmpty) {
      throw ArgumentError('A reason is required for metal usage or release.');
    }
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final lotRows = await txn.query(
        'fine_silver_deposits',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, depositId],
        limit: 1,
      );
      if (lotRows.isEmpty) {
        throw ArgumentError('Deposit lot not found in active business.');
      }
      final lot = lotRows.first;
      final balRows = await txn.rawQuery(
        'SELECT COALESCE(SUM(fine_weight_delta_mg), 0) AS rem FROM fine_silver_movements WHERE business_id = ? AND deposit_id = ?',
        [businessId, depositId],
      );
      final remaining = (balRows.first['rem'] as int?) ?? 0;
      if (fineWeightMg > remaining) {
        throw StateError(
          'Overuse blocked: only ${WeightMg(remaining).formatGrams(trimTrailingZeros: true)} fine silver remaining in ${lot['deposit_number']}.',
        );
      }

      await txn.insert('fine_silver_movements', {
        'id': _uuid.v4(),
        'business_id': businessId,
        'customer_id': lot['customer_id']! as String,
        'deposit_id': depositId,
        'movement_date': now,
        'movement_type': movementType.dbValue,
        'gross_weight_delta_mg': 0,
        'fine_weight_delta_mg': -fineWeightMg,
        'source_type': sourceType ?? movementType.dbValue,
        'source_id': sourceId ?? depositId,
        'reason': reason.trim(),
        'notes': Validators.nullIfBlank(notes),
        'created_at': now,
        'created_by': actorProfileId,
        'sync_status': 'pending',
      });

      final nextRemaining = remaining - fineWeightMg;
      final FineSilverLotStatus nextStatus;
      if (nextRemaining == 0) {
        nextStatus = movementType == FineSilverMovementType.returnedToCustomer
            ? FineSilverLotStatus.returned
            : FineSilverLotStatus.fullyUsed;
      } else {
        nextStatus = FineSilverLotStatus.partiallyUsed;
      }

      await txn.update(
        'fine_silver_deposits',
        {
          'status': nextStatus.dbValue,
          'updated_at': now,
          'updated_by': actorProfileId,
          'sync_status': 'pending',
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, depositId],
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'fine_silver.${movementType.dbValue}',
        entityType: 'fine_silver_deposits',
        entityId: depositId,
        after: {
          'fine_weight_mg': fineWeightMg,
          'remaining_fine_mg': nextRemaining,
        },
        reason: reason.trim(),
      );
    });

    return (await getDepositById(
      businessId: businessId,
      depositId: depositId,
    ))!;
  }
}
