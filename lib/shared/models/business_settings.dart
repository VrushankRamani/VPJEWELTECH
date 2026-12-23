import 'business_enums.dart';
import 'sync_status.dart';

/// Synced per-business configuration.
///
/// `device_series_code` is intentionally **excluded** here and stored in
/// device-local `app_settings` so syncing settings between two devices never
/// overwrites another device's offline invoice numbering prefix (`BILL-08`).
class BusinessSettings {
  const BusinessSettings({
    required this.businessId,
    this.currencyCode = 'INR',
    this.defaultWeightUnit = WeightUnit.gram,
    this.enableGst = true,
    this.defaultGstBps = 300,
    this.gstMode = GstMode.configurable,
    this.invoicePrefix = 'INV',
    this.orderPrefix = 'ORD',
    this.batchPrefix = 'BAT',
    this.receiptPrefix = 'FSD',
    this.defaultMarkupBps = 0,
    this.defaultDeductionBps = 0,
    this.defaultMakingChargeMode = 'per_gram',
    this.defaultMakingChargePaise = 0,
    this.defaultWastageBps = 0,
    this.roundingPolicy = RoundingPolicy.halfUp,
    this.defaultPaymentTermsDays = 0,
    this.enableRawMaterialTracking = true,
    this.enableWipTracking = false,
    this.allowNegativeStockOverride = false,
    this.enableCustomerSpecificRates = false,
    this.billFooterTerms,
    this.staleRateThresholdMinutes = 1440,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String businessId;
  final String currencyCode;
  final WeightUnit defaultWeightUnit;
  final bool enableGst;
  final int defaultGstBps;
  final GstMode gstMode;
  final String invoicePrefix;
  final String orderPrefix;
  final String batchPrefix;
  final String receiptPrefix;
  final int defaultMarkupBps;
  final int defaultDeductionBps;
  final String defaultMakingChargeMode;
  final int defaultMakingChargePaise;
  final int defaultWastageBps;
  final RoundingPolicy roundingPolicy;
  final int defaultPaymentTermsDays;
  final bool enableRawMaterialTracking;
  final bool enableWipTracking;
  final bool allowNegativeStockOverride;
  final bool enableCustomerSpecificRates;
  final String? billFooterTerms;
  final int staleRateThresholdMinutes;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  BusinessSettings copyWith({
    WeightUnit? defaultWeightUnit,
    bool? enableGst,
    int? defaultGstBps,
    GstMode? gstMode,
    String? invoicePrefix,
    String? orderPrefix,
    String? batchPrefix,
    String? receiptPrefix,
    int? defaultMarkupBps,
    int? defaultDeductionBps,
    String? defaultMakingChargeMode,
    int? defaultMakingChargePaise,
    int? defaultWastageBps,
    RoundingPolicy? roundingPolicy,
    int? defaultPaymentTermsDays,
    bool? enableRawMaterialTracking,
    bool? enableWipTracking,
    bool? allowNegativeStockOverride,
    bool? enableCustomerSpecificRates,
    String? billFooterTerms,
    int? staleRateThresholdMinutes,
    String? updatedAt,
    String? updatedBy,
    SyncStatus? syncStatus,
    int? version,
  }) {
    return BusinessSettings(
      businessId: businessId,
      currencyCode: currencyCode,
      defaultWeightUnit: defaultWeightUnit ?? this.defaultWeightUnit,
      enableGst: enableGst ?? this.enableGst,
      defaultGstBps: defaultGstBps ?? this.defaultGstBps,
      gstMode: gstMode ?? this.gstMode,
      invoicePrefix: invoicePrefix ?? this.invoicePrefix,
      orderPrefix: orderPrefix ?? this.orderPrefix,
      batchPrefix: batchPrefix ?? this.batchPrefix,
      receiptPrefix: receiptPrefix ?? this.receiptPrefix,
      defaultMarkupBps: defaultMarkupBps ?? this.defaultMarkupBps,
      defaultDeductionBps: defaultDeductionBps ?? this.defaultDeductionBps,
      defaultMakingChargeMode:
          defaultMakingChargeMode ?? this.defaultMakingChargeMode,
      defaultMakingChargePaise:
          defaultMakingChargePaise ?? this.defaultMakingChargePaise,
      defaultWastageBps: defaultWastageBps ?? this.defaultWastageBps,
      roundingPolicy: roundingPolicy ?? this.roundingPolicy,
      defaultPaymentTermsDays:
          defaultPaymentTermsDays ?? this.defaultPaymentTermsDays,
      enableRawMaterialTracking:
          enableRawMaterialTracking ?? this.enableRawMaterialTracking,
      enableWipTracking: enableWipTracking ?? this.enableWipTracking,
      allowNegativeStockOverride:
          allowNegativeStockOverride ?? this.allowNegativeStockOverride,
      enableCustomerSpecificRates:
          enableCustomerSpecificRates ?? this.enableCustomerSpecificRates,
      billFooterTerms: billFooterTerms ?? this.billFooterTerms,
      staleRateThresholdMinutes:
          staleRateThresholdMinutes ?? this.staleRateThresholdMinutes,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      createdBy: createdBy,
      updatedBy: updatedBy ?? this.updatedBy,
      syncStatus: syncStatus ?? this.syncStatus,
      version: version ?? this.version,
    );
  }

  Map<String, Object?> toMap() => {
    'business_id': businessId,
    'currency_code': currencyCode,
    'default_weight_unit': defaultWeightUnit.dbValue,
    'enable_gst': enableGst ? 1 : 0,
    'default_gst_bps': defaultGstBps,
    'gst_mode': gstMode.dbValue,
    'invoice_prefix': invoicePrefix,
    'order_prefix': orderPrefix,
    'batch_prefix': batchPrefix,
    'receipt_prefix': receiptPrefix,
    'default_markup_bps': defaultMarkupBps,
    'default_deduction_bps': defaultDeductionBps,
    'default_making_charge_mode': defaultMakingChargeMode,
    'default_making_charge_paise': defaultMakingChargePaise,
    'default_wastage_bps': defaultWastageBps,
    'rounding_policy': roundingPolicy.dbValue,
    'default_payment_terms_days': defaultPaymentTermsDays,
    'enable_raw_material_tracking': enableRawMaterialTracking ? 1 : 0,
    'enable_wip_tracking': enableWipTracking ? 1 : 0,
    'allow_negative_stock_override': allowNegativeStockOverride ? 1 : 0,
    'enable_customer_specific_rates': enableCustomerSpecificRates ? 1 : 0,
    'bill_footer_terms': billFooterTerms,
    'stale_rate_threshold_minutes': staleRateThresholdMinutes,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory BusinessSettings.fromMap(
    Map<String, Object?> map,
  ) => BusinessSettings(
    businessId: map['business_id']! as String,
    currencyCode: map['currency_code'] as String? ?? 'INR',
    defaultWeightUnit: WeightUnit.fromDb(map['default_weight_unit'] as String?),
    enableGst: (map['enable_gst'] as int? ?? 1) == 1,
    defaultGstBps: map['default_gst_bps'] as int? ?? 300,
    gstMode: GstMode.fromDb(map['gst_mode'] as String?),
    invoicePrefix: map['invoice_prefix'] as String? ?? 'INV',
    orderPrefix: map['order_prefix'] as String? ?? 'ORD',
    batchPrefix: map['batch_prefix'] as String? ?? 'BAT',
    receiptPrefix: map['receipt_prefix'] as String? ?? 'FSD',
    defaultMarkupBps: map['default_markup_bps'] as int? ?? 0,
    defaultDeductionBps: map['default_deduction_bps'] as int? ?? 0,
    defaultMakingChargeMode:
        map['default_making_charge_mode'] as String? ?? 'per_gram',
    defaultMakingChargePaise: map['default_making_charge_paise'] as int? ?? 0,
    defaultWastageBps: map['default_wastage_bps'] as int? ?? 0,
    roundingPolicy: RoundingPolicy.fromDb(map['rounding_policy'] as String?),
    defaultPaymentTermsDays: map['default_payment_terms_days'] as int? ?? 0,
    enableRawMaterialTracking:
        (map['enable_raw_material_tracking'] as int? ?? 1) == 1,
    enableWipTracking: (map['enable_wip_tracking'] as int? ?? 0) == 1,
    allowNegativeStockOverride:
        (map['allow_negative_stock_override'] as int? ?? 0) == 1,
    enableCustomerSpecificRates:
        (map['enable_customer_specific_rates'] as int? ?? 0) == 1,
    billFooterTerms: map['bill_footer_terms'] as String?,
    staleRateThresholdMinutes:
        map['stale_rate_threshold_minutes'] as int? ?? 1440,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}
