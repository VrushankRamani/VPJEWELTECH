import 'sync_status.dart';

enum PaymentMethod {
  cash('cash', 'Cash'),
  bankTransfer('bank_transfer', 'Bank Transfer'),
  upi('upi', 'UPI'),
  cheque('cheque', 'Cheque'),
  other('other', 'Other'),
  metalSettlement('metal_settlement', 'Metal Settlement (Fine Silver)');

  const PaymentMethod(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static PaymentMethod fromDb(String? raw) => PaymentMethod.values.firstWhere(
    (m) => m.dbValue == raw,
    orElse: () => PaymentMethod.cash,
  );
}

enum PaymentStatus {
  posted('posted', 'Posted'),
  reversed('reversed', 'Reversed');

  const PaymentStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static PaymentStatus fromDb(String? raw) =>
      raw == 'reversed' ? PaymentStatus.reversed : PaymentStatus.posted;
}

enum LedgerEntryType {
  openingBalance('opening_balance', 'Opening Balance'),
  invoiceDebit('invoice_debit', 'Invoice Debit'),
  paymentCredit('payment_credit', 'Payment Received'),
  creditNote('credit_note', 'Credit Note'),
  debitNote('debit_note', 'Debit Note'),
  adjustment('adjustment', 'Adjustment'),
  reversal('reversal', 'Reversal');

  const LedgerEntryType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static LedgerEntryType fromDb(String? raw) => LedgerEntryType.values
      .firstWhere((t) => t.dbValue == raw, orElse: () => adjustment);
}

enum DueStatus {
  clear('clear', 'Clear'),
  due('due', 'Due'),
  overdue('overdue', 'Overdue'),
  advance('advance', 'Advance');

  const DueStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;
}

class PaymentAllocation {
  const PaymentAllocation({
    required this.id,
    required this.businessId,
    required this.paymentId,
    required this.invoiceId,
    this.invoiceNumber,
    required this.allocatedPaise,
    required this.allocatedAt,
  });

  final String id;
  final String businessId;
  final String paymentId;
  final String invoiceId;
  final String? invoiceNumber;
  final int allocatedPaise;
  final String allocatedAt;

  factory PaymentAllocation.fromMap(Map<String, Object?> map) =>
      PaymentAllocation(
        id: map['id']! as String,
        businessId: map['business_id']! as String,
        paymentId: map['payment_id']! as String,
        invoiceId: map['invoice_id']! as String,
        invoiceNumber: map['invoice_number'] as String?,
        allocatedPaise: map['allocated_paise'] as int? ?? 0,
        allocatedAt: map['allocated_at']! as String,
      );
}

class Payment {
  const Payment({
    required this.id,
    required this.businessId,
    required this.customerId,
    this.customerName,
    required this.paymentNumber,
    required this.paymentDate,
    required this.amountPaise,
    required this.method,
    this.referenceNo,
    this.notes,
    this.status = PaymentStatus.posted,
    this.reversalOfId,
    this.reversalReason,
    this.allocations = const [],
    required this.idempotencyKey,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String customerId;
  final String? customerName;
  final String paymentNumber;
  final String paymentDate;
  final int amountPaise;
  final PaymentMethod method;
  final String? referenceNo;
  final String? notes;
  final PaymentStatus status;
  final String? reversalOfId;
  final String? reversalReason;
  final List<PaymentAllocation> allocations;
  final String idempotencyKey;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  int get allocatedTotalPaise =>
      allocations.fold<int>(0, (sum, a) => sum + a.allocatedPaise);

  int get unallocatedAdvancePaise => status == PaymentStatus.reversed
      ? 0
      : (amountPaise - allocatedTotalPaise).clamp(0, amountPaise);

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'customer_id': customerId,
    'payment_number': paymentNumber,
    'payment_date': paymentDate,
    'amount_paise': amountPaise,
    'method': method.dbValue,
    'reference_no': referenceNo,
    'notes': notes,
    'status': status.dbValue,
    'reversal_of_id': reversalOfId,
    'reversal_reason': reversalReason,
    'idempotency_key': idempotencyKey,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory Payment.fromMap(
    Map<String, Object?> map, {
    List<PaymentAllocation> allocations = const [],
  }) => Payment(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    customerId: map['customer_id']! as String,
    customerName: map['customer_name'] as String?,
    paymentNumber: map['payment_number']! as String,
    paymentDate: map['payment_date']! as String,
    amountPaise: map['amount_paise'] as int? ?? 0,
    method: PaymentMethod.fromDb(map['method'] as String?),
    referenceNo: map['reference_no'] as String?,
    notes: map['notes'] as String?,
    status: PaymentStatus.fromDb(map['status'] as String?),
    reversalOfId: map['reversal_of_id'] as String?,
    reversalReason: map['reversal_reason'] as String?,
    allocations: allocations,
    idempotencyKey: map['idempotency_key']! as String,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}

class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.businessId,
    required this.customerId,
    required this.entryDate,
    required this.entryType,
    this.debitPaise = 0,
    this.creditPaise = 0,
    this.runningBalancePaise = 0,
    this.sourceType,
    this.sourceId,
    required this.description,
    this.reversalOfId,
    required this.idempotencyKey,
    this.createdBy,
    required this.createdAt,
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String businessId;
  final String customerId;
  final String entryDate;
  final LedgerEntryType entryType;
  final int debitPaise;
  final int creditPaise;
  final int runningBalancePaise;
  final String? sourceType;
  final String? sourceId;
  final String description;
  final String? reversalOfId;
  final String idempotencyKey;
  final String? createdBy;
  final String createdAt;
  final SyncStatus syncStatus;

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'customer_id': customerId,
    'entry_date': entryDate,
    'entry_type': entryType.dbValue,
    'debit_paise': debitPaise,
    'credit_paise': creditPaise,
    'source_type': sourceType,
    'source_id': sourceId,
    'description': description,
    'reversal_of_id': reversalOfId,
    'idempotency_key': idempotencyKey,
    'created_by': createdBy,
    'created_at': createdAt,
    'sync_status': syncStatus.dbValue,
  };

  factory LedgerEntry.fromMap(
    Map<String, Object?> map, {
    int runningBalancePaise = 0,
  }) => LedgerEntry(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    customerId: map['customer_id']! as String,
    entryDate: map['entry_date']! as String,
    entryType: LedgerEntryType.fromDb(map['entry_type'] as String?),
    debitPaise: map['debit_paise'] as int? ?? 0,
    creditPaise: map['credit_paise'] as int? ?? 0,
    runningBalancePaise: runningBalancePaise,
    sourceType: map['source_type'] as String?,
    sourceId: map['source_id'] as String?,
    description: map['description']! as String,
    reversalOfId: map['reversal_of_id'] as String?,
    idempotencyKey: map['idempotency_key']! as String,
    createdBy: map['created_by'] as String?,
    createdAt: map['created_at']! as String,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
  );
}

class InvoicePaymentSummary {
  const InvoicePaymentSummary({
    required this.invoiceTotalPaise,
    required this.amountPaidPaise,
    required this.creditNotesAppliedPaise,
  });

