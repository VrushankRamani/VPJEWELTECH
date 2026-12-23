import 'package:flutter/foundation.dart';

import '../../../shared/models/precision_values.dart';
import '../../products/domain/product_models.dart';

enum InvoiceType {
  gst('gst', 'GST Tax Invoice'),
  nonGst('non_gst', 'Non-GST Invoice');

  const InvoiceType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static InvoiceType fromDbValue(String? value) {
    return InvoiceType.values.firstWhere(
      (t) => t.dbValue == value,
      orElse: () => InvoiceType.nonGst,
    );
  }
}

enum TaxMode {
  none('none', 'No GST'),
  cgstSgst('cgst_sgst', 'CGST + SGST (Intra-State)'),
  igst('igst', 'IGST (Inter-State)');

  const TaxMode(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static TaxMode fromDbValue(String? value) {
    return TaxMode.values.firstWhere(
      (m) => m.dbValue == value,
      orElse: () => TaxMode.none,
    );
  }
}

enum InvoiceStatus {
  draft('draft', 'Draft'),
  finalized('finalized', 'Finalized'),
  partiallyPaid('partially_paid', 'Partially Paid'),
  paid('paid', 'Paid'),
  overdue('overdue', 'Overdue'),
  cancelled('cancelled', 'Cancelled');

  const InvoiceStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  bool get isFinal => this != InvoiceStatus.draft;
  bool get isOpenForPayment =>
      this == InvoiceStatus.finalized ||
      this == InvoiceStatus.partiallyPaid ||
      this == InvoiceStatus.overdue;

  static InvoiceStatus fromDbValue(String? value) {
    return InvoiceStatus.values.firstWhere(
      (s) => s.dbValue == value,
      orElse: () => InvoiceStatus.draft,
    );
  }
}

@immutable
final class OrderItemEligibility {
  const OrderItemEligibility({
    required this.orderItemId,
    required this.productId,
    required this.productName,
    required this.sku,
    required this.hsnCode,
    required this.orderedQty,
    required this.billedQty,
    required this.orderedWeightMg,
    required this.billedWeightMg,
    required this.packedQty,
    required this.touchX100,
    required this.pricingBasis,
    required this.lockedRateMicroInrPerG,
    required this.unitPricePaise,
    required this.defaultMakingChargeBasis,
    required this.defaultMakingChargePaise,
    required this.defaultWastagePctX10000,
    required this.defaultGstRatePctX10000,
  });

  final String orderItemId;
  final String productId;
  final String productName;
  final String sku;
  final String? hsnCode;
  final int orderedQty;
  final int billedQty;
  final int orderedWeightMg;
  final int billedWeightMg;
  final int packedQty;
  final int? touchX100;
  final ProductRateBasis pricingBasis;
  final int lockedRateMicroInrPerG;
  final int? unitPricePaise;
  final String defaultMakingChargeBasis;
  final int defaultMakingChargePaise;
  final int defaultWastagePctX10000;
  final int defaultGstRatePctX10000;

  int get remainingQty => orderedQty - billedQty;
  int get remainingWeightMg => orderedWeightMg - billedWeightMg;
  bool get hasRemaining => remainingQty > 0 || remainingWeightMg > 0;
}

@immutable
final class InvoiceItemRecord {
  const InvoiceItemRecord({
    required this.id,
    required this.invoiceId,
    this.orderItemId,
    required this.productId,
    required this.productName,
    required this.sku,
    this.hsnCode,
    this.description,
    required this.quantity,
    required this.grossWeightMg,
    this.touchX100,
    required this.fineWeightMg,
    required this.pricingBasis,
    required this.lockedBaseRatePaisePerKg,
    required this.markupPctX10000,
    required this.originalRateMicroInrPerG,
    required this.appliedRateMicroInrPerG,
    this.unitPricePaise,
    this.isManualPriceOverride = false,
    this.overrideReason,
    required this.silverValuePaise,
    required this.makingChargeBasis,
    required this.makingChargeRatePaise,
    required this.makingChargePaise,
    required this.wastagePctX10000,
    required this.wastageValuePaise,
    required this.discountPaise,
    required this.taxableValuePaise,
    required this.gstRatePctX10000,
    required this.cgstPaise,
    required this.sgstPaise,
    required this.igstPaise,
    required this.lineTotalPaise,
  });

