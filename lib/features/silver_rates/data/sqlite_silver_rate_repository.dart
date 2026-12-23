import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/document_number_service.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../core/utils/precision.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/silver_rate.dart';
import '../../../shared/models/sync_status.dart';

class RecordSilverRateInput {
  const RecordSilverRateInput({
    required this.businessId,
    required this.baseRatePaisePerKg,
    this.unit = 'kg',
    this.purityBenchmark = '999',
    this.sourceType = RateSourceType.manual,
    this.sourceName = 'Manual entry',
    this.markupBpsOverride,
    this.overrideReason,
    this.effectiveDate,
    this.fetchedAtIso,
  });

  final String businessId;
  final int baseRatePaisePerKg;
  final String unit;
  final String purityBenchmark;
  final RateSourceType sourceType;
  final String sourceName;
  final int? markupBpsOverride;
  final String? overrideReason;
  final String? effectiveDate;
  final String? fetchedAtIso;
}

class CreateRateRuleInput {
  const CreateRateRuleInput({
    required this.businessId,
    required this.scopeType,
    this.scopeId,
    required this.markupBps,
    required this.effectiveFrom,
    this.effectiveTo,
    this.notes,
  });

  final String businessId;
  final RateRuleScope scopeType;
  final String? scopeId;
  final int markupBps;
  final String effectiveFrom;
  final String? effectiveTo;
  final String? notes;
}

class CreateRateLockInput {
  const CreateRateLockInput({
    required this.businessId,
    required this.customerId,
    this.purityBasis = '999',
    required this.lockedRatePaisePerKg,
    this.rateSourceRef,
    this.totalWeightMg,
    this.totalValuePaise,
    this.adjustmentBps = 0,
    this.notes,
  });

  final String businessId;
  final String customerId;
  final String purityBasis;
  final int lockedRatePaisePerKg;
  final String? rateSourceRef;
  final int? totalWeightMg;
  final int? totalValuePaise;
  final int adjustmentBps;
  final String? notes;
}