  final int invoiceTotalPaise;
  final int amountPaidPaise;
  final int creditNotesAppliedPaise;

  int get balanceDuePaise =>
      (invoiceTotalPaise - amountPaidPaise - creditNotesAppliedPaise).clamp(
        0,
        invoiceTotalPaise,
      );
}

class CustomerDueSummary {
  const CustomerDueSummary({
    required this.customerId,
    required this.customerName,
    this.phone,
    required this.totalBilledPaise,
    required this.totalPaymentsPaise,
    required this.creditNotesAndAdjPaise,
    required this.outstandingPaise,
    this.oldestDueDate,
    required this.daysOverdue,
    this.lastPaymentDate,
    required this.paymentTermsDays,
    required this.status,
  });

  final String customerId;
  final String customerName;
  final String? phone;
  final int totalBilledPaise;
  final int totalPaymentsPaise;
  final int creditNotesAndAdjPaise;
  final int outstandingPaise;
  final String? oldestDueDate;
  final int daysOverdue;
  final String? lastPaymentDate;
  final int paymentTermsDays;
  final DueStatus status;
}

class CreditNote {
  const CreditNote({
    required this.id,
    required this.businessId,
    required this.customerId,
    this.invoiceId,
    this.returnId,
    required this.creditNoteNumber,
    required this.issueDate,
    required this.amountPaise,
    required this.reason,
    this.status = 'issued',
    required this.idempotencyKey,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String customerId;
  final String? invoiceId;
  final String? returnId;
  final String creditNoteNumber;
  final String issueDate;
  final int amountPaise;
  final String reason;
  final String status;
  final String idempotencyKey;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  factory CreditNote.fromMap(Map<String, Object?> map) => CreditNote(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    customerId: map['customer_id']! as String,
    invoiceId: map['invoice_id'] as String?,
    returnId: map['return_id'] as String?,
    creditNoteNumber: map['credit_note_number']! as String,
    issueDate: map['issue_date']! as String,
    amountPaise: map['amount_paise'] as int? ?? 0,
    reason: map['reason']! as String,
    status: map['status'] as String? ?? 'issued',
    idempotencyKey: map['idempotency_key']! as String,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}
