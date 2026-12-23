import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_product_repository.dart';
import '../domain/product_models.dart';
import '../domain/product_repository.dart';

final productRepositoryProvider = Provider<ProductRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return SqliteProductRepository(db.db);
});

typedef ProductListQuery = ({
  String searchQuery,
  String? categoryId,
  ProductStatusFilter statusFilter,
  ProductSortOption sortOption,
});

final productCategoriesProvider = FutureProvider.autoDispose
    .family<List<ProductCategory>, bool>((ref, includeInactive) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(productRepositoryProvider)
          .listCategories(
            businessId: active.business.id,
            includeInactive: includeInactive,
          );
    });

final productsListProvider = FutureProvider.autoDispose
    .family<List<Product>, ProductListQuery>((ref, query) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(productRepositoryProvider)
          .listProducts(
            businessId: active.business.id,
            searchQuery: query.searchQuery,
            categoryId: query.categoryId,
            statusFilter: query.statusFilter,
            sortOption: query.sortOption,
          );
    });

final productDetailProvider = FutureProvider.autoDispose
    .family<Product?, String>((ref, productId) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return null;
      return ref
          .watch(productRepositoryProvider)
          .getProductById(businessId: active.business.id, productId: productId);
    });
