import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/repositories/sqlite_audit_repository.dart';
import '../../../core/sync/sync_outbox_helper.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/precision_values.dart';
import '../domain/product_models.dart';
import '../domain/product_repository.dart';

final class SqliteProductRepository implements ProductRepository {
  SqliteProductRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  // ---------------------------------------------------------------------------
  // Categories
  // ---------------------------------------------------------------------------

  @override
  Future<List<ProductCategory>> listCategories({
    required String businessId,
    bool includeInactive = true,
  }) async {
    final activeClause = includeInactive ? '' : 'AND c.is_active = 1';
    final rows = await _db.rawQuery(
      '''
      SELECT c.*, COUNT(p.id) AS product_count
      FROM product_categories c
      LEFT JOIN products p
        ON p.business_id = c.business_id
       AND p.category_id = c.id
       AND p.is_deleted = 0
      WHERE c.business_id = ?
        AND c.is_deleted = 0
        $activeClause
      GROUP BY c.id
      ORDER BY LOWER(c.name) ASC
      ''',
      [businessId],
    );
    return rows
        .map(
          (r) => ProductCategory.fromMap(
            r,
            productCount: (r['product_count'] as int?) ?? 0,
          ),
        )
        .toList();
  }

  @override
  Future<ProductCategory> createCategory({
    required String businessId,
    required ProductCategoryInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final name = input.name.trim();
    if (name.isEmpty) {
      throw ArgumentError('Category name is required.');
    }
    final normalized = Validators.normalizeNameKey(name);
    final now = DateTime.now().toUtc().toIso8601String();
    final id = _uuid.v4();

    final payload = <String, Object?>{
      'id': id,
      'business_id': businessId,
      'name': name,
      'name_normalized': normalized,
      'description': Validators.nullIfBlank(input.description),
      'is_active': input.isActive ? 1 : 0,
      'created_at': now,
      'updated_at': now,
      'created_by': actorProfileId,
      'updated_by': actorProfileId,
      'row_version': 1,
      'sync_status': 'pending',
      'is_deleted': 0,
    };

    try {
      await _db.transaction((txn) async {
        await txn.insert('product_categories', payload);
        await enqueueOutboxEvent(
          txn,
          businessId: businessId,
          entityType: 'product_categories',
          entityId: id,
          operation: 'insert',
          payload: payload,
          uuid: _uuid,
        );
        await insertAuditLog(
          txn,
          uuid: _uuid,
          businessId: businessId,
          actorProfileId: actorProfileId,
          deviceId: deviceId,
          action: 'category.created',
          entityType: 'product_categories',
          entityId: id,
          after: {'name': name},
        );
      });
    } on DatabaseException catch (e) {
      if (e.isUniqueConstraintError()) {
        throw ArgumentError('Category "$name" already exists.');
      }
      rethrow;
    }

    return ProductCategory.fromMap(payload);
  }

  @override
  Future<ProductCategory> updateCategory({
    required String businessId,
    required String categoryId,
    required ProductCategoryInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final name = input.name.trim();
    if (name.isEmpty) {
      throw ArgumentError('Category name is required.');
    }
    final normalized = Validators.normalizeNameKey(name);
    final now = DateTime.now().toUtc().toIso8601String();
    late Map<String, Object?> updatedRow;

    try {
      await _db.transaction((txn) async {
        final existingRows = await txn.query(
          'product_categories',
          where: 'business_id = ? AND id = ? AND is_deleted = 0',
          whereArgs: [businessId, categoryId],
          limit: 1,
        );
        if (existingRows.isEmpty) {
          throw ArgumentError('Category not found in active business.');
        }
        final existing = existingRows.first;
        final nextVersion = (existing['row_version'] as int? ?? 1) + 1;
        final updates = <String, Object?>{
          'name': name,
          'name_normalized': normalized,
          'description': Validators.nullIfBlank(input.description),
          'is_active': input.isActive ? 1 : 0,
          'updated_at': now,
          'updated_by': actorProfileId,
          'row_version': nextVersion,
          'sync_status': 'pending',
        };
        await txn.update(
          'product_categories',
          updates,
          where: 'business_id = ? AND id = ?',
          whereArgs: [businessId, categoryId],
        );
        await enqueueOutboxEvent(
          txn,
          businessId: businessId,
          entityType: 'product_categories',
          entityId: categoryId,
          operation: 'update',
          payload: {'id': categoryId, 'business_id': businessId, ...updates},
          uuid: _uuid,
        );
        await insertAuditLog(
          txn,
          uuid: _uuid,
          businessId: businessId,
          actorProfileId: actorProfileId,
          deviceId: deviceId,
          action: 'category.updated',
          entityType: 'product_categories',
          entityId: categoryId,
          before: {
            'name': existing['name'],
            'is_active': existing['is_active'],
          },
          after: {'name': name, 'is_active': updates['is_active']},
        );
        updatedRow = {...existing, ...updates};
      });
    } on DatabaseException catch (e) {
      if (e.isUniqueConstraintError()) {
        throw ArgumentError('Category "$name" already exists.');
      }
      rethrow;
    }

    return ProductCategory.fromMap(updatedRow);
  }

  @override
  Future<ProductCategory> setCategoryActive({
    required String businessId,
    required String categoryId,
    required bool isActive,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    late Map<String, Object?> updatedRow;

    await _db.transaction((txn) async {
      final existingRows = await txn.query(
        'product_categories',
        where: 'business_id = ? AND id = ? AND is_deleted = 0',
        whereArgs: [businessId, categoryId],
        limit: 1,
      );
      if (existingRows.isEmpty) {
        throw ArgumentError('Category not found in active business.');
      }
      final existing = existingRows.first;
      final nextVersion = (existing['row_version'] as int? ?? 1) + 1;
      final updates = <String, Object?>{
        'is_active': isActive ? 1 : 0,
        'updated_at': now,
        'updated_by': actorProfileId,
        'row_version': nextVersion,
        'sync_status': 'pending',
      };
      await txn.update(
        'product_categories',
        updates,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, categoryId],
      );
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'product_categories',
        entityId: categoryId,
        operation: 'update',
        payload: {'id': categoryId, 'business_id': businessId, ...updates},
        uuid: _uuid,
      );
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: isActive ? 'category.activated' : 'category.deactivated',
        entityType: 'product_categories',
        entityId: categoryId,
        before: {'is_active': existing['is_active']},
        after: {'is_active': isActive ? 1 : 0},
      );
      updatedRow = {...existing, ...updates};
    });

    return ProductCategory.fromMap(updatedRow);
  }