  final String id;
  final String invoiceId;
  final String? orderItemId;
  final String productId;
  final String productName;
  final String sku;
  final String? hsnCode;
  final String? description;
  final int quantity;
  final int grossWeightMg;
  final int? touchX100;
  final int fineWeightMg;
  final ProductRateBasis pricingBasis;
  final int lockedBaseRatePaisePerKg;
  final int markupPctX10000;
  final int originalRateMicroInrPerG;
  final int appliedRateMicroInrPerG;
  final int? unitPricePaise;
  final bool isManualPriceOverride;
  final String? overrideReason;
  final int silverValuePaise;
  final String makingChargeBasis;
  final int makingChargeRatePaise;
  final int makingChargePaise;
  final int wastagePctX10000;
  final int wastageValuePaise;
  final int discountPaise;
  final int taxableValuePaise;
  final int gstRatePctX10000;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
  final int lineTotalPaise;

  MoneyPaise get lineTotal => MoneyPaise(lineTotalPaise);
  WeightMg get grossWeight => WeightMg(grossWeightMg);
  WeightMg get fineWeight => WeightMg(fineWeightMg);

  factory InvoiceItemRecord.fromMap(Map<String, Object?> map) {
    return InvoiceItemRecord(
      id: map['id']! as String,
      invoiceId: map['invoice_id']! as String,
      orderItemId: map['order_item_id'] as String?,
      productId: map['product_id']! as String,
      productName: map['product_name_snapshot']! as String,
      sku: map['sku_snapshot']! as String,
      hsnCode: map['hsn_code_snapshot'] as String?,
      description: map['description'] as String?,
      quantity: (map['quantity'] as int?) ?? 0,
      grossWeightMg: (map['gross_weight_mg'] as int?) ?? 0,
      touchX100: map['touch_x100'] as int?,
      fineWeightMg: (map['fine_weight_mg'] as int?) ?? 0,
      pricingBasis: ProductRateBasis.fromDbValue(
        map['pricing_basis'] as String?,
      ),
      lockedBaseRatePaisePerKg:
          (map['locked_base_rate_paise_per_kg'] as int?) ?? 0,
      markupPctX10000: (map['markup_pct_x10000'] as int?) ?? 0,
      originalRateMicroInrPerG:
          (map['original_rate_micro_inr_per_g'] as int?) ?? 0,
      appliedRateMicroInrPerG:
          (map['applied_rate_micro_inr_per_g'] as int?) ?? 0,
      unitPricePaise: map['unit_price_paise'] as int?,
      isManualPriceOverride:
          (map['is_manual_price_override'] as int? ?? 0) == 1,
      overrideReason: map['override_reason'] as String?,
      silverValuePaise: (map['silver_value_paise'] as int?) ?? 0,
      makingChargeBasis: map['making_charge_basis'] as String? ?? 'none',
      makingChargeRatePaise: (map['making_charge_rate_paise'] as int?) ?? 0,
      makingChargePaise: (map['making_charge_paise'] as int?) ?? 0,
      wastagePctX10000: (map['wastage_pct_x10000'] as int?) ?? 0,
      wastageValuePaise: (map['wastage_value_paise'] as int?) ?? 0,
      discountPaise: (map['discount_paise'] as int?) ?? 0,
      taxableValuePaise: (map['taxable_value_paise'] as int?) ?? 0,
      gstRatePctX10000: (map['gst_rate_pct_x10000'] as int?) ?? 0,
      cgstPaise: (map['cgst_paise'] as int?) ?? 0,
      sgstPaise: (map['sgst_paise'] as int?) ?? 0,
      igstPaise: (map['igst_paise'] as int?) ?? 0,
      lineTotalPaise: (map['line_total_paise'] as int?) ?? 0,
    );
  }
}

@immutable
final class InvoiceRecord {
  const InvoiceRecord({
    required this.id,
    required this.businessId,
    required this.invoiceNumber,
    this.orderId,
    this.orderNumberSnapshot,
    required this.customerId,
    required this.invoiceType,
    required this.status,
    required this.taxMode,
    this.placeOfSupply,
    required this.invoiceDate,
    required this.dueDate,
    required this.paymentTermsDays,
    required this.businessNameSnapshot,
    this.businessGstinSnapshot,
    this.businessAddressSnapshot,
    required this.customerNameSnapshot,
    this.customerGstinSnapshot,
    this.customerAddressSnapshot,
    this.customerStateSnapshot,
    required this.roundingMode,
    required this.invoiceTotalRounding,
    required this.totalQuantity,
    required this.totalGrossWeightMg,
    required this.totalFineWeightMg,
    required this.silverSubtotalPaise,
    required this.makingChargesTotalPaise,
    required this.wastageTotalPaise,
    required this.discountTotalPaise,
    required this.taxableTotalPaise,
    required this.cgstTotalPaise,
    required this.sgstTotalPaise,
    required this.igstTotalPaise,
    required this.taxTotalPaise,
    required this.roundOffPaise,
    required this.grandTotalPaise,
    required this.amountInWords,
    this.termsAndConditions,
    this.notes,
    this.documentSnapshotJson,
    this.finalizedAt,
    this.cancelledAt,
    this.cancellationReason,
    this.paidAmountPaise = 0,
    this.creditNoteAmountPaise = 0,
    this.items = const [],
    this.creditNotes = const [],
  });

