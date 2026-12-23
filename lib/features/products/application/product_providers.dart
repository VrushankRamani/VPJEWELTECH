import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/product.dart';
import '../../../shared/repositories/product_repository.dart';
import '../../business_setup/application/business_providers.dart';
import '../data/sqlite_product_repository.dart';

final productRepositoryProvider = Provider<ProductRepository>((ref) {
  return SqliteProductRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
  );
});

class ProductFilterState {
  const ProductFilterState({
    this.searchQuery = '',
    this.categoryId,
    this.isActive = true,
  });

  final String searchQuery;
  final String? categoryId;

  /// `true` = active only, `false` = inactive only, `null` = all.
  final bool? isActive;

  ProductFilterState copyWith({
    String? searchQuery,
    String? categoryId,
    bool clearCategory = false,
    bool? isActive,
    bool clearActive = false,
  }) => ProductFilterState(
    searchQuery: searchQuery ?? this.searchQuery,
    categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
    isActive: clearActive ? null : (isActive ?? this.isActive),
  );
}

final productFilterProvider =
    NotifierProvider<ProductFilterNotifier, ProductFilterState>(
      ProductFilterNotifier.new,
    );

class ProductFilterNotifier extends Notifier<ProductFilterState> {
  @override
  ProductFilterState build() => const ProductFilterState();

  void setSearch(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void setCategory(String? categoryId) {
    if (categoryId == null || categoryId.isEmpty) {
      state = state.copyWith(clearCategory: true);
    } else {
      state = state.copyWith(categoryId: categoryId);
    }
  }

  void setActiveFilter(bool? isActive) {
    if (isActive == null) {
      state = state.copyWith(clearActive: true);
    } else {
      state = state.copyWith(isActive: isActive);
    }
  }
}

final productCategoriesProvider = FutureProvider<List<ProductCategory>>((
  ref,
) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(productRepositoryProvider)
      .listCategories(businessId: businessId);
});

final productsListProvider = FutureProvider<List<Product>>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  final filter = ref.watch(productFilterProvider);
  return ref
      .watch(productRepositoryProvider)
      .listProducts(
        businessId: businessId,
        searchQuery: filter.searchQuery,
        categoryId: filter.categoryId,
        isActive: filter.isActive,
      );
});
