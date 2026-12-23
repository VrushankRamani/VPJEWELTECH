import 'package:flutter/foundation.dart';

import '../../core/security/roles.dart';
import 'precision_values.dart';
import 'sync_status.dart';

enum DocumentType {
  invoice('invoice', 'INV'),
  order('order', 'ORD'),
  batch('batch', 'BAT'),
  fineReceipt('fine_receipt', 'FSR'),
  payment('payment', 'PAY'),
  returnDoc('return', 'RET'),
  creditNote('credit_note', 'CN');

  const DocumentType(this.dbValue, this.defaultPrefix);
  final String dbValue;
  final String defaultPrefix;

  static DocumentType fromDbValue(String value) {
    return DocumentType.values.firstWhere((t) => t.dbValue == value);
  }
}

enum DevicePlatform {
  windows('windows', 'Windows'),
  android('android', 'Android'),
  other('other', 'Other');

  const DevicePlatform(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static DevicePlatform fromDbValue(String value) {
    return DevicePlatform.values.firstWhere(
      (p) => p.dbValue == value,
      orElse: () => DevicePlatform.other,
    );
  }
}

enum FineDeductionBasis {
  none('none', 'No Deduction'),
  fineWeight('fine_weight', 'Fine Weight'),
  rate('rate', 'Rate'),
  finalValue('final_value', 'Final Value');

  const FineDeductionBasis(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static FineDeductionBasis fromDbValue(String? value) {
    return FineDeductionBasis.values.firstWhere(
      (b) => b.dbValue == value,
      orElse: () => FineDeductionBasis.none,
    );
  }
}

enum FineValuationMode {
  formula('formula', 'Formula Based'),
  directAgreed('direct_agreed', 'Direct Agreed Value'),
  metalOnly('metal_only', 'Metal Weight Only');

  const FineValuationMode(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static FineValuationMode fromDbValue(String? value) {
    return FineValuationMode.values.firstWhere(
      (m) => m.dbValue == value,
      orElse: () => FineValuationMode.formula,
    );
  }
}

enum MakingChargeMethod {
  none('none', 'None'),
  perGram('per_gram', 'Per Gram'),
  perKg('per_kg', 'Per Kilogram'),
  perPiece('per_piece', 'Per Piece'),
  flat('flat', 'Flat Amount');

  const MakingChargeMethod(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static MakingChargeMethod fromDbValue(String? value) {
    return MakingChargeMethod.values.firstWhere(
      (m) => m.dbValue == value,
      orElse: () => MakingChargeMethod.perGram,
    );
  }
}

enum WastageMethod {
  none('none', 'None'),
  percentage('percentage', 'Percentage (%)'),
  weightBased('weight_based', 'Weight Based');

