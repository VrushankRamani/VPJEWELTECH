import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/repositories/sqlite_audit_repository.dart';
import '../../../core/security/roles.dart';
import '../../../core/sync/sync_outbox_helper.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../../../shared/repositories/business_repository.dart';

final class SqliteBusinessRepository implements BusinessRepository {
  SqliteBusinessRepository(this._db, this._appSettings, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final AppSettingsRepository _appSettings;
  final Uuid _uuid;

  static final RegExp _deviceCodePattern = RegExp(r'^[A-Z0-9_-]{1,12}$');

  @override
  Future<List<Business>> listBusinesses() async {
    final rows = await _db.query(
      'businesses',
      where: 'is_deleted = 0 AND is_active = 1',
      orderBy: 'created_at ASC',
    );
    return rows.map(Business.fromMap).toList();
  }

  @override
  Future<ActiveBusinessSummary?> loadActiveBusiness() async {
    final activeBusinessId = await _appSettings.getValue(
      AppSettingsRepository.keyActiveBusinessId,
    );
    if (activeBusinessId == null || activeBusinessId.isEmpty) {
      final businesses = await listBusinesses();
      if (businesses.isEmpty) return null;
      return _loadSummaryForBusiness(businesses.first.id);
    }
    return _loadSummaryForBusiness(activeBusinessId);
  }

  @override
  Future<ActiveBusinessSummary> createLocalBusinessWithOwner(
    CreateBusinessInput input,
  ) async {
    final businessName = input.businessName.trim();
    final ownerName = input.ownerName.trim();
    final deviceCode = input.deviceCode.trim().toUpperCase();
    final deviceName = input.deviceName.trim();
    final invoicePrefix = input.invoicePrefix.trim().toUpperCase();

    if (businessName.isEmpty) {
      throw ArgumentError('Business name is required.');
    }
    if (ownerName.isEmpty) {
      throw ArgumentError('Owner name is required.');
    }
    if (!_deviceCodePattern.hasMatch(deviceCode)) {
      throw ArgumentError(
        'Device code must be 1–12 characters (A–Z, 0–9, _ or -).',
      );
    }
    if (deviceName.isEmpty) {
      throw ArgumentError('Device name is required.');
    }
    if (invoicePrefix.isEmpty) {
      throw ArgumentError('Invoice prefix is required.');
    }

    final deviceUuid = await _appSettings.getOrCreateDeviceId();
    final existingProfileId = await _appSettings.getValue(
      AppSettingsRepository.keyActiveProfileId,
    );

    late final String createdBusinessId;

    await _db.transaction((txn) async {
      final now = DateTime.now().toUtc().toIso8601String();
      String profileId;

      if (existingProfileId != null && existingProfileId.isNotEmpty) {
        final existingRows = await txn.query(
          'profiles',
          where: 'id = ?',
          whereArgs: [existingProfileId],
          limit: 1,
        );
        if (existingRows.isNotEmpty) {
          profileId = existingProfileId;
        } else {
          profileId = await _insertLocalProfile(txn, ownerName, now);
        }
      } else {
        profileId = await _insertLocalProfile(txn, ownerName, now);
      }

      final businessId = _uuid.v4();
      createdBusinessId = businessId;

      final businessPayload = <String, Object?>{
        'id': businessId,
        'name': businessName,
        'city': _nullIfBlank(input.city),
        'state': _nullIfBlank(input.state),
        'phone': _nullIfBlank(input.phone),
        'gstin': _nullIfBlank(input.gstin)?.toUpperCase(),
        'is_active': 1,
        'created_at': now,
        'updated_at': now,
        'created_by': profileId,
        'updated_by': profileId,
        'row_version': 1,
        'sync_status': 'pending',
        'is_deleted': 0,
      };
      await txn.insert('businesses', businessPayload);

      final memberId = _uuid.v4();
      final memberPayload = <String, Object?>{
        'id': memberId,
        'business_id': businessId,
        'profile_id': profileId,
        'role': BusinessRole.owner.dbValue,
        'is_active': 1,
        'created_at': now,
        'updated_at': now,
        'created_by': profileId,
        'updated_by': profileId,
        'row_version': 1,
        'sync_status': 'pending',
        'is_deleted': 0,
      };
      await txn.insert('business_members', memberPayload);

      final settingsId = _uuid.v4();
      final settingsPayload = <String, Object?>{
        'id': settingsId,
        'business_id': businessId,
        'currency_code': 'INR',
        'default_weight_unit': 'g',
        'gst_enabled': input.gstEnabled ? 1 : 0,
        'default_gst_rate_pct_x10000': 0,
        'invoice_prefix': invoicePrefix,
        'default_silver_markup_pct_x10000': input.defaultSilverMarkupPctX10000,
        'default_fine_deduction_pct_x10000': 0,
        'default_making_charge_method': 'per_gram',
        'default_wastage_method': 'none',
        'rounding_mode': 'half_up',
        'invoice_total_rounding': 'none',
        'default_payment_terms_days': 0,
        'raw_material_tracking_enabled': 1,
        'wip_tracking_enabled': 0,
        'customer_specific_pricing_enabled': 0,
        'allow_negative_stock_override': 0,
        'stale_rate_threshold_hours': 12,
        'auto_backup_enabled': 1,
        'auto_backup_frequency_days': 1,
        'backup_retention_count': 7,
        'created_at': now,
        'updated_at': now,
        'created_by': profileId,
        'updated_by': profileId,
        'row_version': 1,
        'sync_status': 'pending',
      };
      await txn.insert('business_settings', settingsPayload);

      final deviceRowId = _uuid.v4();
      final devicePayload = <String, Object?>{
        'id': deviceRowId,
        'business_id': businessId,
        'device_uuid': deviceUuid,
        'device_code': deviceCode,
        'device_name': deviceName,
        'platform': input.platform.dbValue,
        'is_active': 1,
        'created_at': now,
        'updated_at': now,
        'created_by': profileId,
        'updated_by': profileId,
        'sync_status': 'pending',
      };
      await txn.insert('registered_devices', devicePayload);

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'businesses',
        entityId: businessId,
        operation: 'insert',
        payload: businessPayload,
        uuid: _uuid,
      );
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'business_members',
        entityId: memberId,
        operation: 'insert',
        payload: memberPayload,
        uuid: _uuid,
      );
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'business_settings',
        entityId: settingsId,
        operation: 'insert',
        payload: settingsPayload,
        uuid: _uuid,
      );
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'registered_devices',
        entityId: deviceRowId,
        operation: 'insert',
        payload: devicePayload,
        uuid: _uuid,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: profileId,
        deviceId: deviceUuid,
        action: 'business.created',
        entityType: 'businesses',
        entityId: businessId,
        after: {
          'name': businessName,
          'owner': ownerName,
          'device_code': deviceCode,
          'gst_enabled': input.gstEnabled,
        },
      );

