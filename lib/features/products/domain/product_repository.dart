import '../domain/product_models.dart';

/// Repository interface for silver products and categories scoped by `businessId`.
abstract interface class ProductRepository {
  // Categories
  Future<List<ProductCategory>> listCategories({
    required String businessId,
    bool includeInactive = true,
  });

  Future<ProductCategory> createCategory({
    required String businessId,
    required ProductCategoryInput input,
    String? actorProfileId,
    String? deviceId,
  });

  Future<ProductCategory> updateCategory({
    required String businessId,
    required String categoryId,
    required ProductCategoryInput input,
    String? actorProfileId,
    String? deviceId,
  });

  Future<ProductCategory> setCategoryActive({
    required String businessId,
    required String categoryId,
    required bool isActive,
    String? actorProfileId,
    String? deviceId,
  });

  Future<void> deleteCategoryIfUnused({
    required String businessId,
    required String categoryId,
  });

  // Products
  Future<List<Product>> listProducts({
    required String businessId,
    String searchQuery = '',
    String? categoryId,
    ProductStatusFilter statusFilter = ProductStatusFilter.active,
    ProductSortOption sortOption = ProductSortOption.nameAsc,
  });

  Future<Product?> getProductById({
    required String businessId,
    required String productId,
  });

  Future<Product> createProduct({
    required String businessId,
    required ProductInput input,
    String? actorProfileId,
    String? deviceId,
  });

  Future<Product> updateProduct({
    required String businessId,
    required String productId,
    required ProductInput input,
    String? actorProfileId,
    String? deviceId,
  });

  Future<Product> setProductActive({
    required String businessId,
    required String productId,
    required bool isActive,
    String? actorProfileId,
    String? deviceId,
  });

  Future<void> deleteProductIfUnused({
    required String businessId,
    required String productId,
  });
}