  @override
  Future<void> deleteCategoryIfUnused({
    required String businessId,
    required String categoryId,
  }) async {
    await _db.transaction((txn) async {
      final productRows = await txn.rawQuery(
        'SELECT COUNT(*) AS cnt FROM products WHERE business_id = ? AND category_id = ?',
        [businessId, categoryId],
      );
      if (((productRows.first['cnt'] as int?) ?? 0) > 0) {
        throw StateError(
          'Cannot permanently delete a category referenced by products. Deactivate instead.',
        );
      }
      final deleted = await txn.delete(
        'product_categories',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, categoryId],
      );
      if (deleted == 0) {
        throw ArgumentError('Category not found in active business.');
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Products
  // ---------------------------------------------------------------------------

  @override
  Future<List<Product>> listProducts({
    required String businessId,
    String searchQuery = '',
    String? categoryId,
    ProductStatusFilter statusFilter = ProductStatusFilter.active,
    ProductSortOption sortOption = ProductSortOption.nameAsc,
  }) async {
    final whereClauses = <String>['p.business_id = ?', 'p.is_deleted = 0'];
    final args = <Object?>[businessId];

    if (statusFilter == ProductStatusFilter.active) {
      whereClauses.add('p.is_active = 1');
    } else if (statusFilter == ProductStatusFilter.inactive) {
      whereClauses.add('p.is_active = 0');
    }

    if (categoryId != null && categoryId.isNotEmpty) {
      whereClauses.add('p.category_id = ?');
      args.add(categoryId);
    }

    final q = searchQuery.trim();
    if (q.isNotEmpty) {
      final like = '%${q.toLowerCase()}%';
      final skuLike = '%${Validators.normalizeSku(q)}%';
      whereClauses.add(
        '(LOWER(p.name) LIKE ? OR p.sku_normalized LIKE ? OR LOWER(c.name) LIKE ?)',
      );
      args.addAll([like, skuLike, like]);
    }

    final orderBy = switch (sortOption) {
      ProductSortOption.nameAsc => 'LOWER(p.name) ASC, p.id ASC',
      ProductSortOption.nameDesc => 'LOWER(p.name) DESC, p.id ASC',
      ProductSortOption.skuAsc => 'p.sku_normalized ASC, p.id ASC',
      ProductSortOption.touchDesc =>
        'COALESCE(p.default_touch_x100, -1) DESC, LOWER(p.name) ASC',
    };

    final rows = await _db.rawQuery('''
      SELECT p.*, c.name AS category_name
      FROM products p
      JOIN product_categories c
        ON c.business_id = p.business_id AND c.id = p.category_id
      WHERE ${whereClauses.join(' AND ')}
      ORDER BY $orderBy
      ''', args);

    return rows.map(Product.fromMap).toList();
  }

  @override
  Future<Product?> getProductById({
    required String businessId,
    required String productId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT p.*, c.name AS category_name
      FROM products p
      JOIN product_categories c
        ON c.business_id = p.business_id AND c.id = p.category_id
      WHERE p.business_id = ? AND p.id = ? AND p.is_deleted = 0
      LIMIT 1
      ''',
      [businessId, productId],
    );
    if (rows.isEmpty) return null;
    return Product.fromMap(rows.first);
  }

  @override
  Future<Product> createProduct({
    required String businessId,
    required ProductInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    _validateProductInput(input);
    final now = DateTime.now().toUtc().toIso8601String();
    final productId = _uuid.v4();
    final payload = _buildProductPayload(
      id: productId,
      businessId: businessId,
      input: input,
      now: now,
      createdAt: now,
      createdBy: actorProfileId,
      updatedBy: actorProfileId,
      rowVersion: 1,
    );

    try {
      await _db.transaction((txn) async {
        await txn.insert('products', payload);
        await enqueueOutboxEvent(
          txn,
          businessId: businessId,
          entityType: 'products',
          entityId: productId,
          operation: 'insert',
          payload: payload,
          uuid: _uuid,
        );
        await insertAuditLog(
          txn,
          uuid: _uuid,
          businessId: businessId,
          actorProfileId: actorProfileId,
          deviceId: deviceId,
          action: 'product.created',
          entityType: 'products',
          entityId: productId,
          after: {
            'sku': payload['sku'],
            'name': payload['name'],
            'category_id': payload['category_id'],
            'default_touch_x100': payload['default_touch_x100'],
          },
        );
      });
    } on DatabaseException catch (e) {
      if (e.isUniqueConstraintError()) {
        throw ArgumentError(
          'A product with SKU "${input.sku.trim()}" already exists in this business.',
        );
      }
      rethrow;
    }

    final created = await getProductById(
      businessId: businessId,
      productId: productId,
    );
    if (created == null) {
      throw StateError('Created product could not be reloaded.');
    }
    return created;
  }

  @override
  Future<Product> updateProduct({
    required String businessId,
    required String productId,
    required ProductInput input,
    String? actorProfileId,
    String? deviceId,
  }) async {
    _validateProductInput(input);
    final now = DateTime.now().toUtc().toIso8601String();

    try {
      await _db.transaction((txn) async {
        final existingRows = await txn.query(
          'products',
          where: 'business_id = ? AND id = ? AND is_deleted = 0',
          whereArgs: [businessId, productId],
          limit: 1,
        );
        if (existingRows.isEmpty) {
          throw ArgumentError('Product not found in active business.');
        }
        final existing = existingRows.first;
        final nextVersion = (existing['row_version'] as int? ?? 1) + 1;
        final payload = _buildProductPayload(
          id: productId,
          businessId: businessId,
          input: input,
          now: now,
          createdAt: existing['created_at']! as String,
          createdBy: existing['created_by'] as String?,
          updatedBy: actorProfileId,
          rowVersion: nextVersion,
        );

        await txn.update(
          'products',
          payload,
          where: 'business_id = ? AND id = ?',
          whereArgs: [businessId, productId],
        );
        await enqueueOutboxEvent(
          txn,
          businessId: businessId,
          entityType: 'products',
          entityId: productId,
          operation: 'update',
          payload: payload,
          uuid: _uuid,
        );
        await insertAuditLog(
          txn,
          uuid: _uuid,
          businessId: businessId,
          actorProfileId: actorProfileId,
          deviceId: deviceId,
          action: 'product.updated',
          entityType: 'products',
          entityId: productId,
          before: {
            'sku': existing['sku'],
            'name': existing['name'],
            'default_touch_x100': existing['default_touch_x100'],
            'is_active': existing['is_active'],
          },
          after: {
            'sku': payload['sku'],
            'name': payload['name'],
            'default_touch_x100': payload['default_touch_x100'],
            'is_active': payload['is_active'],
          },
        );
      });
    } on DatabaseException catch (e) {
      if (e.isUniqueConstraintError()) {
        throw ArgumentError(
          'A product with SKU "${input.sku.trim()}" already exists in this business.',
        );
      }
      rethrow;
    }

    final updated = await getProductById(
      businessId: businessId,
      productId: productId,
    );
    if (updated == null) {
      throw StateError('Updated product could not be reloaded.');
    }
    return updated;
  }

  @override
  Future<Product> setProductActive({
    required String businessId,
    required String productId,
    required bool isActive,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final existingRows = await txn.query(
        'products',
        where: 'business_id = ? AND id = ? AND is_deleted = 0',
        whereArgs: [businessId, productId],
        limit: 1,
      );
      if (existingRows.isEmpty) {
        throw ArgumentError('Product not found in active business.');
      }
      final existing = existingRows.first;
      final nextVersion = (existing['row_version'] as int? ?? 1) + 1;
      final updates = <String, Object?>{
        'is_active': isActive ? 1 : 0,
        'updated_at': now,
        'updated_by': actorProfileId,
        'row_version': nextVersion,
        'sync_status': 'pending',
      };
      await txn.update(
        'products',
        updates,
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, productId],
      );
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'products',
        entityId: productId,
        operation: 'update',
        payload: {'id': productId, 'business_id': businessId, ...updates},
        uuid: _uuid,
      );
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: isActive ? 'product.activated' : 'product.deactivated',
        entityType: 'products',
        entityId: productId,
        before: {'is_active': existing['is_active']},
        after: {'is_active': isActive ? 1 : 0},
      );
    });

    final updated = await getProductById(
      businessId: businessId,
      productId: productId,
    );
    if (updated == null) {
      throw StateError('Product could not be reloaded.');
    }
    return updated;
  }

  @override
  Future<void> deleteProductIfUnused({
    required String businessId,
    required String productId,
  }) async {
    await _db.transaction((txn) async {
      const futureTables = [
        'order_items',
        'production_inputs',
        'production_outputs',
        'stock_movements',
        'invoice_items',
        'return_items',
        'rate_rules',
      ];
      for (final table in futureTables) {
        final exists = await txn.rawQuery(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
          [table],
        );
        if (exists.isNotEmpty) {
          final cntRows = await txn.rawQuery(
            'SELECT COUNT(*) AS cnt FROM $table WHERE business_id = ? AND product_id = ?',
            [businessId, productId],
          );
          if (((cntRows.first['cnt'] as int?) ?? 0) > 0) {
            throw StateError(
              'Cannot permanently delete a product referenced in $table. Deactivate instead.',
            );
          }
        }
      }

      final deleted = await txn.delete(
        'products',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, productId],
      );
      if (deleted == 0) {
        throw ArgumentError('Product not found in active business.');
      }
    });
  }

  void _validateProductInput(ProductInput input) {
    if (input.name.trim().isEmpty) {
      throw ArgumentError('Product name is required.');
    }
    if (input.sku.trim().isEmpty) {
      throw ArgumentError('SKU / product code is required.');
    }
    if (input.categoryId.trim().isEmpty) {
      throw ArgumentError('Product category is required.');
    }
    if (input.defaultTouchX100 != null) {
      // Throws ArgumentError if outside 0..100000
      TouchX100(input.defaultTouchX100!);
    }
    if (input.defaultPieceWeightMg != null && input.defaultPieceWeightMg! < 0) {
      throw ArgumentError('Default weight cannot be negative.');
    }
    if (input.defaultMakingChargePaise < 0) {
      throw ArgumentError('Making charge cannot be negative.');
    }
    if (input.defaultWastagePctX10000 < 0 ||
        input.defaultWastagePctX10000 > PercentageX10000.hundredPct) {
      throw ArgumentError('Wastage percentage must be between 0% and 100%.');
    }
    if (input.gstRatePctX10000 != null &&
        (input.gstRatePctX10000! < 0 ||
            input.gstRatePctX10000! > PercentageX10000.hundredPct)) {
      throw ArgumentError('GST rate must be between 0% and 100%.');
    }
  }

  Map<String, Object?> _buildProductPayload({
    required String id,
    required String businessId,
    required ProductInput input,
    required String now,
    required String createdAt,
    required String? createdBy,
    required String? updatedBy,
    required int rowVersion,
  }) {
    final displaySku = input.sku.trim();
    return <String, Object?>{
      'id': id,
      'business_id': businessId,
      'category_id': input.categoryId,
      'sku': displaySku,
      'sku_normalized': Validators.normalizeSku(displaySku),
      'name': input.name.trim(),
      'description': Validators.nullIfBlank(input.description),
      'default_touch_x100': input.defaultTouchX100,
      'weight_basis': input.weightBasis.dbValue,
      'default_unit': input.defaultUnit.dbValue,
      'default_piece_weight_mg': input.defaultPieceWeightMg,
      'track_quantity': input.trackQuantity ? 1 : 0,
      'rate_basis': input.rateBasis.dbValue,
      'default_making_charge_paise': input.defaultMakingChargePaise,
      'default_making_charge_basis': input.defaultMakingChargeBasis,
      'default_wastage_pct_x10000': input.defaultWastagePctX10000,
      'hsn_code': Validators.nullIfBlank(input.hsnCode),
      'gst_rate_pct_x10000': input.gstRatePctX10000,
      'is_active': input.isActive ? 1 : 0,
      'created_at': createdAt,
      'updated_at': now,
      'created_by': createdBy,
      'updated_by': updatedBy,
      'row_version': rowVersion,
      'sync_status': 'pending',
      'is_deleted': 0,
    };
  }
}
