import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_inventory_repository.dart';
import '../domain/inventory_models.dart';
import '../domain/inventory_repository.dart';

final inventoryRepositoryProvider = Provider<InventoryRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return SqliteInventoryRepository(db.db);
});

typedef InventoryQuery = ({
  StockBucket? bucketFilter,
  String searchQuery,
  bool onlyLowStock,
  bool onlyOutOfStock,
});

final inventoryBalancesProvider = FutureProvider.autoDispose
    .family<List<StockItemBalance>, InventoryQuery>((ref, query) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(inventoryRepositoryProvider)
          .listBalances(
            businessId: active.business.id,
            bucketFilter: query.bucketFilter,
            searchQuery: query.searchQuery,
            onlyLowStock: query.onlyLowStock,
            onlyOutOfStock: query.onlyOutOfStock,
          );
    });

final stockMovementsProvider = FutureProvider.autoDispose
    .family<List<StockMovementRecord>, String>((ref, stockItemId) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(inventoryRepositoryProvider)
          .listMovements(
            businessId: active.business.id,
            stockItemId: stockItemId,
          );
    });
