import 'sync_status.dart';

enum RateSourceType {
  manual('manual', 'Manual Entry'),
  provider('provider', 'External Provider');

  const RateSourceType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static RateSourceType fromDb(String? raw) =>
      raw == 'provider' ? RateSourceType.provider : RateSourceType.manual;
}

enum RateEntryStatus {
  active('active', 'Active'),
  superseded('superseded', 'Superseded'),
  invalid('invalid', 'Invalid');

  const RateEntryStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static RateEntryStatus fromDb(String? raw) => RateEntryStatus.values
      .firstWhere((s) => s.dbValue == raw, orElse: () => active);
}

enum RateRuleScope {
  defaultRule('default', 'Business Default'),
  category('category', 'Category'),
  product('product', 'Product'),
  customer('customer', 'Customer'),
  customerProduct('customer_product', 'Customer + Product');

  const RateRuleScope(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static RateRuleScope fromDb(String? raw) => RateRuleScope.values.firstWhere(
    (s) => s.dbValue == raw,
    orElse: () => RateRuleScope.defaultRule,
  );
}

enum RateLockStatus {
  available('available', 'Available'),
  partiallyUsed('partially_used', 'Partially Used'),
  fullyUsed('fully_used', 'Fully Used'),
  cancelled('cancelled', 'Cancelled');

  const RateLockStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static RateLockStatus fromDb(String? raw) => RateLockStatus.values.firstWhere(
    (s) => s.dbValue == raw,
    orElse: () => RateLockStatus.available,
  );
}

/// Abstract provider interface for future licensed silver market-rate feeds.
///
/// Do NOT scrape websites or call unverified/paid endpoints.
abstract class SilverRateProvider {
  String get providerName;
  Future<SilverRateQuote?> fetchLatestRate({String purityBenchmark = '999'});
}

class SilverRateQuote {
  const SilverRateQuote({
    required this.sourceName,
    required this.purityBenchmark,
    required this.baseRatePaisePerKg,
    required this.fetchedAt,
  });

