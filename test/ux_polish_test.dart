import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vp_silver_wholesale/app/router/app_routes.dart';
import 'package:vp_silver_wholesale/core/database/app_database.dart';
import 'package:vp_silver_wholesale/core/database/repositories/sqlite_app_settings_repository.dart';
import 'package:vp_silver_wholesale/core/widgets/master_detail_shell.dart';
import 'package:vp_silver_wholesale/features/business_setup/data/sqlite_business_repository.dart';
import 'package:vp_silver_wholesale/features/dashboard/data/sqlite_dashboard_repository.dart';
import 'package:vp_silver_wholesale/features/manufacturing/data/sqlite_manufacturing_repository.dart';
import 'package:vp_silver_wholesale/features/manufacturing/domain/manufacturing_models.dart';
import 'package:vp_silver_wholesale/features/products/data/sqlite_product_repository.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_models.dart';
import 'package:vp_silver_wholesale/features/inventory/data/sqlite_inventory_repository.dart';
import 'package:vp_silver_wholesale/features/inventory/domain/inventory_models.dart';
import 'package:vp_silver_wholesale/shared/models/business_models.dart';

void main() {
  test('sidebar navigation groups contain every AppModule exactly once', () {
    final grouped = <AppModule>[];
    for (final g in AppNavGroup.values) {
      grouped.addAll(AppModule.modulesInGroup(g));
    }
    expect(grouped.length, AppModule.values.length);
    expect(grouped.toSet().length, AppModule.values.length);
    expect(AppNavGroup.values.map((g) => g.label).toList(), [
      'Overview',
      'Sales & Billing',
      'Karkhana & Stock',
      'Accounts & Fine Silver',
      'System',
    ]);
  });

  test('dashboard flags unexplained manufacturing batch differences', () async {
    final appDb = await AppDatabase.openInMemory();
    final bizRepo = SqliteBusinessRepository(
      appDb.db,
      SqliteAppSettingsRepository(appDb.db),
    );
    final biz = await bizRepo.createLocalBusinessWithOwner(
      const CreateBusinessInput(
        businessName: 'UX Test Firm',
        ownerName: 'Owner',
        deviceCode: 'W1',
        deviceName: 'PC',
        platform: DevicePlatform.windows,
      ),
    );
    final prodRepo = SqliteProductRepository(appDb.db);
    final cat = await prodRepo.createCategory(
      businessId: biz.business.id,
      input: const ProductCategoryInput(name: 'Rings'),
    );
    final prod = await prodRepo.createProduct(
      businessId: biz.business.id,
      input: ProductInput(
        categoryId: cat.id,
        sku: 'R-925',
        name: 'Ring 925',
        defaultTouchX100: 92500,
        rateBasis: ProductRateBasis.perGram,
      ),
    );
    final invRepo = SqliteInventoryRepository(appDb.db);
    final raw = await invRepo.createStockItem(
      businessId: biz.business.id,
      input: const CreateStockItemInput(
        stockBucket: StockBucket.rawSilver,
        itemCode: 'RAW-1',
        itemName: 'Silver 925',
        defaultTouchX100: 92500,
        openingGrossWeightMg: 1000000,
      ),
    );
    final mfgRepo = SqliteManufacturingRepository(appDb.db);
    var batch = await mfgRepo.createBatch(
      businessId: biz.business.id,
      deviceCode: 'W1',
      includeFiscalYear: true,
      input: CreateBatchInput(
        productId: prod.id,
        plannedQty: 100,
        plannedGrossWeightMg: 970000,
        plannedTouchX100: 95000,
        reconciliationBasis: ReconciliationBasis.fineWeight,
      ),
    );
    batch = await mfgRepo.startBatch(
      businessId: biz.business.id,
      batchId: batch.id,
    );
    await mfgRepo.addInput(
      businessId: biz.business.id,
      batchId: batch.id,
      input: AddBatchInputParams(
        stockItemId: raw.id,
        grossWeightMg: 1000000,
        touchX100: 92500,
      ),
    );
    await mfgRepo.addOutput(
      businessId: biz.business.id,
      batchId: batch.id,
      output: AddBatchOutputParams(
        outputType: ProductionOutputType.finishedGoods,
        productId: prod.id,
        quantity: 100,
        grossWeightMg: 970000,
        touchX100: 95000,
      ),
    );

    final dash = await SqliteDashboardRepository(appDb.db).loadSummary(
      businessId: biz.business.id,
      fromDate: DateTime.utc(2026, 1, 1),
      toDate: DateTime.utc(2027, 1, 1),
    );
    expect(dash.unexplainedMfgBatchCount, 1);
    await appDb.db.close();
  });

  testWidgets('MasterDetailShell shows side panel on wide desktop only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MasterDetailShell(
            master: Text('MASTER_TABLE'),
            detail: Text('SIDE_PANEL_DETAIL'),
          ),
        ),
      ),
    );
    expect(find.text('MASTER_TABLE'), findsOneWidget);
    expect(find.text('SIDE_PANEL_DETAIL'), findsOneWidget);

    tester.view.physicalSize = const Size(412, 915);
    await tester.pump();
    expect(find.text('MASTER_TABLE'), findsOneWidget);
    expect(find.text('SIDE_PANEL_DETAIL'), findsNothing);
  });
}
