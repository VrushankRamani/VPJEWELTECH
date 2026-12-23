import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../shared/models/product.dart';
import '../../../shared/models/sync_status.dart';
import '../../../shared/repositories/product_repository.dart';

class SqliteProductRepository implements ProductRepository {
  SqliteProductRepository({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
  });

  final AppDatabase _database;
  final IdGenerator _idGenerator;
  final AppClock _clock;
  final LocalMutationRecorder _mutationRecorder;

  @override
  Future<List<ProductCategory>> listCategories({
    required String businessId,
    bool? isActive,
  }) async {
    final whereParts = <String>['business_id = ?'];
    final args = <Object?>[businessId];
    if (isActive != null) {
      whereParts.add('is_active = ?');
      args.add(isActive ? 1 : 0);
    }
    final rows = await _database.raw.query(
      'product_categories',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'is_active DESC, name COLLATE NOCASE ASC',
    );
    return rows.map(ProductCategory.fromMap).toList();
  }

  @override
  Future<ProductCategory> createCategory(
    ProductCategoryInput input, {
    String? actorProfileId,
  }) async {
    final name = input.name.trim();
    if (name.isEmpty) {
      throw ArgumentError('Category name is required.');
    }
    final now = _clock.nowIsoUtc();
    final category = ProductCategory(
      id: _idGenerator.newId(),
      businessId: input.businessId,
      name: name,
      description: _nullIfEmpty(input.description),
      isActive: true,
      createdAt: now,
      updatedAt: now,
      createdBy: actorProfileId,
      updatedBy: actorProfileId,
    );

    return _database.transaction((txn) async {
      await txn.insert('product_categories', category.toMap());
      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: category.businessId,
        entityType: 'product_categories',
        entityId: category.id,
        operation: 'insert',
        payload: category.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: category.businessId,
        actorProfileId: actorProfileId,
        action: 'category_created',
        entityType: 'product_categories',
        entityId: category.id,
        after: category.toMap(),
        deviceCode: deviceCode,
      );
      return category;
    });
  }

  @override
  Future<ProductCategory> updateCategory(
    ProductCategory category, {
    String? actorProfileId,
  }) async {
    if (category.name.trim().isEmpty) {
      throw ArgumentError('Category name is required.');
    }
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'product_categories',
        where: 'business_id = ? AND id = ?',
        whereArgs: [category.businessId, category.id],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Category not found in active business.');
      }
      final before = rows.first;
      final updated = category.copyWith(
        name: category.name.trim(),
        updatedAt: now,
        updatedBy: actorProfileId ?? category.updatedBy,
        syncStatus: SyncStatus.pending,
        version: (before['version'] as int? ?? 1) + 1,
      );
      await txn.update(
        'product_categories',
        updated.toMap(),
        where: 'business_id = ? AND id = ?',
        whereArgs: [category.businessId, category.id],
      );
      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: updated.businessId,
        entityType: 'product_categories',
        entityId: updated.id,
        operation: 'update',
        payload: updated.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: updated.businessId,
        actorProfileId: actorProfileId,
        action: 'category_updated',
        entityType: 'product_categories',
        entityId: updated.id,
        before: before,
        after: updated.toMap(),
        deviceCode: deviceCode,
      );
      return updated;
    });
  }

  @override
  Future<ProductCategory> setCategoryActive({
    required String businessId,
    required String categoryId,
    required bool isActive,
    String? actorProfileId,
  }) async {
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'product_categories',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, categoryId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Category not found in active business.');
      }
      final before = rows.first;
      final updated = ProductCategory.fromMap(before).copyWith(
        isActive: isActive,
        updatedAt: now,
        updatedBy: actorProfileId,
        syncStatus: SyncStatus.pending,
        version: (before['version'] as int? ?? 1) + 1,
      );
      await txn.update(
        'product_categories',
        updated.toMap(),
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, categoryId],
      );
      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'product_categories',
        entityId: categoryId,
        operation: 'update',
        payload: updated.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: isActive ? 'category_reactivated' : 'category_deactivated',
        entityType: 'product_categories',
        entityId: categoryId,
        before: before,
        after: updated.toMap(),
        deviceCode: deviceCode,
      );
      return updated;
    });
  }

  @override
  Future<List<Product>> listProducts({
    required String businessId,
    String searchQuery = '',
    String? categoryId,
    bool? isActive,
  }) async {
    final whereParts = <String>['business_id = ?'];
    final args = <Object?>[businessId];

    if (isActive != null) {
      whereParts.add('is_active = ?');
      args.add(isActive ? 1 : 0);
    }
    if (categoryId != null && categoryId.isNotEmpty) {
      whereParts.add('category_id = ?');
      args.add(categoryId);
    }

    final trimmed = searchQuery.trim();
    if (trimmed.isNotEmpty) {
      final like = '%$trimmed%';
      whereParts.add('(name LIKE ? OR sku LIKE ? OR description LIKE ?)');
      args.addAll([like, like, like]);
    }

    final rows = await _database.raw.query(
      'products',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'is_active DESC, name COLLATE NOCASE ASC',
    );
    return rows.map(Product.fromMap).toList();
  }

  @override
  Future<Product?> getProductById({
    required String businessId,
    required String productId,
  }) async {
    final rows = await _database.raw.query(
      'products',
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, productId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Product.fromMap(rows.first);
  }

  @override
  Future<Product> createProduct(
    ProductInput input, {
    String? actorProfileId,
  }) async {
    _validateProductFields(
      name: input.name,
      touchScaled: input.defaultTouchScaled,
      pieceWeightMg: input.defaultPieceWeightMg,
      makingChargePaise: input.defaultMakingChargePaise,
      makingChargeBps: input.defaultMakingChargeBps,
    );

    final now = _clock.nowIsoUtc();
    final product = Product(
      id: _idGenerator.newId(),
      businessId: input.businessId,
      categoryId: _nullIfEmpty(input.categoryId),
      sku: _nullIfEmpty(input.sku)?.toUpperCase(),
      name: input.name.trim(),
      description: _nullIfEmpty(input.description),
      imagePath: _nullIfEmpty(input.imagePath),
      defaultTouchScaled: input.defaultTouchScaled,
      weightBasis: input.weightBasis,
      defaultUnit: input.defaultUnit,
      trackQuantity: input.trackQuantity,
      defaultPieceWeightMg: input.defaultPieceWeightMg,
      defaultRateBasis: input.defaultRateBasis,
      defaultMakingChargeMode: input.defaultMakingChargeMode,
      defaultMakingChargePaise: input.defaultMakingChargePaise,
      defaultMakingChargeBps: input.defaultMakingChargeBps,
      isActive: true,
      createdAt: now,
      updatedAt: now,
      createdBy: actorProfileId,
      updatedBy: actorProfileId,
    );

    return _database.transaction((txn) async {
      await txn.insert('products', product.toMap());
      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: product.businessId,
        entityType: 'products',
        entityId: product.id,
        operation: 'insert',
        payload: product.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: product.businessId,
        actorProfileId: actorProfileId,
        action: 'product_created',
        entityType: 'products',
        entityId: product.id,
        after: product.toMap(),
        deviceCode: deviceCode,
      );
      return product;
    });
  }

  @override
  Future<Product> updateProduct(
    Product product, {
    String? actorProfileId,
  }) async {
    _validateProductFields(
      name: product.name,
      touchScaled: product.defaultTouchScaled,
      pieceWeightMg: product.defaultPieceWeightMg,
      makingChargePaise: product.defaultMakingChargePaise,
      makingChargeBps: product.defaultMakingChargeBps,
    );

    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'products',
        where: 'business_id = ? AND id = ?',
        whereArgs: [product.businessId, product.id],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Product not found in active business.');
      }
      final before = rows.first;
      final updated = product.copyWith(
        name: product.name.trim(),
        sku: _nullIfEmpty(product.sku)?.toUpperCase(),
        clearSku: _nullIfEmpty(product.sku) == null,
        updatedAt: now,
        updatedBy: actorProfileId ?? product.updatedBy,
        syncStatus: SyncStatus.pending,
        version: (before['version'] as int? ?? 1) + 1,
      );
      await txn.update(
        'products',
        updated.toMap(),
        where: 'business_id = ? AND id = ?',
        whereArgs: [product.businessId, product.id],
      );
      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: updated.businessId,
        entityType: 'products',
        entityId: updated.id,
        operation: 'update',
        payload: updated.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: updated.businessId,
        actorProfileId: actorProfileId,
        action: 'product_updated',
        entityType: 'products',
        entityId: updated.id,
        before: before,
        after: updated.toMap(),
        deviceCode: deviceCode,
      );
      return updated;
    });
  }

  @override
  Future<Product> setProductActive({
    required String businessId,
    required String productId,
    required bool isActive,
    String? actorProfileId,
  }) async {
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'products',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, productId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Product not found in active business.');
      }
      final before = rows.first;
      final updated = Product.fromMap(before).copyWith(
        isActive: isActive,
        updatedAt: now,
        updatedBy: actorProfileId,
        syncStatus: SyncStatus.pending,
        version: (before['version'] as int? ?? 1) + 1,
      );
      await txn.update(
        'products',
        updated.toMap(),
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, productId],
      );
      final deviceCode = await _getDeviceCode(txn);
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'products',
        entityId: productId,
        operation: 'update',
        payload: updated.toMap(),
      );
      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: isActive ? 'product_reactivated' : 'product_deactivated',
        entityType: 'products',
        entityId: productId,
        before: before,
        after: updated.toMap(),
        deviceCode: deviceCode,
      );
      return updated;
    });
  }

  void _validateProductFields({
    required String name,
    int? touchScaled,
    int? pieceWeightMg,
    required int makingChargePaise,
    required int makingChargeBps,
  }) {
    if (name.trim().isEmpty) {
      throw ArgumentError('Product name is required.');
    }
    if (touchScaled != null && (touchScaled < 1 || touchScaled > 100000)) {
      throw RangeError.range(touchScaled, 1, 100000, 'defaultTouchScaled');
    }
    if (pieceWeightMg != null && pieceWeightMg < 0) {
      throw ArgumentError('Default piece weight cannot be negative.');
    }
    if (makingChargePaise < 0) {
      throw ArgumentError('Making charge cannot be negative.');
    }
    if (makingChargeBps < 0 || makingChargeBps > 10000) {
      throw RangeError.range(makingChargeBps, 0, 10000, 'makingChargeBps');
    }
  }

  Future<String?> _getDeviceCode(dynamic txn) async {
    final rows =
        await txn.query(
              'app_settings',
              columns: ['value'],
              where: 'key = ?',
              whereArgs: [AppSettingsKeys.deviceSeriesCode],
              limit: 1,
            )
            as List<Map<String, Object?>>;
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  String? _nullIfEmpty(String? raw) {
    final trimmed = raw?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}
