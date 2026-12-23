import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_order_repository.dart';
import '../domain/order_models.dart';
import '../domain/order_repository.dart';

final orderRepositoryProvider = Provider<OrderRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return SqliteOrderRepository(db.db);
});

typedef OrderListQuery = ({
  String searchQuery,
  OrderStatusFilter statusFilter,
  OrderSortOption sortOption,
  DateTime? fromDate,
  DateTime? toDate,
});

final ordersListProvider = FutureProvider.autoDispose
    .family<List<WholesaleOrder>, OrderListQuery>((ref, query) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(orderRepositoryProvider)
          .listOrders(
            businessId: active.business.id,
            searchQuery: query.searchQuery,
            statusFilter: query.statusFilter,
            sortOption: query.sortOption,
            fromDate: query.fromDate,
            toDate: query.toDate,
          );
    });

final orderDetailProvider = FutureProvider.autoDispose
    .family<WholesaleOrder?, String>((ref, orderId) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return null;
      return ref
          .watch(orderRepositoryProvider)
          .getOrderById(businessId: active.business.id, orderId: orderId);
    });
