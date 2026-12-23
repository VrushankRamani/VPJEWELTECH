import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/order.dart';
import '../../business_setup/application/business_providers.dart';
import '../data/sqlite_order_repository.dart';

final orderRepositoryProvider = Provider<SqliteOrderRepository>((ref) {
  return SqliteOrderRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
  );
});

final ordersListProvider = FutureProvider<List<CustomerOrder>>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref.watch(orderRepositoryProvider).listOrders(businessId: businessId);
});

final customerOrdersProvider =
    FutureProvider.family<List<CustomerOrder>, String>((ref, customerId) async {
      final businessId = ref.watch(activeBusinessIdProvider).value;
      if (businessId == null) return const [];
      return ref
          .watch(orderRepositoryProvider)
          .listOrders(businessId: businessId, customerId: customerId);
    });
