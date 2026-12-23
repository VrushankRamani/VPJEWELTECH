import 'sync_status.dart';

/// Wholesale customer master record scoped to a single `business_id`.
///
/// Note on [openingBalancePaise]: signed integer minor currency units
/// (`+` = customer owes business, `-` = customer advance/credit). Phase 6 must
/// reconcile this field with `ledger_entries` without double-counting it.
class Customer {
  const Customer({
    required this.id,
    required this.businessId,
    this.customerCode,
    required this.businessName,
    this.contactPerson,
    this.phone,
    this.altPhone,
    this.email,
    this.gstin,
    this.billingAddress,
    this.shippingAddress,
    this.city,
    this.state,
    this.pinCode,
    this.openingBalancePaise = 0,
    this.creditLimitPaise,
    this.paymentTermsDays = 0,
    this.notes,
    this.isActive = true,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String? customerCode;
  final String businessName;
  final String? contactPerson;
  final String? phone;
  final String? altPhone;
  final String? email;
  final String? gstin;
  final String? billingAddress;

  /// Records only — no delivery/logistics tracking.
  final String? shippingAddress;
  final String? city;
  final String? state;
  final String? pinCode;

  /// Signed: positive = customer owes business, negative = customer advance.
  /// Phase 6 must reconcile against `ledger_entries` without double-counting.
  final int openingBalancePaise;
  final int? creditLimitPaise;
  final int paymentTermsDays;
  final String? notes;
  final bool isActive;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  Customer copyWith({
    String? customerCode,
    String? businessName,
    String? contactPerson,
    String? phone,
    String? altPhone,
    String? email,
    String? gstin,
    String? billingAddress,
    String? shippingAddress,
    String? city,
    String? state,
    String? pinCode,
    int? openingBalancePaise,
    int? creditLimitPaise,
    bool clearCreditLimit = false,
    int? paymentTermsDays,
    String? notes,
    bool? isActive,
    String? updatedAt,
    String? updatedBy,
    SyncStatus? syncStatus,
    int? version,
  }) {
    return Customer(
      id: id,
      businessId: businessId,
      customerCode: customerCode ?? this.customerCode,
      businessName: businessName ?? this.businessName,
      contactPerson: contactPerson ?? this.contactPerson,
      phone: phone ?? this.phone,
      altPhone: altPhone ?? this.altPhone,
      email: email ?? this.email,
      gstin: gstin ?? this.gstin,
      billingAddress: billingAddress ?? this.billingAddress,
      shippingAddress: shippingAddress ?? this.shippingAddress,
      city: city ?? this.city,
      state: state ?? this.state,
      pinCode: pinCode ?? this.pinCode,
      openingBalancePaise: openingBalancePaise ?? this.openingBalancePaise,
      creditLimitPaise: clearCreditLimit
          ? null
          : (creditLimitPaise ?? this.creditLimitPaise),
      paymentTermsDays: paymentTermsDays ?? this.paymentTermsDays,
      notes: notes ?? this.notes,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      createdBy: createdBy,
      updatedBy: updatedBy ?? this.updatedBy,
      syncStatus: syncStatus ?? this.syncStatus,
      version: version ?? this.version,
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'customer_code': customerCode,
    'business_name': businessName,
    'contact_person': contactPerson,
    'phone': phone,
    'alt_phone': altPhone,
    'email': email,
    'gstin': gstin,
    'billing_address': billingAddress,
    'shipping_address': shippingAddress,
    'city': city,
    'state': state,
    'pin_code': pinCode,
    'opening_balance_paise': openingBalancePaise,
    'credit_limit_paise': creditLimitPaise,
    'payment_terms_days': paymentTermsDays,
    'notes': notes,
    'is_active': isActive ? 1 : 0,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory Customer.fromMap(Map<String, Object?> map) => Customer(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    customerCode: map['customer_code'] as String?,
    businessName: map['business_name']! as String,
    contactPerson: map['contact_person'] as String?,
    phone: map['phone'] as String?,
    altPhone: map['alt_phone'] as String?,
    email: map['email'] as String?,
    gstin: map['gstin'] as String?,
    billingAddress: map['billing_address'] as String?,
    shippingAddress: map['shipping_address'] as String?,
    city: map['city'] as String?,
    state: map['state'] as String?,
    pinCode: map['pin_code'] as String?,
    openingBalancePaise: map['opening_balance_paise'] as int? ?? 0,
    creditLimitPaise: map['credit_limit_paise'] as int?,
    paymentTermsDays: map['payment_terms_days'] as int? ?? 0,
    notes: map['notes'] as String?,
    isActive: (map['is_active'] as int? ?? 1) == 1,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}