  final String sourceName;
  final String purityBenchmark;
  final int baseRatePaisePerKg;
  final DateTime fetchedAt;
}

class SilverRate {
  const SilverRate({
    required this.id,
    required this.businessId,
    required this.sourceType,
    required this.sourceName,
    this.purityBenchmark = '999',
    this.unit = 'kg',
    required this.baseRatePaisePerKg,
    required this.baseRateE4PerG,
    this.markupBpsApplied = 0,
    required this.effectiveSellingE4PerG,
    required this.fetchedAt,
    required this.effectiveDate,
    this.status = RateEntryStatus.active,
    this.overrideReason,
    this.createdBy,
    required this.createdAt,
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String businessId;
  final RateSourceType sourceType;
  final String sourceName;
  final String purityBenchmark;
  final String unit;
  final int baseRatePaisePerKg;
  final int baseRateE4PerG;
  final int markupBpsApplied;
  final int effectiveSellingE4PerG;
  final String fetchedAt;
  final String effectiveDate;
  final RateEntryStatus status;
  final String? overrideReason;
  final String? createdBy;
  final String createdAt;
  final SyncStatus syncStatus;

  bool isStale({required int thresholdMinutes, DateTime? nowUtc}) {
    final fetched = DateTime.tryParse(fetchedAt);
    if (fetched == null) return true;
    final ref = nowUtc ?? DateTime.now().toUtc();
    return ref.difference(fetched.toUtc()).inMinutes >= thresholdMinutes;
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'source_type': sourceType.dbValue,
    'source_name': sourceName,
    'purity_benchmark': purityBenchmark,
    'unit': unit,
    'base_rate_paise_per_kg': baseRatePaisePerKg,
    'base_rate_e4_per_g': baseRateE4PerG,
    'markup_bps_applied': markupBpsApplied,
    'effective_selling_e4_per_g': effectiveSellingE4PerG,
    'fetched_at': fetchedAt,
    'effective_date': effectiveDate,
    'status': status.dbValue,
    'override_reason': overrideReason,
    'created_by': createdBy,
    'created_at': createdAt,
    'sync_status': syncStatus.dbValue,
  };

  factory SilverRate.fromMap(Map<String, Object?> map) => SilverRate(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    sourceType: RateSourceType.fromDb(map['source_type'] as String?),
    sourceName: map['source_name']! as String,
    purityBenchmark: map['purity_benchmark'] as String? ?? '999',
    unit: map['unit'] as String? ?? 'kg',
    baseRatePaisePerKg: map['base_rate_paise_per_kg'] as int? ?? 0,
    baseRateE4PerG: map['base_rate_e4_per_g'] as int? ?? 0,
    markupBpsApplied: map['markup_bps_applied'] as int? ?? 0,
    effectiveSellingE4PerG: map['effective_selling_e4_per_g'] as int? ?? 0,
    fetchedAt: map['fetched_at']! as String,
    effectiveDate: map['effective_date']! as String,
    status: RateEntryStatus.fromDb(map['status'] as String?),
    overrideReason: map['override_reason'] as String?,
    createdBy: map['created_by'] as String?,
    createdAt: map['created_at']! as String,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
  );
}

class RateRule {
  const RateRule({
    required this.id,
    required this.businessId,
    required this.scopeType,
    this.scopeId,
    required this.markupBps,
    required this.effectiveFrom,
    this.effectiveTo,
    this.isActive = true,
    this.notes,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final RateRuleScope scopeType;
  final String? scopeId;
  final int markupBps;
  final String effectiveFrom;
  final String? effectiveTo;
  final bool isActive;
  final String? notes;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'scope_type': scopeType.dbValue,
    'scope_id': scopeId,
    'markup_bps': markupBps,
    'effective_from': effectiveFrom,
    'effective_to': effectiveTo,
    'is_active': isActive ? 1 : 0,
    'notes': notes,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory RateRule.fromMap(Map<String, Object?> map) => RateRule(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    scopeType: RateRuleScope.fromDb(map['scope_type'] as String?),
    scopeId: map['scope_id'] as String?,
    markupBps: map['markup_bps'] as int? ?? 0,
    effectiveFrom: map['effective_from']! as String,
    effectiveTo: map['effective_to'] as String?,
    isActive: (map['is_active'] as int? ?? 1) == 1,
    notes: map['notes'] as String?,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}

class RateLock {
  const RateLock({
    required this.id,
    required this.businessId,
    required this.customerId,
    this.customerName,
    required this.lockNumber,
    this.metal = 'silver',
    this.purityBasis = '999',
    required this.lockedRatePaisePerKg,
    required this.lockedRateE4PerG,
    this.rateSourceRef,
    required this.lockedAt,
    this.totalWeightMg,
    this.totalValuePaise,
    this.usedWeightMg = 0,
    this.usedValuePaise = 0,
    this.adjustmentBps = 0,
    this.status = RateLockStatus.available,
    this.cancellationReason,
    this.notes,
    this.createdBy,
    required this.createdAt,
    required this.updatedAt,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String customerId;
  final String? customerName;
  final String lockNumber;
  final String metal;
  final String purityBasis;
  final int lockedRatePaisePerKg;
  final int lockedRateE4PerG;
  final String? rateSourceRef;
  final String lockedAt;
  final int? totalWeightMg;
  final int? totalValuePaise;

  /// Dynamically derived from fine_silver_allocations/uses (not mutated on lock).
  final int usedWeightMg;
  final int usedValuePaise;
  final int adjustmentBps;
  final RateLockStatus status;
  final String? cancellationReason;
  final String? notes;
  final String? createdBy;
  final String createdAt;
  final String updatedAt;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  int? get remainingWeightMg => totalWeightMg == null
      ? null
      : (totalWeightMg! - usedWeightMg).clamp(0, totalWeightMg!);

  int? get remainingValuePaise => totalValuePaise == null
      ? null
      : (totalValuePaise! - usedValuePaise).clamp(0, totalValuePaise!);

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'customer_id': customerId,
    'lock_number': lockNumber,
    'metal': metal,
    'purity_basis': purityBasis,
    'locked_rate_paise_per_kg': lockedRatePaisePerKg,
    'locked_rate_e4_per_g': lockedRateE4PerG,
    'rate_source_ref': rateSourceRef,
    'locked_at': lockedAt,
    'total_weight_mg': totalWeightMg,
    'total_value_paise': totalValuePaise,
    'adjustment_bps': adjustmentBps,
    'status': status.dbValue,
    'cancellation_reason': cancellationReason,
    'notes': notes,
    'created_by': createdBy,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory RateLock.fromMap(
    Map<String, Object?> map, {
    String? customerName,
    int usedWeightMg = 0,
    int usedValuePaise = 0,
  }) => RateLock(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    customerId: map['customer_id']! as String,
    customerName: customerName ?? (map['customer_name'] as String?),
    lockNumber: map['lock_number']! as String,
    metal: map['metal'] as String? ?? 'silver',
    purityBasis: map['purity_basis'] as String? ?? '999',
    lockedRatePaisePerKg: map['locked_rate_paise_per_kg'] as int? ?? 0,
    lockedRateE4PerG: map['locked_rate_e4_per_g'] as int? ?? 0,
    rateSourceRef: map['rate_source_ref'] as String?,
    lockedAt: map['locked_at']! as String,
    totalWeightMg: map['total_weight_mg'] as int?,
    totalValuePaise: map['total_value_paise'] as int?,
    usedWeightMg: usedWeightMg,
    usedValuePaise: usedValuePaise,
    adjustmentBps: map['adjustment_bps'] as int? ?? 0,
    status: RateLockStatus.fromDb(map['status'] as String?),
    cancellationReason: map['cancellation_reason'] as String?,
    notes: map['notes'] as String?,
    createdBy: map['created_by'] as String?,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}