      await txn.insert('app_settings', {
        'key': AppSettingsRepository.keyActiveBusinessId,
        'value': businessId,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('app_settings', {
        'key': AppSettingsRepository.keyActiveProfileId,
        'value': profileId,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });

    final summary = await _loadSummaryForBusiness(createdBusinessId);
    if (summary == null) {
      throw StateError('Created business could not be reloaded.');
    }
    return summary;
  }

  Future<String> _insertLocalProfile(
    DatabaseExecutor txn,
    String ownerName,
    String now,
  ) async {
    final profileId = _uuid.v4();
    await txn.insert('profiles', {
      'id': profileId,
      'full_name': ownerName,
      'is_local_only': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'pending',
    });
    return profileId;
  }

  @override
  Future<ActiveBusinessSummary> switchActiveBusiness(String businessId) async {
    final summary = await _loadSummaryForBusiness(businessId);
    if (summary == null) {
      throw ArgumentError('Business not found or inactive: $businessId');
    }
    await _appSettings.setValue(
      AppSettingsRepository.keyActiveBusinessId,
      businessId,
    );
    await _appSettings.setValue(
      AppSettingsRepository.keyActiveProfileId,
      summary.profile.id,
    );
    return summary;
  }

  @override
  Future<ActiveBusinessSummary> updateBusinessAndSettings({
    required String businessId,
    required String profileId,
    required UpdateBusinessSettingsInput input,
    String? deviceId,
  }) async {
    final businessName = input.businessName.trim();
    final ownerName = input.ownerName.trim();
    final invoicePrefix = input.invoicePrefix.trim().toUpperCase();

    if (businessName.isEmpty) {
      throw ArgumentError('Business name is required.');
    }
    if (ownerName.isEmpty) {
      throw ArgumentError('Owner name is required.');
    }
    if (!RegExp(r'^[A-Z0-9_-]{1,12}$').hasMatch(invoicePrefix)) {
      throw ArgumentError(
        'Invoice prefix must be 1–12 characters (A–Z, 0–9, _ or -).',
      );
    }
    final phoneErr = Validators.validatePhone(input.phone, required: false);
    if (phoneErr != null) {
      throw ArgumentError(phoneErr);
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
    if (input.defaultSilverMarkupPctX10000 < 0 ||
        input.defaultSilverMarkupPctX10000 > PercentageX10000.hundredPct) {
      throw ArgumentError('Silver markup must be between 0% and 100%.');
    }
    if (input.defaultFineDeductionPctX10000 < 0 ||
        input.defaultFineDeductionPctX10000 > PercentageX10000.hundredPct) {
      throw ArgumentError('Fine silver deduction must be between 0% and 100%.');
    }
    if (input.defaultGstRatePctX10000 < 0 ||
        input.defaultGstRatePctX10000 > PercentageX10000.hundredPct) {
      throw ArgumentError('Default GST rate must be between 0% and 100%.');
    }
    if (input.defaultWastagePctX10000 < 0 ||
        input.defaultWastagePctX10000 > PercentageX10000.hundredPct) {
      throw ArgumentError('Default wastage must be between 0% and 100%.');
    }
    if (input.defaultPaymentTermsDays < 0) {
      throw ArgumentError('Default payment terms cannot be negative.');
    }
    if (input.defaultMakingChargePaise < 0) {
      throw ArgumentError('Default making charge cannot be negative.');
    }
    if (input.defaultCreditLimitPaise != null &&
        input.defaultCreditLimitPaise! < 0) {
      throw ArgumentError('Default credit limit cannot be negative.');
    }
    if (input.staleRateThresholdHours <= 0) {
      throw ArgumentError('Stale rate threshold must be at least 1 hour.');
    }
    if (input.defaultWeightUnit != 'g' && input.defaultWeightUnit != 'kg') {
      throw ArgumentError('Weight unit must be g or kg.');
    }
    if (input.invoiceTotalRounding != 'none' &&
        input.invoiceTotalRounding != 'nearest_rupee') {
      throw ArgumentError('Invalid invoice rounding mode.');
    }

    final now = DateTime.now().toUtc().toIso8601String();
    final normGstin = Validators.normalizeGstin(input.gstin);

    await _db.transaction((txn) async {
      final bRows = await txn.query(
        'businesses',
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [businessId],
        limit: 1,
      );
      if (bRows.isEmpty) {
        throw ArgumentError('Business not found.');
      }
      final prevBusiness = bRows.first;

      final sRows = await txn.query(
        'business_settings',
        where: 'business_id = ?',
        whereArgs: [businessId],
        limit: 1,
      );
      if (sRows.isEmpty) {
        throw StateError('Business settings row missing.');
      }
      final prevSettings = sRows.first;

      final pRows = await txn.query(
        'profiles',
        where: 'id = ?',
        whereArgs: [profileId],
        limit: 1,
      );
      if (pRows.isEmpty) {
        throw ArgumentError('Owner profile not found.');
      }
      final prevProfile = pRows.first;

      final nextBusinessVersion =
          (prevBusiness['row_version'] as int? ?? 1) + 1;
      final businessUpdates = <String, Object?>{
        'name': businessName,
        'phone': _nullIfBlank(input.phone),
        'email': _nullIfBlank(input.email),
        'address': _nullIfBlank(input.address),
        'city': _nullIfBlank(input.city),
        'state': _nullIfBlank(input.state),
        'pin_code': _nullIfBlank(input.pinCode),
        'gstin': normGstin,
        'logo_path': _nullIfBlank(input.logoPath),
        'updated_at': now,
        'updated_by': profileId,
        'row_version': nextBusinessVersion,
        'sync_status': 'pending',
      };
      await txn.update(
        'businesses',
        businessUpdates,
        where: 'id = ?',
        whereArgs: [businessId],
      );

      final profileUpdates = <String, Object?>{
        'full_name': ownerName,
        'updated_at': now,
        'sync_status': 'pending',
      };
      await txn.update(
        'profiles',
        profileUpdates,
        where: 'id = ?',
        whereArgs: [profileId],
      );

      final nextSettingsVersion =
          (prevSettings['row_version'] as int? ?? 1) + 1;
      final settingsUpdates = <String, Object?>{
        'default_weight_unit': input.defaultWeightUnit,
        'gst_enabled': input.gstEnabled ? 1 : 0,
        'default_gst_rate_pct_x10000': input.defaultGstRatePctX10000,
        'invoice_prefix': invoicePrefix,
        'invoice_footer_terms': _nullIfBlank(input.invoiceFooterTerms),
        'invoice_number_include_fy': input.invoiceNumberIncludeFy ? 1 : 0,
        'default_payment_terms_days': input.defaultPaymentTermsDays,
        'default_credit_limit_paise': input.defaultCreditLimitPaise,
        'default_silver_markup_pct_x10000': input.defaultSilverMarkupPctX10000,
        'rounding_mode': input.roundingMode.dbValue,
        'invoice_total_rounding': input.invoiceTotalRounding,
        'manual_rate_fallback_enabled': input.manualRateFallbackEnabled ? 1 : 0,
        'default_fine_deduction_pct_x10000':
            input.defaultFineDeductionPctX10000,
        'default_fine_deduction_basis': input.defaultFineDeductionBasis.dbValue,
        'default_fine_valuation_mode': input.defaultFineValuationMode.dbValue,
        'default_making_charge_method': input.defaultMakingChargeMethod,
        'default_making_charge_paise': input.defaultMakingChargePaise,
        'default_wastage_method': input.defaultWastageMethod,
        'default_wastage_pct_x10000': input.defaultWastagePctX10000,
        'stale_rate_threshold_hours': input.staleRateThresholdHours,
        'customer_specific_pricing_enabled':
            input.customerSpecificPricingEnabled ? 1 : 0,
        'updated_at': now,
        'updated_by': profileId,
        'row_version': nextSettingsVersion,
        'sync_status': 'pending',
      };
      await txn.update(
        'business_settings',
        settingsUpdates,
        where: 'business_id = ?',
        whereArgs: [businessId],
      );

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'businesses',
        entityId: businessId,
        operation: 'update',
        payload: {'id': businessId, ...businessUpdates},
        uuid: _uuid,
      );
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'profiles',
        entityId: profileId,
        operation: 'update',
        payload: {'id': profileId, ...profileUpdates},
        uuid: _uuid,
      );
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'business_settings',
        entityId: prevSettings['id']! as String,
        operation: 'update',
        payload: {
          'id': prevSettings['id'],
          'business_id': businessId,
          ...settingsUpdates,
        },
        uuid: _uuid,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: profileId,
        deviceId: deviceId,
        action: 'business.settings_updated',
        entityType: 'business_settings',
        entityId: prevSettings['id']! as String,
        before: {
          'business_name': prevBusiness['name'],
          'owner_name': prevProfile['full_name'],
          'invoice_prefix': prevSettings['invoice_prefix'],
          'markup_pct_x10000': prevSettings['default_silver_markup_pct_x10000'],
          'fine_deduction_pct_x10000':
              prevSettings['default_fine_deduction_pct_x10000'],
          'fine_deduction_basis': prevSettings['default_fine_deduction_basis'],
          'rounding_mode': prevSettings['rounding_mode'],
          'gst_enabled': prevSettings['gst_enabled'],
        },
        after: {
          'business_name': businessName,
          'owner_name': ownerName,
          'invoice_prefix': invoicePrefix,
          'markup_pct_x10000': input.defaultSilverMarkupPctX10000,
          'fine_deduction_pct_x10000': input.defaultFineDeductionPctX10000,
          'fine_deduction_basis': input.defaultFineDeductionBasis.dbValue,
          'rounding_mode': input.roundingMode.dbValue,
          'gst_enabled': input.gstEnabled ? 1 : 0,
        },
      );
    });

