import '../models/product.dart';

class ProductCategoryInput {
  const ProductCategoryInput({
    required this.businessId,
    required this.name,
    this.description,
  });

  final String businessId;
  final String name;
  final String? description;
}

class ProductInput {
  const ProductInput({
    required this.businessId,
    this.categoryId,
    this.sku,
    required this.name,
    this.description,
    this.imagePath,
    this.defaultTouchScaled,
    this.weightBasis = WeightBasis.gross,
    this.defaultUnit = ProductUnit.gram,
    this.trackQuantity = true,
    this.defaultPieceWeightMg,
    this.defaultRateBasis = RateBasis.perGram,
    this.defaultMakingChargeMode = MakingChargeMode.perGram,
    this.defaultMakingChargePaise = 0,
    this.defaultMakingChargeBps = 0,
  });

  final String businessId;
  final String? categoryId;
  final String? sku;
  final String name;
  final String? description;
  final String? imagePath;
  final int? defaultTouchScaled;
  final WeightBasis weightBasis;
  final ProductUnit defaultUnit;
  final bool trackQuantity;
  final int? defaultPieceWeightMg;
  final RateBasis defaultRateBasis;
  final MakingChargeMode defaultMakingChargeMode;
  final int defaultMakingChargePaise;
  final int defaultMakingChargeBps;
}

abstract class ProductRepository {
  Future<List<ProductCategory>> listCategories({
    required String businessId,
    bool? isActive,
  });

  Future<ProductCategory> createCategory(
    ProductCategoryInput input, {
    String? actorProfileId,
  });

  Future<ProductCategory> updateCategory(
    ProductCategory category, {
    String? actorProfileId,
  });

  Future<ProductCategory> setCategoryActive({
    required String businessId,
    required String categoryId,
    required bool isActive,
    String? actorProfileId,
  });

  Future<List<Product>> listProducts({
    required String businessId,
    String searchQuery = '',
    String? categoryId,
    bool? isActive,
  });

  Future<Product?> getProductById({
    required String businessId,
    required String productId,
  });

  Future<Product> createProduct(ProductInput input, {String? actorProfileId});

  Future<Product> updateProduct(Product product, {String? actorProfileId});

  Future<Product> setProductActive({
    required String businessId,
    required String productId,
    required bool isActive,
    String? actorProfileId,
  });
}
