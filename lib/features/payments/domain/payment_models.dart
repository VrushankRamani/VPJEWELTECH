import 'package:flutter/foundation.dart';

import '../../../shared/models/precision_values.dart';

enum PaymentMethod {
  cash('cash', 'Cash'),
  upi('upi', 'UPI'),
  bankTransfer('bank_transfer', 'Bank Transfer'),
  cheque('cheque', 'Cheque'),
  other('other', 'Other');

  const PaymentMethod(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static PaymentMethod fromDbValue(String? value) {
    return PaymentMethod.values.firstWhere(
      (m) => m.dbValue == value,
      orElse: () => PaymentMethod.cash,
    );
  }
}

enum PaymentStatus {
  posted('posted', 'Posted'),
  reversed('reversed', 'Reversed');

  const PaymentStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static PaymentStatus fromDbValue(String? value) {
    return PaymentStatus.values.firstWhere(
      (s) => s.dbValue == value,
      orElse: () => PaymentStatus.posted,
    );
  }
}

enum CustomerDueStatus {
  clear('Clear'),
  due('Due'),
  overdue('Overdue'),
  advance('Advance');

  const CustomerDueStatus(this.label);
  final String label;
}

@immutable
final class PaymentAllocationInput {
  const PaymentAllocationInput({
    required this.invoiceId,
    required this.amountPaise,
  });

  final String invoiceId;
  final int amountPaise;
}

@immutable
final class CreatePaymentInput {
  const CreatePaymentInput({
    required this.customerId,
    required this.paymentDate,
    required this.amountPaise,
    required this.method,
    this.referenceNumber,
    this.notes,
    this.allocations = const [],
  });

  final String customerId;
  final DateTime paymentDate;
  final int amountPaise;
  final PaymentMethod method;
  final String? referenceNumber;
  final String? notes;
  final List<PaymentAllocationInput> allocations;
}

@immutable
final class PaymentRecord {
  const PaymentRecord({
    required this.id,
    required this.businessId,
    required this.paymentNumber,
    required this.customerId,
    this.customerName = '',
    required this.paymentDate,
    required this.amountPaise,
    required this.allocatedAmountPaise,
    required this.method,
    this.referenceNumber,
    this.notes,
    required this.status,
    this.reversalReason,
  });

  final String id;
  final String businessId;
  final String paymentNumber;
  final String customerId;
  final String customerName;
  final String paymentDate;
  final int amountPaise;
  final int allocatedAmountPaise;
  final PaymentMethod method;
  final String? referenceNumber;
  final String? notes;
  final PaymentStatus status;
  final String? reversalReason;

  int get unallocatedPaise {
    if (status == PaymentStatus.reversed) return 0;
    final rem = amountPaise - allocatedAmountPaise;
    return rem < 0 ? 0 : rem;
  }

  MoneyPaise get amount => MoneyPaise(amountPaise);
  MoneyPaise get unallocated => MoneyPaise(unallocatedPaise);

  factory PaymentRecord.fromMap(Map<String, Object?> map) {
    return PaymentRecord(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      paymentNumber: map['payment_number']! as String,
      customerId: map['customer_id']! as String,
      customerName: map['customer_name'] as String? ?? '',
      paymentDate: map['payment_date']! as String,
      amountPaise: (map['amount_paise'] as int?) ?? 0,
      allocatedAmountPaise: (map['allocated_amount_paise'] as int?) ?? 0,
      method: PaymentMethod.fromDbValue(map['payment_method'] as String?),
      referenceNumber: map['reference_number'] as String?,
      notes: map['notes'] as String?,
      status: PaymentStatus.fromDbValue(map['status'] as String?),
      reversalReason: map['reversal_reason'] as String?,
    );
  }
}

@immutable
final class CustomerDueSummary {
  const CustomerDueSummary({
    required this.customerId,
    required this.customerName,
    required this.phone,
    required this.creditLimitPaise,
    required this.totalBilledPaise,
    required this.totalCollectedPaise,
    required this.outstandingPaise,
    required this.overduePaise,
    this.oldestUnpaidInvoiceNumber,
    this.oldestUnpaidDueDate,
    this.lastPaymentDate,
  });

  final String customerId;
  final String customerName;
  final String phone;
  final int? creditLimitPaise;
  final int totalBilledPaise;
  final int totalCollectedPaise;

  /// Exact closing balance from append-only `ledger_entries`:
  /// `opening + total_debits - total_credits` (no double subtraction of allocations!).
  final int outstandingPaise;
  final int overduePaise;
  final String? oldestUnpaidInvoiceNumber;
  final String? oldestUnpaidDueDate;
  final String? lastPaymentDate;

  CustomerDueStatus get dueStatus {
    if (outstandingPaise < 0) return CustomerDueStatus.advance;
    if (outstandingPaise == 0) return CustomerDueStatus.clear;
    if (overduePaise > 0) return CustomerDueStatus.overdue;
    return CustomerDueStatus.due;
  }

  MoneyPaise get outstanding => MoneyPaise(outstandingPaise);
  MoneyPaise get overdue => MoneyPaise(overduePaise);
}