    final updated = await _loadSummaryForBusiness(businessId);
    if (updated == null) {
      throw StateError('Updated business settings could not be reloaded.');
    }
    return updated;
  }

  @override
  Future<BusinessSettings?> getSettings(String businessId) async {
    final rows = await _db.query(
      'business_settings',
      where: 'business_id = ?',
      whereArgs: [businessId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return BusinessSettings.fromMap(rows.first);
  }

  @override
  Future<RegisteredDevice?> getCurrentDevice(String businessId) async {
    final deviceUuid = await _appSettings.getValue(
      AppSettingsRepository.keyDeviceId,
    );
    if (deviceUuid != null && deviceUuid.isNotEmpty) {
      final rows = await _db.query(
        'registered_devices',
        where: 'business_id = ? AND device_uuid = ? AND is_active = 1',
        whereArgs: [businessId, deviceUuid],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        return RegisteredDevice.fromMap(rows.first);
      }
    }
    final fallback = await _db.query(
      'registered_devices',
      where: 'business_id = ? AND is_active = 1',
      whereArgs: [businessId],
      orderBy: 'created_at ASC',
      limit: 1,
    );
    if (fallback.isEmpty) return null;
    return RegisteredDevice.fromMap(fallback.first);
  }

  @override
  Future<int> countPendingOutbox(String businessId) async {
    final rows = await _db.rawQuery(
      "SELECT COUNT(*) AS cnt FROM sync_outbox WHERE business_id = ? AND status IN ('pending', 'failed', 'conflict')",
      [businessId],
    );
    return (rows.first['cnt'] as int?) ?? 0;
  }

  Future<ActiveBusinessSummary?> _loadSummaryForBusiness(
    String businessId,
  ) async {
    final bRows = await _db.query(
      'businesses',
      where: 'id = ? AND is_deleted = 0 AND is_active = 1',
      whereArgs: [businessId],
      limit: 1,
    );
    if (bRows.isEmpty) return null;
    final business = Business.fromMap(bRows.first);

    final settings = await getSettings(businessId);
    if (settings == null) return null;

    final memberRows = await _db.query(
      'business_members',
      where: 'business_id = ? AND is_active = 1 AND is_deleted = 0',
      whereArgs: [businessId],
      orderBy: 'created_at ASC',
      limit: 1,
    );
    if (memberRows.isEmpty) return null;

    final member = memberRows.first;
    final profileId = member['profile_id']! as String;
    final role = BusinessRole.fromDbValue(member['role']! as String);

    final pRows = await _db.query(
      'profiles',
      where: 'id = ?',
      whereArgs: [profileId],
      limit: 1,
    );
    if (pRows.isEmpty) return null;
    final profile = UserProfile.fromMap(pRows.first);

    final device = await getCurrentDevice(businessId);

    return ActiveBusinessSummary(
      business: business,
      profile: profile,
      role: role,
      settings: settings,
      device: device,
    );
  }

  String? _nullIfBlank(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}
