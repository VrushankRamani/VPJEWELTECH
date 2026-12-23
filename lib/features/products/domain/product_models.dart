import 'package:flutter/foundation.dart';

import '../../../shared/models/precision_values.dart';
import '../../../shared/models/sync_status.dart';

enum ProductWeightBasis {
  gross('gross', 'Gross Weight'),
  fine('fine', 'Fine Weight'),
  perPiece('per_piece', 'Per Piece Weight'),
  quantityOnly('quantity_only', 'Quantity Only');

  const ProductWeightBasis(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static ProductWeightBasis fromDbValue(String? value) {
    return ProductWeightBasis.values.firstWhere(
      (b) => b.dbValue == value,
      orElse: () => ProductWeightBasis.gross,
    );
  }
}

enum ProductUnit {
  gram('g', 'Gram (g)'),
  kilogram('kg', 'Kilogram (kg)'),
  piece('pcs', 'Pieces (pcs)');

  const ProductUnit(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static ProductUnit fromDbValue(String? value) {
    return ProductUnit.values.firstWhere(
      (u) => u.dbValue == value,
      orElse: () => ProductUnit.gram,
    );
  }
}

enum ProductRateBasis {
  perGram('per_gram', 'Per Gram'),
  perKg('per_kg', 'Per Kilogram'),
  perPiece('per_piece', 'Per Piece');

  const ProductRateBasis(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static ProductRateBasis fromDbValue(String? value) {
    return ProductRateBasis.values.firstWhere(
      (b) => b.dbValue == value,
      orElse: () => ProductRateBasis.perGram,
    );
  }
}

enum ProductStatusFilter {
  active('Active'),
  inactive('Inactive'),
  all('All');

  const ProductStatusFilter(this.label);
  final String label;
}

enum ProductSortOption {
  nameAsc('Name (A–Z)'),
  nameDesc('Name (Z–A)'),
  skuAsc('SKU (A–Z)'),
  touchDesc('Touch (High–Low)');

  const ProductSortOption(this.label);
  final String label;
}

@immutable
final class ProductCategory {
  const ProductCategory({
    required this.id,
    required this.businessId,
    required this.name,
    required this.nameNormalized,
    this.description,
    this.isActive = true,
    required this.createdAt,
    required this.updatedAt,
    this.rowVersion = 1,
    this.syncStatus = SyncStatus.pending,
    this.productCount = 0,
  });

  final String id;
  final String businessId;
  final String name;
  final String nameNormalized;
  final String? description;
  final bool isActive;
  final String createdAt;
  final String updatedAt;
  final int rowVersion;
  final SyncStatus syncStatus;
  final int productCount;

  factory ProductCategory.fromMap(
    Map<String, Object?> map, {
    int productCount = 0,
  }) {
    return ProductCategory(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      name: map['name']! as String,
      nameNormalized: map['name_normalized']! as String,
      description: map['description'] as String?,
      isActive: (map['is_active'] as int? ?? 1) == 1,
      createdAt: map['created_at']! as String,
      updatedAt: map['updated_at']! as String,
      rowVersion: map['row_version'] as int? ?? 1,
      syncStatus: SyncStatus.fromDbValue(map['sync_status'] as String?),
      productCount: productCount,
    );
  }
}

@immutable
final class ProductCategoryInput {
  const ProductCategoryInput({
    required this.name,
    this.description,
    this.isActive = true,
  });

