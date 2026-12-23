import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vp_silver_wholesale/core/database/app_database.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v1.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v2.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v3.dart';
import 'package:vp_silver_wholesale/core/database/repositories/sqlite_app_settings_repository.dart';
import 'package:vp_silver_wholesale/features/business_setup/data/sqlite_business_repository.dart';
import 'package:vp_silver_wholesale/features/customers/data/sqlite_customer_repository.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_models.dart';
import 'package:vp_silver_wholesale/features/orders/data/sqlite_order_repository.dart';
import 'package:vp_silver_wholesale/features/orders/domain/order_models.dart';
import 'package:vp_silver_wholesale/features/products/data/sqlite_product_repository.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_models.dart';
import 'package:vp_silver_wholesale/features/silver_rates/data/sqlite_silver_rate_repository.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/rate_calculator.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_models.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_provider.dart';
import 'package:vp_silver_wholesale/shared/models/business_models.dart';
import 'package:vp_silver_wholesale/shared/models/precision_values.dart';

void main() {
  late AppDatabase appDb;
  late SqliteBusinessRepository businessRepo;
  late SqliteCustomerRepository customerRepo;
  late SqliteProductRepository productRepo;
  late SqliteSilverRateRepository rateRepo;
  late SqliteOrderRepository orderRepo;

  late ActiveBusinessSummary bizA;
  late ActiveBusinessSummary bizB;
  late Customer custA;
  late Customer custB;
  late Product ringA;
  late Product coinA;
  late Product ringB;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    final appSettings = SqliteAppSettingsRepository(appDb.db);
    businessRepo = SqliteBusinessRepository(appDb.db, appSettings);
    customerRepo = SqliteCustomerRepository(appDb.db);
    productRepo = SqliteProductRepository(appDb.db);
    rateRepo = SqliteSilverRateRepository(appDb.db);
    orderRepo = SqliteOrderRepository(appDb.db);

    bizA = await businessRepo.createLocalBusinessWithOwner(
      const CreateBusinessInput(
        businessName: 'Alpha Silver Manufacturers',
        ownerName: 'Rajesh Mehta',
        deviceCode: 'W1',
        deviceName: 'Office PC',
        platform: DevicePlatform.windows,
        defaultSilverMarkupPctX10000: 20000, // 2%
      ),
    );
    bizB = await businessRepo.createLocalBusinessWithOwner(
      const CreateBusinessInput(
        businessName: 'Beta Silver Exports',
        ownerName: 'Suresh Shah',
        deviceCode: 'W1',
        deviceName: 'Beta PC',
        platform: DevicePlatform.windows,
      ),
    );

    custA = await customerRepo.createCustomer(
      businessId: bizA.business.id,
      input: const CustomerInput(
        name: 'Jodhpur Jewellers',
        phone: '9829012345',
        city: 'Jodhpur',
      ),
    );
    custB = await customerRepo.createCustomer(
      businessId: bizB.business.id,
      input: const CustomerInput(name: 'Surat Bullion', phone: '9829000009'),
    );

    final catA = await productRepo.createCategory(
      businessId: bizA.business.id,
      input: const ProductCategoryInput(name: 'Silver Rings'),
    );
    final catB = await productRepo.createCategory(
      businessId: bizB.business.id,
      input: const ProductCategoryInput(name: 'Silver Rings'),
    );

    ringA = await productRepo.createProduct(
      businessId: bizA.business.id,
      input: ProductInput(
        categoryId: catA.id,
        sku: 'SR-925-001',
        name: 'Silver Ring 925',
        defaultTouchX100: 92500,
        rateBasis: ProductRateBasis.perGram,
      ),
    );
    coinA = await productRepo.createProduct(
      businessId: bizA.business.id,
      input: ProductInput(
        categoryId: catA.id,
        sku: 'SC-999-010',
        name: 'Silver Gift Coin',
        defaultTouchX100: 99900,
        rateBasis: ProductRateBasis.perPiece,
        defaultUnit: ProductUnit.piece,
        weightBasis: ProductWeightBasis.quantityOnly,
      ),
    );
    ringB = await productRepo.createProduct(
      businessId: bizB.business.id,
      input: ProductInput(
        categoryId: catB.id,
        sku: 'SR-925-001',
        name: 'Beta Ring',
      ),
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  group('Migration v2 -> v3 upgrade', () {
    test('upgrades existing Phase 2 DB cleanly without data loss', () async {
      final v2Db = await AppDatabase.openInMemory(
        customMigrations: const [MigrationV1(), MigrationV2()],
        targetVersion: 2,
      );
      addTearDown(v2Db.close);

      final s = SqliteAppSettingsRepository(v2Db.db);
      final bRepo = SqliteBusinessRepository(v2Db.db, s);
      final cRepo = SqliteCustomerRepository(v2Db.db);
      final legacy = await bRepo.createLocalBusinessWithOwner(
        const CreateBusinessInput(
          businessName: 'Legacy Silver',
          ownerName: 'Owner',
          deviceCode: 'W1',
          deviceName: 'PC',
          platform: DevicePlatform.windows,
        ),
      );
      await cRepo.createCustomer(
        businessId: legacy.business.id,
        input: const CustomerInput(name: 'Old Buyer', phone: '9829099999'),
      );

      await AppDatabase.runMigrations(
        v2Db.db,
        fromVersion: 2,
        toVersion: 3,
        migrationList: const [MigrationV1(), MigrationV2(), MigrationV3()],
      );

      final applied = await v2Db.appliedMigrations();
      expect(applied.map((r) => r['version']), [1, 2, 3]);
      final customers = await cRepo.listCustomers(
        businessId: legacy.business.id,
      );
      expect(customers.length, 1);
      expect(customers.first.name, 'Old Buyer');
    });
  });

  group('Silver rate management', () {
    test(
      'calculates markup & separate fine silver rate accurately, handles stale & manual provider',
      () async {
        const provider = ManualOnlyRateProvider();
        expect(provider.isAvailable, isFalse);
        expect(await provider.fetchLatestRate(), isNull);

        final oldTime = DateTime.now().toUtc().subtract(
          const Duration(hours: 20),
        );
        final rate1 = await rateRepo.addRate(
          businessId: bizA.business.id,
          input: CreateSilverRateInput(
            rateValue: RatePerKgPaise.parse('150000').paisePerKg,
            inputUnit: RateInputUnit.kg,
            source: 'Manual Desk',
            effectiveAt: oldTime,
            markupPctX10000: 20000, // 2% selling markup
            fineDeductionPctX10000: 20000, // 2% fine deduction (separate!)
            fineDeductionBasis: FineDeductionBasis.rate,
            roundingMode: RoundingMode.halfUp,
          ),
        );

        expect(rate1.baseRatePaisePerKg, 15000000);
        expect(rate1.sellingRatePaisePerKg, 15300000); // ₹153,000/kg
        expect(rate1.fineRatePaisePerKg, 14700000); // ₹147,000/kg (separate!)

        final staleSummary = await rateRepo.getDashboardSummary(
          businessId: bizA.business.id,
          staleThresholdHours: 12,
        );
        expect(staleSummary.freshness, RateFreshnessStatus.stale);

        // Update rate to ₹200,000/kg -> previous rate preserved & superseded
        final rate2 = await rateRepo.addRate(
          businessId: bizA.business.id,
          input: CreateSilverRateInput(
            rateValue: RatePerKgPaise.parse('200000').paisePerKg,
            inputUnit: RateInputUnit.kg,
            source: 'Bullion Desk',
            effectiveAt: DateTime.now().toUtc(),
            markupPctX10000: 20000,
            fineDeductionPctX10000: 20000,
            fineDeductionBasis: FineDeductionBasis.rate,
            roundingMode: RoundingMode.halfUp,
          ),
        );
        expect(rate2.sellingRatePaisePerKg, 20400000);

        final history = await rateRepo.listHistory(
          businessId: bizA.business.id,
        );
        expect(history.length, 2);
        expect(
          history.any((r) => r.id == rate1.id && r.status == 'superseded'),
          isTrue,
        );

        // Immutability triggers block DELETE & business value UPDATE
        expect(
          () => appDb.db.delete(
            'silver_rates',
            where: 'id = ?',
            whereArgs: [rate1.id],
          ),
          throwsA(isA<DatabaseException>()),
        );
        expect(
          () => appDb.db.update(
            'silver_rates',
            {'base_rate_paise_per_kg': 9999999},
            where: 'id = ?',
            whereArgs: [rate1.id],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // Sync metadata update MUST succeed
        final syncedCount = await appDb.db.update(
          'silver_rates',
          {
            'sync_status': 'synced',
            'server_updated_at': '2026-12-22T15:00:00Z',
          },
          where: 'id = ?',
          whereArgs: [rate1.id],
        );
        expect(syncedCount, 1);

        // Correction requires reason
        expect(
          () => rateRepo.addRate(
            businessId: bizA.business.id,
            input: CreateSilverRateInput(
              rateValue: RatePerKgPaise.parse('199500').paisePerKg,
              inputUnit: RateInputUnit.kg,
              source: 'Correction',
              effectiveAt: DateTime.now().toUtc(),
              markupPctX10000: 20000,
              fineDeductionPctX10000: 0,
              fineDeductionBasis: FineDeductionBasis.none,
              roundingMode: RoundingMode.halfUp,
              entryType: RateEntryType.correction,
              replacesRateId: rate2.id,
            ),
          ),
          throwsArgumentError,
        );

        // Gram input conversion check
        final gramCalc = RateCalculator.computeBreakdown(
          rateValue: RateMicroInrPerG.parse('153').microInrPerG,
          inputUnit: RateInputUnit.g,
          markup: PercentageX10000.zero,
          fineDeduction: PercentageX10000.zero,
          fineDeductionBasis: FineDeductionBasis.none,
        );
        expect(gramCalc.basePerKg.paisePerKg, 15300000);
      },
    );
  });

  group('Wholesale orders, rate locking & critical regression', () {
    test(
      'CRITICAL REGRESSION: confirmed order stays at ₹153,000/kg (2%) after rate changes to ₹200,000/kg and markup changes to 3%',
      () async {
        final rate1 = await rateRepo.addRate(
          businessId: bizA.business.id,
          input: CreateSilverRateInput(
            rateValue: RatePerKgPaise.parse('150000').paisePerKg,
            inputUnit: RateInputUnit.kg,
            source: 'Manual',
            effectiveAt: DateTime.now().toUtc(),
            markupPctX10000: 20000, // 2%
            fineDeductionPctX10000: 0,
            fineDeductionBasis: FineDeductionBasis.none,
            roundingMode: RoundingMode.halfUp,
          ),
        );

        // Create & confirm 5 kg silver ring order
        final order = await orderRepo.createOrder(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          confirmImmediately: true,
          input: OrderInput(
            customerId: custA.id,
            orderDate: DateTime.utc(2026, 12, 22),
            ratePolicy: OrderRatePolicy.atOrderConfirmation,
            silverRateId: rate1.id,
            baseRatePaisePerKg: rate1.baseRatePaisePerKg,
            markupPctX10000: rate1.markupPctX10000,
            fineRateMicroInrPerG: rate1.fineRateMicroInrPerG,
            rateSource: rate1.source,
            rateEffectiveAt: DateTime.parse(rate1.effectiveAt),
            roundingMode: RoundingMode.halfUp,
            items: [
              OrderLineInput(
                productId: ringA.id,
                quantity: 500,
                grossWeightMg: WeightMg.parseKilograms('5').milligrams,
                touchX100: 92500,
                pricingBasis: ProductRateBasis.perGram,
              ),
            ],
          ),
        );

        expect(order.status, OrderStatus.confirmed);
        expect(order.orderNumber, 'ORD-2627-W1-0001');
        expect(order.lockNumber, 'RLK-ORD-2627-W1-0001');
        expect(order.appliedSellingRatePaisePerKg, 15300000); // ₹153,000/kg
        expect(order.appliedMarkupPctX10000, 20000); // 2%
        expect(
          order.orderTotalPaise,
          76500000,
        ); // 5 kg * ₹153,000 = ₹7,65,000.00

        // Now market rate rises to ₹200,000/kg AND business markup changes to 3%
        await businessRepo.updateBusinessAndSettings(
          businessId: bizA.business.id,
          profileId: bizA.profile.id,
          input: const UpdateBusinessSettingsInput(
            businessName: 'Alpha Silver Manufacturers',
            ownerName: 'Rajesh Mehta',
            invoicePrefix: 'INV',
            defaultPaymentTermsDays: 0,
            invoiceNumberIncludeFy: true,
            gstEnabled: false,
            defaultGstRatePctX10000: 0,
            defaultWeightUnit: 'g',
            defaultSilverMarkupPctX10000: 30000, // 3%
            roundingMode: RoundingMode.halfUp,
            invoiceTotalRounding: 'none',
            manualRateFallbackEnabled: true,
            defaultFineDeductionPctX10000: 0,
            defaultFineDeductionBasis: FineDeductionBasis.none,
            defaultFineValuationMode: FineValuationMode.formula,
            defaultMakingChargeMethod: 'per_gram',
            defaultMakingChargePaise: 0,
            defaultWastageMethod: 'none',
            defaultWastagePctX10000: 0,
            staleRateThresholdHours: 12,
            customerSpecificPricingEnabled: false,
          ),
        );
        await rateRepo.addRate(
          businessId: bizA.business.id,
          input: CreateSilverRateInput(
            rateValue: RatePerKgPaise.parse('200000').paisePerKg,
            inputUnit: RateInputUnit.kg,
            source: 'Manual',
            effectiveAt: DateTime.now().toUtc(),
            markupPctX10000: 30000, // 3% -> ₹206,000/kg
            fineDeductionPctX10000: 0,
            fineDeductionBasis: FineDeductionBasis.none,
            roundingMode: RoundingMode.halfUp,
          ),
        );

        // Reopen original confirmed order -> UNCHANGED!
        final reloaded = await orderRepo.getOrderById(
          businessId: bizA.business.id,
          orderId: order.id,
        );
        expect(reloaded!.appliedSellingRatePaisePerKg, 15300000);
        expect(reloaded.appliedMarkupPctX10000, 20000);
        expect(reloaded.orderTotalPaise, 76500000);

        // Confirmed order snapshot cannot be deleted or mutated via SQLite
        expect(
          () =>
              appDb.db.delete('orders', where: 'id = ?', whereArgs: [order.id]),
          throwsA(isA<DatabaseException>()),
        );
        expect(
          () => appDb.db.update(
            'orders',
            {'applied_selling_rate_paise_per_kg': 20600000},
            where: 'id = ?',
            whereArgs: [order.id],
          ),
          throwsA(isA<DatabaseException>()),
        );
        expect(
          () => appDb.db.update(
            'order_items',
            {'line_total_paise': 999999},
            where: 'order_id = ?',
            whereArgs: [order.id],
          ),
          throwsA(isA<DatabaseException>()),
        );
      },
    );

    test(
      'supports multi-product draft edit, confirm, manual override audit, cancel, and cross-business blocking',
      () async {
        final rate = await rateRepo.addRate(
          businessId: bizA.business.id,
          input: CreateSilverRateInput(
            rateValue: RatePerKgPaise.parse('150000').paisePerKg,
            inputUnit: RateInputUnit.kg,
            source: 'Manual',
            effectiveAt: DateTime.now().toUtc(),
            markupPctX10000: 20000,
            fineDeductionPctX10000: 0,
            fineDeductionBasis: FineDeductionBasis.none,
            roundingMode: RoundingMode.halfUp,
          ),
        );

        // Manual override without reason must fail
        expect(
          () => orderRepo.createOrder(
            businessId: bizA.business.id,
            deviceCode: 'W1',
            includeFiscalYear: true,
            confirmImmediately: false,
            input: OrderInput(
              customerId: custA.id,
              orderDate: DateTime.utc(2026, 12, 22),
              ratePolicy: OrderRatePolicy.manualLock,
              silverRateId: rate.id,
              baseRatePaisePerKg: rate.baseRatePaisePerKg,
              markupPctX10000: rate.markupPctX10000,
              rateSource: 'Manual Override',
              rateEffectiveAt: DateTime.now().toUtc(),
              roundingMode: RoundingMode.halfUp,
              isManualRateOverride: true,
              overrideSellingRatePaisePerKg: 15100000,
              items: [
                OrderLineInput(
                  productId: ringA.id,
                  quantity: 10,
                  grossWeightMg: 100000,
                  pricingBasis: ProductRateBasis.perGram,
                ),
              ],
            ),
          ),
          throwsArgumentError,
        );

        // Create draft with weight-based ring + quantity-based coin
        final draft = await orderRepo.createOrder(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          confirmImmediately: false,
          input: OrderInput(
            customerId: custA.id,
            orderDate: DateTime.utc(2026, 12, 22),
            ratePolicy: OrderRatePolicy.manualLock,
            silverRateId: rate.id,
            baseRatePaisePerKg: rate.baseRatePaisePerKg,
            markupPctX10000: rate.markupPctX10000,
            rateSource: 'Manual Override',
            rateEffectiveAt: DateTime.now().toUtc(),
            roundingMode: RoundingMode.halfUp,
            isManualRateOverride: true,
            overrideSellingRatePaisePerKg: 15200000, // ₹152/g
            rateOverrideReason: 'Agreed wholesale discount',
            items: [
              OrderLineInput(
                productId: ringA.id,
                quantity: 10,
                grossWeightMg: 1000000, // 1,000 g * ₹152/g = ₹152,000.00
                touchX100: 92500,
                pricingBasis: ProductRateBasis.perGram,
              ),
              OrderLineInput(
                productId: coinA.id,
                quantity: 5,
                grossWeightMg: 0,
                unitPricePaise: 200000, // 5 * ₹2,000 = ₹10,000.00
                pricingBasis: ProductRateBasis.perPiece,
              ),
            ],
          ),
        );
        expect(draft.status, OrderStatus.draft);
        expect(draft.orderTotalPaise, 16200000); // ₹1,62,000.00

        final confirmed = await orderRepo.confirmOrder(
          businessId: bizA.business.id,
          orderId: draft.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
        );
        expect(confirmed.status, OrderStatus.confirmed);
        expect(confirmed.isRateLocked, isTrue);

        // Cancel requires reason
        expect(
          () => orderRepo.cancelOrder(
            businessId: bizA.business.id,
            orderId: confirmed.id,
            reason: '   ',
          ),
          throwsArgumentError,
        );

        final cancelled = await orderRepo.cancelOrder(
          businessId: bizA.business.id,
          orderId: confirmed.id,
          reason: 'Customer postponed bulk order',
        );
        expect(cancelled.status, OrderStatus.cancelled);
        expect(
          cancelled.statusHistory.length,
          3,
        ); // draft -> confirmed -> cancelled

        // Cross-business customer / product references rejected
        expect(
          () => orderRepo.createOrder(
            businessId: bizA.business.id,
            deviceCode: 'W1',
            includeFiscalYear: true,
            confirmImmediately: false,
            input: OrderInput(
              customerId: custB.id,
              orderDate: DateTime.utc(2026, 12, 22),
              ratePolicy: OrderRatePolicy.atOrderConfirmation,
              baseRatePaisePerKg: 15000000,
              markupPctX10000: 0,
              rateSource: 'Manual',
              rateEffectiveAt: DateTime.now().toUtc(),
              roundingMode: RoundingMode.halfUp,
              items: [
                OrderLineInput(
                  productId: ringA.id,
                  quantity: 1,
                  grossWeightMg: 10000,
                  pricingBasis: ProductRateBasis.perGram,
                ),
              ],
            ),
          ),
          throwsArgumentError,
        );
        expect(
          () => orderRepo.createOrder(
            businessId: bizA.business.id,
            deviceCode: 'W1',
            includeFiscalYear: true,
            confirmImmediately: false,
            input: OrderInput(
              customerId: custA.id,
              orderDate: DateTime.utc(2026, 12, 22),
              ratePolicy: OrderRatePolicy.atOrderConfirmation,
              baseRatePaisePerKg: 15000000,
              markupPctX10000: 0,
              rateSource: 'Manual',
              rateEffectiveAt: DateTime.now().toUtc(),
              roundingMode: RoundingMode.halfUp,
              items: [
                OrderLineInput(
                  productId: ringB.id,
                  quantity: 1,
                  grossWeightMg: 10000,
                  pricingBasis: ProductRateBasis.perGram,
                ),
              ],
            ),
          ),
          throwsArgumentError,
        );

        // Override audit log recorded
        final overrideAudits = await appDb.db.query(
          'audit_logs',
          where: "business_id = ? AND action = 'order.manual_rate_override'",
          whereArgs: [bizA.business.id],
        );
        expect(overrideAudits.length, 1);
      },
    );
  });
}
