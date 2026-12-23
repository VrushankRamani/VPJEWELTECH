import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/repositories/sqlite_audit_repository.dart';
import '../../../core/sync/sync_outbox_helper.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/precision_values.dart';
import '../domain/rate_calculator.dart';
import '../domain/silver_rate_models.dart';
import '../domain/silver_rate_repository.dart';

final class SqliteSilverRateRepository implements SilverRateRepository {
  SqliteSilverRateRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<SilverRateRecord?> getCurrentRate(String businessId) async {
    final rows = await _db.query(
      'silver_rates',
      where: "business_id = ? AND status = 'active'",
      whereArgs: [businessId],
      orderBy: 'effective_at DESC, created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) {
      // Fallback: if none marked active, show the latest saved historical rate
      final latestRows = await _db.query(
        'silver_rates',
        where: 'business_id = ?',
        whereArgs: [businessId],
        orderBy: 'effective_at DESC, created_at DESC',
        limit: 1,
      );
      if (latestRows.isEmpty) return null;
      return SilverRateRecord.fromMap(latestRows.first);
    }
    return SilverRateRecord.fromMap(rows.first);
  }

  @override
  Future<SilverRateDashboardSummary> getDashboardSummary({
    required String businessId,
    required int staleThresholdHours,
    DateTime? now,
  }) async {
    final rows = await _db.query(
      'silver_rates',
      where: 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'created_at DESC, effective_at DESC',
      limit: 2,
    );

    if (rows.isEmpty) {
      return const SilverRateDashboardSummary(
        currentRate: null,
        previousRate: null,
        freshness: RateFreshnessStatus.unavailable,
      );
    }

    final current = SilverRateRecord.fromMap(rows[0]);
    final previous = rows.length > 1 ? SilverRateRecord.fromMap(rows[1]) : null;
    final freshness = RateCalculator.determineFreshness(
      rate: current,
      staleThresholdHours: staleThresholdHours,
      now: now,
    );

    return SilverRateDashboardSummary(
      currentRate: current,
      previousRate: previous,
      freshness: freshness,
    );
  }

  @override
  Future<List<SilverRateRecord>> listHistory({
    required String businessId,
    String? sourceQuery,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    final whereClauses = <String>['business_id = ?'];
    final args = <Object?>[businessId];

    final source = sourceQuery?.trim() ?? '';
    if (source.isNotEmpty) {
      whereClauses.add(
        '(LOWER(source) LIKE ? OR LOWER(COALESCE(source_reference, \'\')) LIKE ?)',
      );
      final like = '%${source.toLowerCase()}%';
      args.addAll([like, like]);
    }

    if (fromDate != null) {
      whereClauses.add('effective_at >= ?');
      args.add(fromDate.toUtc().toIso8601String());
    }

    if (toDate != null) {
      final endOfDay = DateTime.utc(
        toDate.year,
        toDate.month,
        toDate.day,
        23,
        59,
        59,
      );
      whereClauses.add('effective_at <= ?');
      args.add(endOfDay.toIso8601String());
    }

    final rows = await _db.query(
      'silver_rates',
      where: whereClauses.join(' AND '),
      whereArgs: args,
      orderBy: 'created_at DESC, effective_at DESC',
    );
    return rows.map(SilverRateRecord.fromMap).toList();
  }

  @override
  Future<SilverRateRecord> addRate({
    required String businessId,
    required CreateSilverRateInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final source = input.source.trim();
    if (source.isEmpty) {
      throw ArgumentError('Rate source is required.');
    }
    if (input.rateValue <= 0) {
      throw ArgumentError('Market silver rate must be greater than zero.');
    }
    if (input.markupPctX10000 < 0 ||
        input.markupPctX10000 > PercentageX10000.hundredPct) {
      throw ArgumentError('Markup percentage must be between 0% and 100%.');
    }
    if (input.fineDeductionPctX10000 < 0 ||
        input.fineDeductionPctX10000 > PercentageX10000.hundredPct) {
      throw ArgumentError('Fine silver deduction must be between 0% and 100%.');
    }
    if (input.entryType == RateEntryType.correction &&
        (input.overrideReason == null ||
            input.overrideReason!.trim().isEmpty)) {
      throw ArgumentError('A reason is required for a rate correction.');
    }

    final breakdown = RateCalculator.computeBreakdown(
      rateValue: input.rateValue,
      inputUnit: input.inputUnit,
      markup: PercentageX10000(input.markupPctX10000),
      fineDeduction: PercentageX10000(input.fineDeductionPctX10000),
      fineDeductionBasis: input.fineDeductionBasis,
      rounding: input.roundingMode,
    );

    final now = DateTime.now().toUtc().toIso8601String();
    final effectiveIso = input.effectiveAt.toUtc().toIso8601String();
    final rateId = _uuid.v4();

    final payload = <String, Object?>{
      'id': rateId,
      'business_id': businessId,
      'source': source,
      'entry_type': input.entryType.dbValue,
      'source_reference': Validators.nullIfBlank(input.sourceReference),
      'purity_benchmark': input.purityBenchmark.trim().isEmpty
          ? '999'
          : input.purityBenchmark.trim(),
      'input_unit': input.inputUnit.dbValue,
      'base_rate_paise_per_kg': breakdown.basePerKg.paisePerKg,
      'base_rate_micro_inr_per_g': breakdown.basePerGram.microInrPerG,
      'markup_pct_x10000': input.markupPctX10000,
      'selling_rate_paise_per_kg': breakdown.sellingPerKg.paisePerKg,
      'selling_rate_micro_inr_per_g': breakdown.sellingPerGram.microInrPerG,
      'fine_deduction_pct_x10000': input.fineDeductionPctX10000,
      'fine_deduction_basis': input.fineDeductionBasis.dbValue,
      'fine_rate_paise_per_kg': breakdown.finePerKg.paisePerKg,
      'fine_rate_micro_inr_per_g': breakdown.finePerGram.microInrPerG,
      'rounding_mode': input.roundingMode.dbValue,
      'effective_at': effectiveIso,
      'fetched_at': now,
      'status': 'active',
      'replaces_rate_id': Validators.nullIfBlank(input.replacesRateId),
      'override_reason': Validators.nullIfBlank(input.overrideReason),
      'notes': Validators.nullIfBlank(input.notes),
      'created_at': now,
      'updated_at': now,
      'created_by': actorProfileId,
      'updated_by': actorProfileId,
      'sync_status': 'pending',
    };

    await _db.transaction((txn) async {
      // Mark previous active rate as superseded (never deletes or alters values)
      await txn.update(
        'silver_rates',
        {
          'status': 'superseded',
          'updated_at': now,
          'updated_by': actorProfileId,
          'sync_status': 'pending',
        },
        where: "business_id = ? AND status = 'active'",
        whereArgs: [businessId],
      );

      await txn.insert('silver_rates', payload);

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'silver_rates',
        entityId: rateId,
        operation: 'insert',
        payload: payload,
        uuid: _uuid,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: input.entryType == RateEntryType.correction
            ? 'silver_rate.corrected'
            : 'silver_rate.created',
        entityType: 'silver_rates',
        entityId: rateId,
        after: {
          'base_rate_paise_per_kg': breakdown.basePerKg.paisePerKg,
          'markup_pct_x10000': input.markupPctX10000,
          'selling_rate_paise_per_kg': breakdown.sellingPerKg.paisePerKg,
          'fine_rate_paise_per_kg': breakdown.finePerKg.paisePerKg,
          'source': source,
          'effective_at': effectiveIso,
        },
        reason: input.overrideReason,
      );
    });

    return SilverRateRecord.fromMap(payload);
  }
}