  final String name;
  final String? description;
  final bool isActive;
}

@immutable
final class Product {
  const Product({
    required this.id,
    required this.businessId,
    required this.categoryId,
    this.categoryName = '',
    required this.sku,
    required this.skuNormalized,
    required this.name,
    this.description,
    this.imagePath,
    this.defaultTouchX100,
    this.weightBasis = ProductWeightBasis.gross,
    this.defaultUnit = ProductUnit.gram,
    this.defaultPieceWeightMg,
    this.trackQuantity = true,
    this.rateBasis = ProductRateBasis.perGram,
    this.defaultMakingChargePaise = 0,
    this.defaultMakingChargeBasis = 'per_gram',
    this.defaultWastagePctX10000 = 0,
    this.hsnCode,
    this.gstRatePctX10000,
    this.isActive = true,
    required this.createdAt,
    required this.updatedAt,
    this.rowVersion = 1,
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String businessId;
  final String categoryId;
  final String categoryName;
  final String sku;
  final String skuNormalized;
  final String name;
  final String? description;
  final String? imagePath;
  final int? defaultTouchX100;
  final ProductWeightBasis weightBasis;
  final ProductUnit defaultUnit;
  final int? defaultPieceWeightMg;
  final bool trackQuantity;
  final ProductRateBasis rateBasis;
  final int defaultMakingChargePaise;
  final String defaultMakingChargeBasis;
  final int defaultWastagePctX10000;
  final String? hsnCode;
  final int? gstRatePctX10000;
  final bool isActive;
  final String createdAt;
  final String updatedAt;
  final int rowVersion;
  final SyncStatus syncStatus;

  TouchX100? get defaultTouch =>
      defaultTouchX100 == null ? null : TouchX100(defaultTouchX100!);

  WeightMg? get defaultPieceWeight =>
      defaultPieceWeightMg == null ? null : WeightMg(defaultPieceWeightMg!);

  factory Product.fromMap(Map<String, Object?> map, {String? categoryName}) {
    return Product(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      categoryId: map['category_id']! as String,
      categoryName: categoryName ?? (map['category_name'] as String? ?? ''),
      sku: map['sku']! as String,
      skuNormalized: map['sku_normalized']! as String,
      name: map['name']! as String,
      description: map['description'] as String?,
      imagePath: map['image_path'] as String?,
      defaultTouchX100: map['default_touch_x100'] as int?,
      weightBasis: ProductWeightBasis.fromDbValue(
        map['weight_basis'] as String?,
      ),
      defaultUnit: ProductUnit.fromDbValue(map['default_unit'] as String?),
      defaultPieceWeightMg: map['default_piece_weight_mg'] as int?,
      trackQuantity: (map['track_quantity'] as int? ?? 1) == 1,
      rateBasis: ProductRateBasis.fromDbValue(map['rate_basis'] as String?),
      defaultMakingChargePaise: map['default_making_charge_paise'] as int? ?? 0,
      defaultMakingChargeBasis:
          map['default_making_charge_basis'] as String? ?? 'per_gram',
      defaultWastagePctX10000: map['default_wastage_pct_x10000'] as int? ?? 0,
      hsnCode: map['hsn_code'] as String?,
      gstRatePctX10000: map['gst_rate_pct_x10000'] as int?,
      isActive: (map['is_active'] as int? ?? 1) == 1,
      createdAt: map['created_at']! as String,
      updatedAt: map['updated_at']! as String,
      rowVersion: map['row_version'] as int? ?? 1,
      syncStatus: SyncStatus.fromDbValue(map['sync_status'] as String?),
    );
  }
}

@immutable
final class ProductInput {
  const ProductInput({
    required this.categoryId,
    required this.sku,
    required this.name,
    this.description,
    this.defaultTouchX100,
    this.weightBasis = ProductWeightBasis.gross,
    this.defaultUnit = ProductUnit.gram,
    this.defaultPieceWeightMg,
    this.trackQuantity = true,
    this.rateBasis = ProductRateBasis.perGram,
    this.defaultMakingChargePaise = 0,
    this.defaultMakingChargeBasis = 'per_gram',
    this.defaultWastagePctX10000 = 0,
    this.hsnCode,
    this.gstRatePctX10000,
    this.isActive = true,
  });

  final String categoryId;
  final String sku;
  final String name;
  final String? description;
  final int? defaultTouchX100;
  final ProductWeightBasis weightBasis;
  final ProductUnit defaultUnit;
  final int? defaultPieceWeightMg;
  final bool trackQuantity;
  final ProductRateBasis rateBasis;
  final int defaultMakingChargePaise;
  final String defaultMakingChargeBasis;
  final int defaultWastagePctX10000;
  final String? hsnCode;
  final int? gstRatePctX10000;
  final bool isActive;
}
