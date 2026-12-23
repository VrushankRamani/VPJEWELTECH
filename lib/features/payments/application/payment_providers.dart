import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/finance.dart';
import '../../business_setup/application/business_providers.dart';
import '../../ledger/application/ledger_providers.dart';
import '../data/sqlite_payment_repository.dart';

final paymentRepositoryProvider = Provider<SqlitePaymentRepository>((ref) {
  return SqlitePaymentRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
    ledgerRepository: ref.watch(ledgerRepositoryProvider),
  );
});

final paymentsListProvider = FutureProvider<List<Payment>>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(paymentRepositoryProvider)
      .listPayments(businessId: businessId);
});

final customerPaymentsProvider = FutureProvider.family<List<Payment>, String>((
  ref,
  customerId,
) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(paymentRepositoryProvider)
      .listPayments(businessId: businessId, customerId: customerId);
});

final invoicePaymentSummaryProvider =
    FutureProvider.family<InvoicePaymentSummary, String>((
      ref,
      invoiceId,
    ) async {
      final businessId = ref.watch(activeBusinessIdProvider).value;
      if (businessId == null) {
        return const InvoicePaymentSummary(
          invoiceTotalPaise: 0,
          amountPaidPaise: 0,
          creditNotesAppliedPaise: 0,
        );
      }
      return ref
          .watch(paymentRepositoryProvider)
          .getInvoicePaymentSummary(
            businessId: businessId,
            invoiceId: invoiceId,
          );
    });