class SqliteSilverRateRepository {
  SqliteSilverRateRepository({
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

  Future<SilverRate?> getLatestActiveRate({required String businessId}) async {
    final rows = await _database.raw.query(
      'silver_rates',
      where: "business_id = ? AND status = 'active'",
      whereArgs: [businessId],
      orderBy: 'fetched_at DESC, created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SilverRate.fromMap(rows.first);
  }

  Future<List<SilverRate>> listRateHistory({
    required String businessId,
    int limit = 100,
  }) async {
    final rows = await _database.raw.query(
      'silver_rates',
      where: 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'fetched_at DESC, created_at DESC',
      limit: limit,
    );
    return rows.map(SilverRate.fromMap).toList();
  }

  Future<SilverRate> recordRate(
    RecordSilverRateInput input, {
    String? actorProfileId,
  }) async {
    if (input.baseRatePaisePerKg <= 0) {
      throw ArgumentError('Silver rate must be greater than zero.');
    }
    if (input.markupBpsOverride != null &&
        (input.overrideReason == null ||
            input.overrideReason!.trim().isEmpty)) {
      throw ArgumentError(
        'An audit reason is required when manually overriding markup.',
      );
    }

    final now = _clock.nowIsoUtc();
    final fetchedAt = input.fetchedAtIso ?? now;
    final effectiveDate = input.effectiveDate ?? now.substring(0, 10);

    return _database.transaction((txn) async {
      final settingsRows = await txn.query(
        'business_settings',
        columns: ['default_markup_bps', 'rounding_policy'],
        where: 'business_id = ?',
        whereArgs: [input.businessId],
        limit: 1,
      );
      final defaultMarkupBps = settingsRows.isEmpty
          ? 0
          : (settingsRows.first['default_markup_bps'] as int? ?? 0);
      final rounding = RoundingPolicy.fromDb(
        settingsRows.isEmpty
            ? null
            : settingsRows.first['rounding_policy'] as String?,
      );

      final markupBps = input.markupBpsOverride ?? defaultMarkupBps;
      final baseKg = RatePerKg.fromPaise(input.baseRatePaisePerKg);
      final baseGram = baseKg.toRatePerGram(policy: rounding);
      final sellingKg = SilverCalculator.applyMarkupToKgRate(
        baseRate: baseKg,
        markup: PercentageBps.fromBps(markupBps),
        policy: rounding,
      );
      final sellingGram = sellingKg.toRatePerGram(policy: rounding);

      // Supersede prior active rates for this business.
      await txn.update(
        'silver_rates',
        {'status': RateEntryStatus.superseded.dbValue},
        where: "business_id = ? AND status = 'active'",
        whereArgs: [input.businessId],
      );

      final rate = SilverRate(
        id: _idGenerator.newId(),
        businessId: input.businessId,
        sourceType: input.sourceType,
        sourceName: input.sourceName.trim().isEmpty
            ? 'Manual entry'
            : input.sourceName.trim(),
        purityBenchmark: input.purityBenchmark.trim().isEmpty
            ? '999'
            : input.purityBenchmark.trim(),
        unit: input.unit == 'g' ? 'g' : 'kg',
        baseRatePaisePerKg: baseKg.paisePerKg,
        baseRateE4PerG: baseGram.e4PerGram,
        markupBpsApplied: markupBps,
        effectiveSellingE4PerG: sellingGram.e4PerGram,
        fetchedAt: fetchedAt,
        effectiveDate: effectiveDate,
        status: RateEntryStatus.active,
        overrideReason: _nullIfEmpty(input.overrideReason),
        createdBy: actorProfileId,
        createdAt: now,
      );

      await txn.insert('silver_rates', rate.toMap());
      final deviceCode = await _getDeviceCode(txn);

      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'silver_rates',
        entityId: rate.id,
        operation: 'insert',
        payload: rate.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action:
            input.overrideReason != null &&
                input.overrideReason!.trim().isNotEmpty
            ? 'silver_rate_override'
            : 'silver_rate_recorded',
        entityType: 'silver_rates',
        entityId: rate.id,
        after: rate.toMap(),
        reason: rate.overrideReason,
        deviceCode: deviceCode,
      );

      return rate;
    });
  }

  /// Resolves effective markup bps honoring `enable_customer_specific_rates`.
  Future<int> resolveMarkupBps({
    required String businessId,
    String? customerId,
    String? productId,
    String? categoryId,
  }) async {
    final settingsRows = await _database.raw.query(
      'business_settings',
      columns: ['default_markup_bps', 'enable_customer_specific_rates'],
      where: 'business_id = ?',
      whereArgs: [businessId],
      limit: 1,
    );
    final defaultMarkup = settingsRows.isEmpty
        ? 0
        : (settingsRows.first['default_markup_bps'] as int? ?? 0);
    final customEnabled =
        settingsRows.isNotEmpty &&
        (settingsRows.first['enable_customer_specific_rates'] as int? ?? 0) ==
            1;
    if (!customEnabled) return defaultMarkup;

    final rules = await listRateRules(businessId: businessId, activeOnly: true);
    int? pick(RateRuleScope scope, String? scopeId) {
      for (final r in rules) {
        if (r.scopeType == scope && r.scopeId == scopeId) {
          return r.markupBps;
        }
      }
      return null;
    }

    if (customerId != null && productId != null) {
      final cp = pick(RateRuleScope.customerProduct, '$customerId:$productId');
      if (cp != null) return cp;
    }
    if (customerId != null) {
      final c = pick(RateRuleScope.customer, customerId);
      if (c != null) return c;
    }
    if (productId != null) {
      final p = pick(RateRuleScope.product, productId);
      if (p != null) return p;
    }
    if (categoryId != null) {
      final cat = pick(RateRuleScope.category, categoryId);
      if (cat != null) return cat;
    }
    return pick(RateRuleScope.defaultRule, null) ?? defaultMarkup;
  }

  Future<List<RateRule>> listRateRules({
    required String businessId,
    bool activeOnly = false,
  }) async {
    final rows = await _database.raw.query(
      'rate_rules',
      where: activeOnly
          ? 'business_id = ? AND is_active = 1'
          : 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'created_at DESC',
    );
    return rows.map(RateRule.fromMap).toList();
  }

  Future<RateRule> createRateRule(
    CreateRateRuleInput input, {
    String? actorProfileId,
  }) async {
    if (input.markupBps < 0 || input.markupBps > 10000) {
      throw RangeError.range(input.markupBps, 0, 10000, 'markupBps');
    }
    final now = _clock.nowIsoUtc();
    final rule = RateRule(
      id: _idGenerator.newId(),
      businessId: input.businessId,
      scopeType: input.scopeType,
      scopeId: _nullIfEmpty(input.scopeId),
      markupBps: input.markupBps,
      effectiveFrom: input.effectiveFrom,
      effectiveTo: _nullIfEmpty(input.effectiveTo),
      notes: _nullIfEmpty(input.notes),
      createdAt: now,
      updatedAt: now,
      createdBy: actorProfileId,
      updatedBy: actorProfileId,
    );

    return _database.transaction((txn) async {
      await txn.insert('rate_rules', rule.toMap());
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'rate_rules',
        entityId: rule.id,
        operation: 'insert',
        payload: rule.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action: 'rate_rule_created',
        entityType: 'rate_rules',
        entityId: rule.id,
        after: rule.toMap(),
        deviceCode: await _getDeviceCode(txn),
      );
      return rule;
    });
  }

  Future<List<RateLock>> listRateLocks({
    required String businessId,
    String? customerId,
    bool availableOnly = false,
  }) async {
    final whereParts = <String>['rl.business_id = ?'];
    final args = <Object?>[businessId];
    if (customerId != null && customerId.isNotEmpty) {
      whereParts.add('rl.customer_id = ?');
      args.add(customerId);
    }
    if (availableOnly) {
      whereParts.add("rl.status IN ('available', 'partially_used')");
    }

    final rows = await _database.raw.rawQuery('''
      SELECT rl.*, c.business_name AS customer_name
      FROM rate_locks rl
      JOIN customers c ON c.id = rl.customer_id AND c.business_id = rl.business_id
      WHERE ${whereParts.join(' AND ')}
      ORDER BY rl.locked_at DESC, rl.created_at DESC
    ''', args);

    final result = <RateLock>[];
    for (final row in rows) {
      final lockId = row['id']! as String;
      // Dynamically compute used weight/value from active fine-silver deposits linked to this lock.
      final useRes = await _database.raw.rawQuery(
        '''
        SELECT
          COALESCE(SUM(fine_weight_mg), 0) AS used_wt,
          COALESCE(SUM(accepted_value_paise), 0) AS used_val
        FROM fine_silver_deposits
        WHERE business_id = ? AND rate_lock_id = ? AND status != 'cancelled'
      ''',
        [businessId, lockId],
      );
      result.add(
        RateLock.fromMap(
          row,
          usedWeightMg: useRes.first['used_wt'] as int? ?? 0,
          usedValuePaise: useRes.first['used_val'] as int? ?? 0,
        ),
      );
    }
    return result;
  }

  Future<RateLock> createRateLock(
    CreateRateLockInput input, {
    String? actorProfileId,
  }) async {
    if (input.lockedRatePaisePerKg <= 0) {
      throw ArgumentError('Locked rate must be greater than zero.');
    }
    final now = _clock.nowIsoUtc();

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
        columns: ['rounding_policy'],
        where: 'business_id = ?',
        whereArgs: [input.businessId],
        limit: 1,
      );
      final rounding = RoundingPolicy.fromDb(
        settingsRows.isEmpty
            ? null
            : settingsRows.first['rounding_policy'] as String?,
      );

      final lockNumber = await _documentNumbers.nextNumber(
        txn,
        businessId: input.businessId,
        docType: 'rate_lock',
        prefix: 'RLK',
      );
      final perKg = RatePerKg.fromPaise(input.lockedRatePaisePerKg);
      final perG = perKg.toRatePerGram(policy: rounding);

      final lock = RateLock(
        id: _idGenerator.newId(),
        businessId: input.businessId,
        customerId: input.customerId,
        customerName: custRows.first['business_name'] as String?,
        lockNumber: lockNumber,
        purityBasis: input.purityBasis.trim().isEmpty
            ? '999'
            : input.purityBasis.trim(),
        lockedRatePaisePerKg: perKg.paisePerKg,
        lockedRateE4PerG: perG.e4PerGram,
        rateSourceRef: _nullIfEmpty(input.rateSourceRef),
        lockedAt: now,
        totalWeightMg: input.totalWeightMg,
        totalValuePaise: input.totalValuePaise,
        adjustmentBps: input.adjustmentBps,
        notes: _nullIfEmpty(input.notes),
        createdBy: actorProfileId,
        createdAt: now,
        updatedAt: now,
        updatedBy: actorProfileId,
      );

      await txn.insert('rate_locks', lock.toMap());
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: input.businessId,
        entityType: 'rate_locks',
        entityId: lock.id,
        operation: 'insert',
        payload: lock.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: input.businessId,
        actorProfileId: actorProfileId,
        action: 'rate_lock_created',
        entityType: 'rate_locks',
        entityId: lock.id,
        after: lock.toMap(),
        deviceCode: await _getDeviceCode(txn),
      );
      return lock;
    });
  }

  Future<RateLock> cancelRateLock({
    required String businessId,
    required String rateLockId,
    required String reason,
    String? actorProfileId,
  }) async {
    if (reason.trim().isEmpty) {
      throw ArgumentError('A cancellation reason is required.');
    }
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'rate_locks',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, rateLockId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Rate lock not found in active business.');
      }
      final before = rows.first;
      final updated = <String, Object?>{
        ...before,
        'status': RateLockStatus.cancelled.dbValue,
        'cancellation_reason': reason.trim(),
        'updated_at': now,
        'updated_by': actorProfileId,
        'sync_status': SyncStatus.pending.dbValue,
        'version': (before['version'] as int? ?? 1) + 1,
      };
      await txn.update(
        'rate_locks',
        updated,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, rateLockId],
      );
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'rate_locks',
        entityId: rateLockId,
        operation: 'update',
        payload: updated,
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: 'rate_lock_cancelled',
        entityType: 'rate_locks',
        entityId: rateLockId,
        before: before,
        after: updated,
        reason: reason.trim(),
        deviceCode: await _getDeviceCode(txn),
      );
      return RateLock.fromMap(updated);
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
