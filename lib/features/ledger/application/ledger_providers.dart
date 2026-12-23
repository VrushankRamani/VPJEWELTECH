import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/finance.dart';
import '../../business_setup/application/business_providers.dart';
import '../data/sqlite_ledger_repository.dart';

final ledgerRepositoryProvider = Provider<SqliteLedgerRepository>((ref) {
  return SqliteLedgerRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
  );
});

final customerLedgerProvider = FutureProvider.family<List<LedgerEntry>, String>(
  (ref, customerId) async {
    final businessId = ref.watch(activeBusinessIdProvider).value;
    if (businessId == null) return const [];
    return ref
        .watch(ledgerRepositoryProvider)
        .getCustomerLedger(businessId: businessId, customerId: customerId);
  },
);

final customerDuesListProvider = FutureProvider<List<CustomerDueSummary>>((
  ref,
) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(ledgerRepositoryProvider)
      .getCustomerDuesList(businessId: businessId);
});
