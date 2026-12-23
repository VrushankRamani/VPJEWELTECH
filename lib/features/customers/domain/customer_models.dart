import 'package:flutter/foundation.dart';

import '../../../shared/models/precision_values.dart';
import '../../../shared/models/sync_status.dart';

enum OpeningBalanceType {
  zero('zero', 'Zero Balance'),
  receivable('receivable', 'Receivable (Customer owes us)'),
  advance('advance', 'Advance (We owe customer)');

  const OpeningBalanceType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  /// Converts a positive magnitude [MoneyPaise] into a signed opening balance:
  /// positive = receivable due, negative = advance received, 0 = zero.
  MoneyPaise toSignedPaise(MoneyPaise magnitude) {
    final absPaise = magnitude.paise.abs();
    switch (this) {
      case OpeningBalanceType.zero:
        return MoneyPaise.zero;
      case OpeningBalanceType.receivable:
        return MoneyPaise(absPaise);
      case OpeningBalanceType.advance:
        return MoneyPaise(-absPaise);
    }
  }

  static OpeningBalanceType fromSignedPaise(int signedPaise) {
    if (signedPaise > 0) return OpeningBalanceType.receivable;
    if (signedPaise < 0) return OpeningBalanceType.advance;
    return OpeningBalanceType.zero;
  }
}

enum CustomerStatusFilter {
  active('Active'),
  inactive('Inactive'),
  all('All');

  const CustomerStatusFilter(this.label);
  final String label;
}

enum CustomerSortOption {
  nameAsc('Name (A–Z)'),
  nameDesc('Name (Z–A)'),
  balanceHigh('Highest Balance'),
  balanceLow('Lowest Balance');

  const CustomerSortOption(this.label);
  final String label;
}

@immutable
final class Customer {
  const Customer({
    required this.id,
    required this.businessId,
    this.customerCode,
    required this.name,
    this.contactPerson,
    required this.phone,
    required this.phoneNormalized,
    this.alternatePhone,
    this.email,
    this.gstin,
    this.gstinNormalized,
    this.billingAddress,
    this.shippingAddress,
    this.city,
    this.state,
    this.pinCode,
    this.openingBalancePaise = 0,
    this.outstandingPaise = 0,
    this.creditLimitPaise,
    this.paymentTermsDays,
    this.notes,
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
  final String businessId;
  final String? customerCode;
  final String name;
  final String? contactPerson;
  final String phone;
  final String phoneNormalized;
  final String? alternatePhone;
  final String? email;
  final String? gstin;
  final String? gstinNormalized;
  final String? billingAddress;
  final String? shippingAddress;
  final String? city;
  final String? state;
  final String? pinCode;
  final int openingBalancePaise;

  /// Derived strictly from append-only `ledger_entries` (`SUM(debit - credit)`).
  final int outstandingPaise;
  final int? creditLimitPaise;
  final int? paymentTermsDays;
  final String? notes;
  final bool isActive;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final int rowVersion;
  final SyncStatus syncStatus;
  final bool isDeleted;

  MoneyPaise get openingBalance => MoneyPaise(openingBalancePaise);
  MoneyPaise get outstandingBalance => MoneyPaise(outstandingPaise);
  MoneyPaise? get creditLimit =>
      creditLimitPaise == null ? null : MoneyPaise(creditLimitPaise!);

  factory Customer.fromMap(
    Map<String, Object?> map, {
    int outstandingPaise = 0,
  }) {
    return Customer(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      customerCode: map['customer_code'] as String?,
      name: map['name']! as String,
      contactPerson: map['contact_person'] as String?,
      phone: map['phone']! as String,
      phoneNormalized: map['phone_normalized']! as String,
      alternatePhone: map['alternate_phone'] as String?,
      email: map['email'] as String?,
      gstin: map['gstin'] as String?,
      gstinNormalized: map['gstin_normalized'] as String?,
      billingAddress: map['billing_address'] as String?,
      shippingAddress: map['shipping_address'] as String?,
      city: map['city'] as String?,
      state: map['state'] as String?,
      pinCode: map['pin_code'] as String?,
      openingBalancePaise: map['opening_balance_paise'] as int? ?? 0,
      outstandingPaise: outstandingPaise,
      creditLimitPaise: map['credit_limit_paise'] as int?,
      paymentTermsDays: map['payment_terms_days'] as int?,
      notes: map['notes'] as String?,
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
final class CustomerInput {
  const CustomerInput({
    required this.name,
    required this.phone,
    this.contactPerson,
    this.alternatePhone,
    this.email,
    this.gstin,
    this.billingAddress,
    this.shippingAddress,
    this.city,
    this.state,
    this.pinCode,
    this.openingBalancePaise = 0,
    this.creditLimitPaise,
    this.paymentTermsDays,
    this.notes,
    this.isActive = true,
  });

  final String name;
  final String phone;
  final String? contactPerson;
  final String? alternatePhone;
  final String? email;
  final String? gstin;
  final String? billingAddress;
  final String? shippingAddress;
  final String? city;
  final String? state;
  final String? pinCode;
  final int openingBalancePaise;
  final int? creditLimitPaise;
  final int? paymentTermsDays;
  final String? notes;
  final bool isActive;
}

@immutable
final class DuplicateCustomerMatch {
  const DuplicateCustomerMatch({
    required this.customer,
    required this.matchedPhone,
    required this.matchedGstin,
  });

  final Customer customer;
  final bool matchedPhone;
  final bool matchedGstin;
}

@immutable
final class CustomerLedgerEntry {
  const CustomerLedgerEntry({
    required this.id,
    required this.businessId,
    required this.customerId,
    required this.entryDate,
    required this.entryType,
    required this.debitPaise,
    required this.creditPaise,
    required this.sourceType,
    this.sourceId,
    this.reversalOfId,
    this.description,
    required this.createdAt,
  });

  final String id;
  final String businessId;
  final String customerId;
  final String entryDate;
  final String entryType;
  final int debitPaise;
  final int creditPaise;
  final String sourceType;
  final String? sourceId;
  final String? reversalOfId;
  final String? description;
  final String createdAt;

  MoneyPaise get debit => MoneyPaise(debitPaise);
  MoneyPaise get credit => MoneyPaise(creditPaise);

  factory CustomerLedgerEntry.fromMap(Map<String, Object?> map) {
    return CustomerLedgerEntry(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      customerId: map['customer_id']! as String,
      entryDate: map['entry_date']! as String,
      entryType: map['entry_type']! as String,
      debitPaise: map['debit_paise'] as int? ?? 0,
      creditPaise: map['credit_paise'] as int? ?? 0,
      sourceType: map['source_type']! as String,
      sourceId: map['source_id'] as String?,
      reversalOfId: map['reversal_of_id'] as String?,
      description: map['description'] as String?,
      createdAt: map['created_at']! as String,
    );
  }
}