  final String id;
  final String businessId;
  final String invoiceNumber;
  final String? orderId;
  final String? orderNumberSnapshot;
  final String customerId;
  final InvoiceType invoiceType;
  final InvoiceStatus status;
  final TaxMode taxMode;
  final String? placeOfSupply;
  final String invoiceDate;
  final String dueDate;
  final int paymentTermsDays;
  final String businessNameSnapshot;
  final String? businessGstinSnapshot;
  final String? businessAddressSnapshot;
  final String customerNameSnapshot;
  final String? customerGstinSnapshot;
  final String? customerAddressSnapshot;
  final String? customerStateSnapshot;
  final RoundingMode roundingMode;
  final String invoiceTotalRounding;
  final int totalQuantity;
  final int totalGrossWeightMg;
  final int totalFineWeightMg;
  final int silverSubtotalPaise;
  final int makingChargesTotalPaise;
  final int wastageTotalPaise;
  final int discountTotalPaise;
  final int taxableTotalPaise;
  final int cgstTotalPaise;
  final int sgstTotalPaise;
  final int igstTotalPaise;
  final int taxTotalPaise;
  final int roundOffPaise;
  final int grandTotalPaise;
  final String amountInWords;
  final String? termsAndConditions;
  final String? notes;
  final String? documentSnapshotJson;
  final String? finalizedAt;
  final String? cancelledAt;
  final String? cancellationReason;
  final int paidAmountPaise;
  final int creditNoteAmountPaise;
  final List<InvoiceItemRecord> items;
  final List<CreditNoteRecord> creditNotes;

  int get balanceDuePaise {
    if (status == InvoiceStatus.cancelled) return 0;
    final bal = grandTotalPaise - paidAmountPaise - creditNoteAmountPaise;
    return bal < 0 ? 0 : bal;
  }

  int get remainingCreditablePaise {
    if (status == InvoiceStatus.draft || status == InvoiceStatus.cancelled) {
      return 0;
    }
    final rem = grandTotalPaise - creditNoteAmountPaise;
    return rem < 0 ? 0 : rem;
  }

  MoneyPaise get grandTotal => MoneyPaise(grandTotalPaise);
  MoneyPaise get paidAmount => MoneyPaise(paidAmountPaise);
  MoneyPaise get balanceDue => MoneyPaise(balanceDuePaise);
  WeightMg get totalGrossWeight => WeightMg(totalGrossWeightMg);
  WeightMg get totalFineWeight => WeightMg(totalFineWeightMg);