  const WastageMethod(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static WastageMethod fromDbValue(String? value) {
    return WastageMethod.values.firstWhere(
      (m) => m.dbValue == value,
      orElse: () => WastageMethod.none,
    );
  }
}

@immutable
final class UserProfile {
  const UserProfile({
    required this.id,
    required this.fullName,
    this.authUserId,
    this.email,
    this.phone,
    this.isLocalOnly = true,
    required this.createdAt,
    required this.updatedAt,
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String? authUserId;
  final String fullName;
  final String? email;
  final String? phone;
  final bool isLocalOnly;
  final String createdAt;
  final String updatedAt;
  final SyncStatus syncStatus;

  factory UserProfile.fromMap(Map<String, Object?> map) {
    return UserProfile(
      id: map['id']! as String,
      authUserId: map['auth_user_id'] as String?,
      fullName: map['full_name']! as String,
      email: map['email'] as String?,
      phone: map['phone'] as String?,
      isLocalOnly: (map['is_local_only'] as int? ?? 1) == 1,
      createdAt: map['created_at']! as String,
      updatedAt: map['updated_at']! as String,
      syncStatus: SyncStatus.fromDbValue(map['sync_status'] as String?),
    );
  }
}

@immutable
final class Business {
  const Business({
    required this.id,
    required this.name,
    this.legalName,
    this.address,
    this.city,
    this.state,
    this.pinCode,
    this.phone,
    this.alternatePhone,
    this.email,
    this.gstin,
    this.logoPath,
    this.isActive = true,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.rowVersion = 1,
    this.syncStatus = SyncStatus.pending,
    this.isDeleted = false,
  });

  final String id;
  final String name;
  final String? legalName;
  final String? address;
  final String? city;
  final String? state;
  final String? pinCode;
  final String? phone;
  final String? alternatePhone;
  final String? email;
  final String? gstin;
  final String? logoPath;
  final bool isActive;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final int rowVersion;
  final SyncStatus syncStatus;
  final bool isDeleted;

  factory Business.fromMap(Map<String, Object?> map) {
    return Business(
      id: map['id']! as String,
      name: map['name']! as String,
      legalName: map['legal_name'] as String?,
      address: map['address'] as String?,
      city: map['city'] as String?,
      state: map['state'] as String?,
      pinCode: map['pin_code'] as String?,
      phone: map['phone'] as String?,
      alternatePhone: map['alternate_phone'] as String?,
      email: map['email'] as String?,
      gstin: map['gstin'] as String?,
      logoPath: map['logo_path'] as String?,
      isActive: (map['is_active'] as int? ?? 1) == 1,
      createdAt: map['created_at']! as String,
      updatedAt: map['updated_at']! as String,
      createdBy: map['created_by'] as String?,
      updatedBy: map['updated_by'] as String?,
      rowVersion: map['row_version'] as int? ?? 1,
      syncStatus: SyncStatus.fromDbValue(map['sync_status'] as String?),
      isDeleted: (map['is_deleted'] as int? ?? 0) == 1,
    );
  }
}

@immutable
final class BusinessSettings {
  const BusinessSettings({
    required this.id,
    required this.businessId,
    this.currencyCode = 'INR',
    this.defaultWeightUnit = 'g',
    this.gstEnabled = false,
    this.defaultGstRatePctX10000 = 0,
    this.invoicePrefix = 'INV',
    this.invoiceFooterTerms,
    this.defaultSilverMarkupPctX10000 = 0,
    this.defaultFineDeductionPctX10000 = 0,
    this.defaultFineDeductionBasis = FineDeductionBasis.none,
    this.defaultFineValuationMode = FineValuationMode.formula,
    this.defaultMakingChargeMethod = 'per_gram',
    this.defaultMakingChargePaise = 0,
    this.defaultWastageMethod = 'none',
    this.defaultWastagePctX10000 = 0,
    this.roundingMode = RoundingMode.halfUp,
    this.invoiceTotalRounding = 'none',
    this.invoiceNumberIncludeFy = true,
    this.manualRateFallbackEnabled = true,
    this.defaultPaymentTermsDays = 0,
    this.defaultCreditLimitPaise,
    this.rawMaterialTrackingEnabled = true,
    this.wipTrackingEnabled = false,
    this.customerSpecificPricingEnabled = false,
    this.allowNegativeStockOverride = false,
    this.staleRateThresholdHours = 12,
    this.autoBackupEnabled = true,
    this.autoBackupFrequencyDays = 1,
    this.backupRetentionCount = 7,
    required this.createdAt,
    required this.updatedAt,
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String businessId;
  final String currencyCode;
  final String defaultWeightUnit;
  final bool gstEnabled;
  final int defaultGstRatePctX10000;
  final String invoicePrefix;
  final String? invoiceFooterTerms;
  final int defaultSilverMarkupPctX10000;
  final int defaultFineDeductionPctX10000;
  final FineDeductionBasis defaultFineDeductionBasis;
  final FineValuationMode defaultFineValuationMode;
  final String defaultMakingChargeMethod;
  final int defaultMakingChargePaise;
  final String defaultWastageMethod;
  final int defaultWastagePctX10000;
  final RoundingMode roundingMode;
  final String invoiceTotalRounding;
  final bool invoiceNumberIncludeFy;
  final bool manualRateFallbackEnabled;
  final int defaultPaymentTermsDays;
  final int? defaultCreditLimitPaise;
  final bool rawMaterialTrackingEnabled;
  final bool wipTrackingEnabled;
  final bool customerSpecificPricingEnabled;
  final bool allowNegativeStockOverride;
  final int staleRateThresholdHours;
  final bool autoBackupEnabled;
  final int autoBackupFrequencyDays;
  final int backupRetentionCount;
  final String createdAt;
  final String updatedAt;
  final SyncStatus syncStatus;

  factory BusinessSettings.fromMap(Map<String, Object?> map) {
    return BusinessSettings(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      currencyCode: map['currency_code'] as String? ?? 'INR',
      defaultWeightUnit: map['default_weight_unit'] as String? ?? 'g',
      gstEnabled: (map['gst_enabled'] as int? ?? 0) == 1,
      defaultGstRatePctX10000: map['default_gst_rate_pct_x10000'] as int? ?? 0,
      invoicePrefix: map['invoice_prefix'] as String? ?? 'INV',
      invoiceFooterTerms: map['invoice_footer_terms'] as String?,
      defaultSilverMarkupPctX10000:
          map['default_silver_markup_pct_x10000'] as int? ?? 0,
      defaultFineDeductionPctX10000:
          map['default_fine_deduction_pct_x10000'] as int? ?? 0,
      defaultFineDeductionBasis: FineDeductionBasis.fromDbValue(
        map['default_fine_deduction_basis'] as String?,
      ),
      defaultFineValuationMode: FineValuationMode.fromDbValue(
        map['default_fine_valuation_mode'] as String?,
      ),
      defaultMakingChargeMethod:
          map['default_making_charge_method'] as String? ?? 'per_gram',
      defaultMakingChargePaise: map['default_making_charge_paise'] as int? ?? 0,
      defaultWastageMethod: map['default_wastage_method'] as String? ?? 'none',
      defaultWastagePctX10000: map['default_wastage_pct_x10000'] as int? ?? 0,
      roundingMode: RoundingMode.fromDbValue(map['rounding_mode'] as String?),
      invoiceTotalRounding: map['invoice_total_rounding'] as String? ?? 'none',
      invoiceNumberIncludeFy:
          (map['invoice_number_include_fy'] as int? ?? 1) == 1,
      manualRateFallbackEnabled:
          (map['manual_rate_fallback_enabled'] as int? ?? 1) == 1,
      defaultPaymentTermsDays: map['default_payment_terms_days'] as int? ?? 0,
      defaultCreditLimitPaise: map['default_credit_limit_paise'] as int?,
      rawMaterialTrackingEnabled:
          (map['raw_material_tracking_enabled'] as int? ?? 1) == 1,
      wipTrackingEnabled: (map['wip_tracking_enabled'] as int? ?? 0) == 1,
      customerSpecificPricingEnabled:
          (map['customer_specific_pricing_enabled'] as int? ?? 0) == 1,
      allowNegativeStockOverride:
          (map['allow_negative_stock_override'] as int? ?? 0) == 1,
      staleRateThresholdHours: map['stale_rate_threshold_hours'] as int? ?? 12,
      autoBackupEnabled: (map['auto_backup_enabled'] as int? ?? 1) == 1,
      autoBackupFrequencyDays: map['auto_backup_frequency_days'] as int? ?? 1,
      backupRetentionCount: map['backup_retention_count'] as int? ?? 7,
      createdAt: map['created_at']! as String,
      updatedAt: map['updated_at']! as String,
      syncStatus: SyncStatus.fromDbValue(map['sync_status'] as String?),
    );
  }
}

@immutable
final class RegisteredDevice {
  const RegisteredDevice({
    required this.id,
    required this.businessId,
    required this.deviceUuid,
    required this.deviceCode,
    required this.deviceName,
    required this.platform,
    this.isActive = true,
    required this.createdAt,
    required this.updatedAt,
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String businessId;
  final String deviceUuid;
  final String deviceCode;
  final String deviceName;
  final DevicePlatform platform;
  final bool isActive;
  final String createdAt;
  final String updatedAt;
  final SyncStatus syncStatus;

  factory RegisteredDevice.fromMap(Map<String, Object?> map) {
    return RegisteredDevice(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      deviceUuid: map['device_uuid']! as String,
      deviceCode: map['device_code']! as String,
      deviceName: map['device_name']! as String,
      platform: DevicePlatform.fromDbValue(map['platform']! as String),
      isActive: (map['is_active'] as int? ?? 1) == 1,
      createdAt: map['created_at']! as String,
      updatedAt: map['updated_at']! as String,
      syncStatus: SyncStatus.fromDbValue(map['sync_status'] as String?),
    );
  }
}

@immutable
final class ActiveBusinessSummary {
  const ActiveBusinessSummary({
    required this.business,
    required this.profile,
    required this.role,
    required this.settings,
    this.device,
  });

  final Business business;
  final UserProfile profile;
  final BusinessRole role;
  final BusinessSettings settings;
  final RegisteredDevice? device;
}

@immutable
final class CreateBusinessInput {
  const CreateBusinessInput({
    required this.businessName,
    required this.ownerName,
    required this.deviceCode,
    required this.deviceName,
    required this.platform,
    this.city,
    this.state,
    this.phone,
    this.gstin,
    this.invoicePrefix = 'INV',
    this.gstEnabled = false,
    this.defaultSilverMarkupPctX10000 = 0,
  });

  final String businessName;
  final String ownerName;
  final String deviceCode;
  final String deviceName;
  final DevicePlatform platform;
  final String? city;
  final String? state;
  final String? phone;
  final String? gstin;
  final String invoicePrefix;
  final bool gstEnabled;
  final int defaultSilverMarkupPctX10000;
}

@immutable
final class UpdateBusinessSettingsInput {
  const UpdateBusinessSettingsInput({
    required this.businessName,
    required this.ownerName,
    this.phone,
    this.email,
    this.address,
    this.city,
    this.state,
    this.pinCode,
    this.gstin,
    this.logoPath,
    required this.invoicePrefix,
    this.invoiceFooterTerms,
    required this.defaultPaymentTermsDays,
    required this.invoiceNumberIncludeFy,
    required this.gstEnabled,
    required this.defaultGstRatePctX10000,
    required this.defaultWeightUnit,
    required this.defaultSilverMarkupPctX10000,
    required this.roundingMode,
    required this.invoiceTotalRounding,
    required this.manualRateFallbackEnabled,
    required this.defaultFineDeductionPctX10000,
    required this.defaultFineDeductionBasis,
    required this.defaultFineValuationMode,
    required this.defaultMakingChargeMethod,
    required this.defaultMakingChargePaise,
    required this.defaultWastageMethod,
    required this.defaultWastagePctX10000,
    required this.staleRateThresholdHours,
    this.defaultCreditLimitPaise,
    required this.customerSpecificPricingEnabled,
  });

  final String businessName;
  final String ownerName;
  final String? phone;
  final String? email;
  final String? address;
  final String? city;
  final String? state;
  final String? pinCode;
  final String? gstin;
  final String? logoPath;
  final String invoicePrefix;
  final String? invoiceFooterTerms;
  final int defaultPaymentTermsDays;
  final bool invoiceNumberIncludeFy;
  final bool gstEnabled;
  final int defaultGstRatePctX10000;
  final String defaultWeightUnit;
  final int defaultSilverMarkupPctX10000;
  final RoundingMode roundingMode;
  final String invoiceTotalRounding;
  final bool manualRateFallbackEnabled;
  final int defaultFineDeductionPctX10000;
  final FineDeductionBasis defaultFineDeductionBasis;
  final FineValuationMode defaultFineValuationMode;
  final String defaultMakingChargeMethod;
  final int defaultMakingChargePaise;
  final String defaultWastageMethod;
  final int defaultWastagePctX10000;
  final int staleRateThresholdHours;
  final int? defaultCreditLimitPaise;
  final bool customerSpecificPricingEnabled;
}

@immutable
final class AuditLogEntry {
  const AuditLogEntry({
    required this.id,
    required this.businessId,
    this.actorProfileId,
    this.deviceId,
    required this.action,
    required this.entityType,
    required this.entityId,
    this.beforeJson,
    this.afterJson,
    this.reason,
    required this.createdAt,
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String businessId;
  final String? actorProfileId;
  final String? deviceId;
  final String action;
  final String entityType;
  final String entityId;
  final String? beforeJson;
  final String? afterJson;
  final String? reason;
  final String createdAt;
  final SyncStatus syncStatus;

  factory AuditLogEntry.fromMap(Map<String, Object?> map) {
    return AuditLogEntry(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      actorProfileId: map['actor_profile_id'] as String?,
      deviceId: map['device_id'] as String?,
      action: map['action']! as String,
      entityType: map['entity_type']! as String,
      entityId: map['entity_id']! as String,
      beforeJson: map['before_json'] as String?,
      afterJson: map['after_json'] as String?,
      reason: map['reason'] as String?,
      createdAt: map['created_at']! as String,
      syncStatus: SyncStatus.fromDbValue(map['sync_status'] as String?),
    );
  }
}
