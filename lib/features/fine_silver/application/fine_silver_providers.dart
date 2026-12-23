import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_fine_silver_repository.dart';
import '../domain/fine_silver_models.dart';
import '../domain/fine_silver_repository.dart';

final fineSilverRepositoryProvider = Provider<FineSilverRepository>((ref) {
  final db = ref.watch(appDatabaseProvider).db;
  return SqliteFineSilverRepository(db);
});

final fineSilverDepositsProvider =
    FutureProvider.family<List<FineSilverDepositLot>, FineSilverOwnershipMode?>(
      (ref, filter) async {
        final active = await ref.watch(activeBusinessProvider.future);
        if (active == null) return const [];
        return ref
            .watch(fineSilverRepositoryProvider)
            .listDeposits(
              businessId: active.business.id,
              ownershipFilter: filter,
            );
      },
    );

final customerFineSilverDepositsProvider =
    FutureProvider.family<List<FineSilverDepositLot>, String>((
      ref,
      customerId,
    ) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(fineSilverRepositoryProvider)
          .listDeposits(businessId: active.business.id, customerId: customerId);
    });

final customerMetalBalanceProvider = FutureProvider.family<int, String>((
  ref,
  customerId,
) async {
  final active = await ref.watch(activeBusinessProvider.future);
  if (active == null) return 0;
  return ref
      .watch(fineSilverRepositoryProvider)
      .getCustomerMetalBalanceFineMg(
        businessId: active.business.id,
        customerId: customerId,
      );
});