  factory InvoiceRecord.fromMap(
    Map<String, Object?> map, {
    int paidAmountPaise = 0,
    int creditNoteAmountPaise = 0,
    List<InvoiceItemRecord> items = const [],
    List<CreditNoteRecord> creditNotes = const [],
  }) {
    return InvoiceRecord(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      invoiceNumber: map['invoice_number']! as String,
      orderId: map['order_id'] as String?,
      orderNumberSnapshot: map['order_number_snapshot'] as String?,
      customerId: map['customer_id']! as String,
      invoiceType: InvoiceType.fromDbValue(map['invoice_type'] as String?),
      status: InvoiceStatus.fromDbValue(map['status'] as String?),
      taxMode: TaxMode.fromDbValue(map['tax_mode'] as String?),
      placeOfSupply: map['place_of_supply'] as String?,
      invoiceDate: map['invoice_date']! as String,
      dueDate: map['due_date']! as String,
      paymentTermsDays: (map['payment_terms_days'] as int?) ?? 0,
      businessNameSnapshot: map['business_name_snapshot']! as String,
      businessGstinSnapshot: map['business_gstin_snapshot'] as String?,
      businessAddressSnapshot: map['business_address_snapshot'] as String?,
      customerNameSnapshot: map['customer_name_snapshot']! as String,
      customerGstinSnapshot: map['customer_gstin_snapshot'] as String?,
      customerAddressSnapshot: map['customer_address_snapshot'] as String?,
      customerStateSnapshot: map['customer_state_snapshot'] as String?,
      roundingMode: RoundingMode.fromDbValue(map['rounding_mode'] as String?),
      invoiceTotalRounding: map['invoice_total_rounding'] as String? ?? 'none',
      totalQuantity: (map['total_quantity'] as int?) ?? 0,
      totalGrossWeightMg: (map['total_gross_weight_mg'] as int?) ?? 0,
      totalFineWeightMg: (map['total_fine_weight_mg'] as int?) ?? 0,
      silverSubtotalPaise: (map['silver_subtotal_paise'] as int?) ?? 0,
      makingChargesTotalPaise: (map['making_charges_total_paise'] as int?) ?? 0,
      wastageTotalPaise: (map['wastage_total_paise'] as int?) ?? 0,
      discountTotalPaise: (map['discount_total_paise'] as int?) ?? 0,
      taxableTotalPaise: (map['taxable_total_paise'] as int?) ?? 0,
      cgstTotalPaise: (map['cgst_total_paise'] as int?) ?? 0,
      sgstTotalPaise: (map['sgst_total_paise'] as int?) ?? 0,
      igstTotalPaise: (map['igst_total_paise'] as int?) ?? 0,
      taxTotalPaise: (map['tax_total_paise'] as int?) ?? 0,
      roundOffPaise: (map['round_off_paise'] as int?) ?? 0,
      grandTotalPaise: (map['grand_total_paise'] as int?) ?? 0,
      amountInWords: map['amount_in_words'] as String? ?? '',
      termsAndConditions: map['terms_and_conditions'] as String?,
      notes: map['notes'] as String?,
      documentSnapshotJson: map['document_snapshot_json'] as String?,
      finalizedAt: map['finalized_at'] as String?,
      cancelledAt: map['cancelled_at'] as String?,
      cancellationReason: map['cancellation_reason'] as String?,
      paidAmountPaise: paidAmountPaise,
      creditNoteAmountPaise: creditNoteAmountPaise,
      items: items,
      creditNotes: creditNotes,
    );
  }
}

@immutable
final class CreditNoteItemRecord {
  const CreditNoteItemRecord({
    required this.id,
    this.invoiceItemId,
    this.productId,
    required this.description,
    required this.creditedQty,
    required this.creditedGrossWeightMg,
    required this.taxableAmountPaise,
    required this.gstRatePctX10000,
    required this.cgstPaise,
    required this.sgstPaise,
    required this.igstPaise,
    required this.lineTotalPaise,
  });

  final String id;
  final String? invoiceItemId;
  final String? productId;
  final String description;
  final int creditedQty;
  final int creditedGrossWeightMg;
  final int taxableAmountPaise;
  final int gstRatePctX10000;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
  final int lineTotalPaise;

  factory CreditNoteItemRecord.fromMap(Map<String, Object?> map) {
    return CreditNoteItemRecord(
      id: map['id']! as String,
      invoiceItemId: map['invoice_item_id'] as String?,
      productId: map['product_id'] as String?,
      description: map['description']! as String,
      creditedQty: (map['credited_qty'] as int?) ?? 0,
      creditedGrossWeightMg: (map['credited_gross_weight_mg'] as int?) ?? 0,
      taxableAmountPaise: (map['taxable_amount_paise'] as int?) ?? 0,
      gstRatePctX10000: (map['gst_rate_pct_x10000'] as int?) ?? 0,
      cgstPaise: (map['cgst_paise'] as int?) ?? 0,
      sgstPaise: (map['sgst_paise'] as int?) ?? 0,
      igstPaise: (map['igst_paise'] as int?) ?? 0,
      lineTotalPaise: (map['line_total_paise'] as int?) ?? 0,
    );
  }
}

@immutable
final class CreditNoteRecord {
  const CreditNoteRecord({
    required this.id,
    required this.businessId,
    required this.creditNoteNumber,
    required this.invoiceId,
    required this.customerId,
    required this.creditDate,
    required this.reason,
    required this.taxMode,
    required this.taxableTotalPaise,
    required this.cgstTotalPaise,
    required this.sgstTotalPaise,
    required this.igstTotalPaise,
    required this.taxTotalPaise,
    required this.totalAmountPaise,
    this.items = const [],
  });

