import 'sync_status.dart';

enum WeightBasis {
  gross('gross', 'Gross weight'),
  net('net', 'Net weight'),
  fine('fine', 'Fine weight');

  const WeightBasis(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static WeightBasis fromDb(String? raw) => WeightBasis.values.firstWhere(
    (v) => v.dbValue == raw,
    orElse: () => WeightBasis.gross,
  );
}

enum ProductUnit {
  gram('g', 'Grams (g)'),
  kilogram('kg', 'Kilograms (kg)'),
  piece('pcs', 'Pieces (pcs)');

  const ProductUnit(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static ProductUnit fromDb(String? raw) => ProductUnit.values.firstWhere(
    (v) => v.dbValue == raw,
    orElse: () => ProductUnit.gram,
  );
}

enum RateBasis {
  perGram('per_gram', 'Per gram'),
  perKg('per_kg', 'Per kilogram'),
  perPiece('per_piece', 'Per piece');

  const RateBasis(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static RateBasis fromDb(String? raw) => RateBasis.values.firstWhere(
    (v) => v.dbValue == raw,
    orElse: () => RateBasis.perGram,
  );
}

enum MakingChargeMode {
  perGram('per_gram', 'Per gram (₹)'),
  perPiece('per_piece', 'Per piece (₹)'),
  flat('flat', 'Flat charge (₹)'),
  percent('percent', 'Percent of metal value (%)');

  const MakingChargeMode(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static MakingChargeMode fromDb(String? raw) =>
      MakingChargeMode.values.firstWhere(
        (v) => v.dbValue == raw,
        orElse: () => MakingChargeMode.perGram,
      );
}

class ProductCategory {
  const ProductCategory({
    required this.id,
    required this.businessId,
    required this.name,
    this.description,
    this.isActive = true,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String name;
  final String? description;
  final bool isActive;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  ProductCategory copyWith({
    String? name,
    String? description,
    bool? isActive,
    String? updatedAt,
    String? updatedBy,
    SyncStatus? syncStatus,
    int? version,
  }) => ProductCategory(
    id: id,
    businessId: businessId,
    name: name ?? this.name,
    description: description ?? this.description,
    isActive: isActive ?? this.isActive,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    createdBy: createdBy,
    updatedBy: updatedBy ?? this.updatedBy,
    syncStatus: syncStatus ?? this.syncStatus,
    version: version ?? this.version,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'name': name,
    'description': description,
    'is_active': isActive ? 1 : 0,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory ProductCategory.fromMap(Map<String, Object?> map) => ProductCategory(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    name: map['name']! as String,
    description: map['description'] as String?,
    isActive: (map['is_active'] as int? ?? 1) == 1,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}

class Product {
  const Product({
    required this.id,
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
    this.isActive = true,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String? categoryId;
  final String? sku;
  final String name;
  final String? description;
  final String? imagePath;

  /// Touch/purity scaled x100 (`1..100000`, e.g., `925 -> 92500`).
  final int? defaultTouchScaled;
  final WeightBasis weightBasis;
  final ProductUnit defaultUnit;
  final bool trackQuantity;
  final int? defaultPieceWeightMg;
  final RateBasis defaultRateBasis;
  final MakingChargeMode defaultMakingChargeMode;
  final int defaultMakingChargePaise;
  final int defaultMakingChargeBps;
  final bool isActive;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  Product copyWith({
    String? categoryId,
    bool clearCategory = false,
    String? sku,
    bool clearSku = false,
    String? name,
    String? description,
    String? imagePath,
    int? defaultTouchScaled,
    bool clearTouch = false,
    WeightBasis? weightBasis,
    ProductUnit? defaultUnit,
    bool? trackQuantity,
    int? defaultPieceWeightMg,
    bool clearPieceWeight = false,
    RateBasis? defaultRateBasis,
    MakingChargeMode? defaultMakingChargeMode,
    int? defaultMakingChargePaise,
    int? defaultMakingChargeBps,
    bool? isActive,
    String? updatedAt,
    String? updatedBy,
    SyncStatus? syncStatus,
    int? version,
  }) => Product(
    id: id,
    businessId: businessId,
    categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
    sku: clearSku ? null : (sku ?? this.sku),
    name: name ?? this.name,
    description: description ?? this.description,
    imagePath: imagePath ?? this.imagePath,
    defaultTouchScaled: clearTouch
        ? null
        : (defaultTouchScaled ?? this.defaultTouchScaled),
    weightBasis: weightBasis ?? this.weightBasis,
    defaultUnit: defaultUnit ?? this.defaultUnit,
    trackQuantity: trackQuantity ?? this.trackQuantity,
    defaultPieceWeightMg: clearPieceWeight
        ? null
        : (defaultPieceWeightMg ?? this.defaultPieceWeightMg),
    defaultRateBasis: defaultRateBasis ?? this.defaultRateBasis,
    defaultMakingChargeMode:
        defaultMakingChargeMode ?? this.defaultMakingChargeMode,
    defaultMakingChargePaise:
        defaultMakingChargePaise ?? this.defaultMakingChargePaise,
    defaultMakingChargeBps:
        defaultMakingChargeBps ?? this.defaultMakingChargeBps,
    isActive: isActive ?? this.isActive,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    createdBy: createdBy,
    updatedBy: updatedBy ?? this.updatedBy,
    syncStatus: syncStatus ?? this.syncStatus,
    version: version ?? this.version,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'category_id': categoryId,
    'sku': sku,
    'name': name,
    'description': description,
    'image_path': imagePath,
    'default_touch_scaled': defaultTouchScaled,
    'weight_basis': weightBasis.dbValue,
    'default_unit': defaultUnit.dbValue,
    'track_quantity': trackQuantity ? 1 : 0,
    'default_piece_weight_mg': defaultPieceWeightMg,
    'default_rate_basis': defaultRateBasis.dbValue,
    'default_making_charge_mode': defaultMakingChargeMode.dbValue,
    'default_making_charge_paise': defaultMakingChargePaise,
    'default_making_charge_bps': defaultMakingChargeBps,
    'is_active': isActive ? 1 : 0,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory Product.fromMap(Map<String, Object?> map) => Product(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    categoryId: map['category_id'] as String?,
    sku: map['sku'] as String?,
    name: map['name']! as String,
    description: map['description'] as String?,
    imagePath: map['image_path'] as String?,
    defaultTouchScaled: map['default_touch_scaled'] as int?,
    weightBasis: WeightBasis.fromDb(map['weight_basis'] as String?),
    defaultUnit: ProductUnit.fromDb(map['default_unit'] as String?),
    trackQuantity: (map['track_quantity'] as int? ?? 1) == 1,
    defaultPieceWeightMg: map['default_piece_weight_mg'] as int?,
    defaultRateBasis: RateBasis.fromDb(map['default_rate_basis'] as String?),
    defaultMakingChargeMode: MakingChargeMode.fromDb(
      map['default_making_charge_mode'] as String?,
    ),
    defaultMakingChargePaise: map['default_making_charge_paise'] as int? ?? 0,
    defaultMakingChargeBps: map['default_making_charge_bps'] as int? ?? 0,
    isActive: (map['is_active'] as int? ?? 1) == 1,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}