  final String id;
  final String businessId;
  final String creditNoteNumber;
  final String invoiceId;
  final String customerId;
  final String creditDate;
  final String reason;
  final TaxMode taxMode;
  final int taxableTotalPaise;
  final int cgstTotalPaise;
  final int sgstTotalPaise;
  final int igstTotalPaise;
  final int taxTotalPaise;
  final int totalAmountPaise;
  final List<CreditNoteItemRecord> items;

  factory CreditNoteRecord.fromMap(
    Map<String, Object?> map, {
    List<CreditNoteItemRecord> items = const [],
  }) {
    return CreditNoteRecord(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      creditNoteNumber: map['credit_note_number']! as String,
      invoiceId: map['invoice_id']! as String,
      customerId: map['customer_id']! as String,
      creditDate: map['credit_date']! as String,
      reason: map['reason']! as String,
      taxMode: TaxMode.fromDbValue(map['tax_mode'] as String?),
      taxableTotalPaise: (map['taxable_total_paise'] as int?) ?? 0,
      cgstTotalPaise: (map['cgst_total_paise'] as int?) ?? 0,
      sgstTotalPaise: (map['sgst_total_paise'] as int?) ?? 0,
      igstTotalPaise: (map['igst_total_paise'] as int?) ?? 0,
      taxTotalPaise: (map['tax_total_paise'] as int?) ?? 0,
      totalAmountPaise: (map['total_amount_paise'] as int?) ?? 0,
      items: items,
    );
  }
}

@immutable
final class BillingDashboardSummary {
  const BillingDashboardSummary({
    required this.totalInvoices,
    required this.todayInvoices,
    required this.draftInvoices,
    required this.overdueInvoices,
    required this.totalInvoicedPaise,
    required this.totalCollectedPaise,
    required this.outstandingPaise,
  });

  final int totalInvoices;
  final int todayInvoices;
  final int draftInvoices;
  final int overdueInvoices;
  final int totalInvoicedPaise;
  final int totalCollectedPaise;
  final int outstandingPaise;
}

@immutable
final class CreateInvoiceLineInput {
  const CreateInvoiceLineInput({
    this.orderItemId,
    required this.productId,
    this.description,
    required this.quantity,
    required this.grossWeightMg,
    this.touchX100,
    required this.pricingBasis,
    this.unitPricePaise,
    this.overrideRateMicroInrPerG,
    this.overrideReason,
    this.makingChargeBasis = 'none',
    this.makingChargeRatePaise = 0,
    this.wastagePctX10000 = 0,
    this.discountPaise = 0,
    this.gstRatePctX10000 = 0,
  });

  final String? orderItemId;
  final String productId;
  final String? description;
  final int quantity;
  final int grossWeightMg;
  final int? touchX100;
  final ProductRateBasis pricingBasis;
  final int? unitPricePaise;
  final int? overrideRateMicroInrPerG;
  final String? overrideReason;
  final String makingChargeBasis;
  final int makingChargeRatePaise;
  final int wastagePctX10000;
  final int discountPaise;
  final int gstRatePctX10000;
}

@immutable
final class CreateInvoiceInput {
  const CreateInvoiceInput({
    required this.orderId,
    required this.invoiceType,
    required this.taxMode,
    this.placeOfSupply,
    required this.invoiceDate,
    required this.paymentTermsDays,
    this.termsAndConditions,
    this.notes,
    required this.lines,
  });

  final String orderId;
  final InvoiceType invoiceType;
  final TaxMode taxMode;
  final String? placeOfSupply;
  final DateTime invoiceDate;
  final int paymentTermsDays;
  final String? termsAndConditions;
  final String? notes;
  final List<CreateInvoiceLineInput> lines;
}

@immutable
final class CreateCreditNoteLineInput {
  const CreateCreditNoteLineInput({
    this.invoiceItemId,
    this.productId,
    required this.description,
    this.creditedQty = 0,
    this.creditedGrossWeightMg = 0,
    required this.taxableAmountPaise,
    this.gstRatePctX10000 = 0,
  });

  final String? invoiceItemId;
  final String? productId;
  final String description;
  final int creditedQty;
  final int creditedGrossWeightMg;
  final int taxableAmountPaise;
  final int gstRatePctX10000;
}

@immutable
final class CreateCreditNoteInput {
  const CreateCreditNoteInput({
    required this.invoiceId,
    required this.creditDate,
    required this.reason,
    required this.lines,
  });

  final String invoiceId;
  final DateTime creditDate;
  final String reason;
  final List<CreateCreditNoteLineInput> lines;
}
