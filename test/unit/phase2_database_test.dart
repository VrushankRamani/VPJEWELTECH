import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vp_silver_wholesale/core/database/app_database.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v1.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v2.dart';
import 'package:vp_silver_wholesale/core/database/repositories/sqlite_app_settings_repository.dart';
import 'package:vp_silver_wholesale/features/business_setup/data/sqlite_business_repository.dart';
import 'package:vp_silver_wholesale/features/customers/data/sqlite_customer_repository.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_models.dart';
import 'package:vp_silver_wholesale/features/products/data/sqlite_product_repository.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_models.dart';
import 'package:vp_silver_wholesale/shared/models/business_models.dart';
import 'package:vp_silver_wholesale/shared/models/precision_values.dart';

void main() {
  late AppDatabase appDb;
  late SqliteBusinessRepository businessRepo;
  late SqliteCustomerRepository customerRepo;
  late SqliteProductRepository productRepo;
  late ActiveBusinessSummary bizA;
  late ActiveBusinessSummary bizB;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    final appSettings = SqliteAppSettingsRepository(appDb.db);
    businessRepo = SqliteBusinessRepository(appDb.db, appSettings);
    customerRepo = SqliteCustomerRepository(appDb.db);
    productRepo = SqliteProductRepository(appDb.db);

    bizA = await businessRepo.createLocalBusinessWithOwner(
      const CreateBusinessInput(
        businessName: 'Alpha Silver Co',
        ownerName: 'Rajesh Mehta',
        deviceCode: 'W1',
        deviceName: 'Alpha PC',
        platform: DevicePlatform.windows,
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
  });

  tearDown(() async {
    await appDb.close();
  });

  group('Migration v1 -> v2 upgrade & tenant FK safety', () {
    test('upgrades existing Phase 1 DB cleanly without data loss', () async {
      final v1Db = await AppDatabase.openInMemory(
        customMigrations: const [MigrationV1()],
        targetVersion: 1,
      );
      addTearDown(v1Db.close);

      final v1Settings = SqliteAppSettingsRepository(v1Db.db);
      final v1BizRepo = SqliteBusinessRepository(v1Db.db, v1Settings);
      final existing = await v1BizRepo.createLocalBusinessWithOwner(
        const CreateBusinessInput(
          businessName: 'Legacy Shop',
          ownerName: 'Owner',
          deviceCode: 'W1',
          deviceName: 'PC',
          platform: DevicePlatform.windows,
        ),
      );

      await AppDatabase.runMigrations(
        v1Db.db,
        fromVersion: 1,
        toVersion: 2,
        migrationList: const [MigrationV1(), MigrationV2()],
      );

      final applied = await v1Db.appliedMigrations();
      expect(applied.map((r) => r['version']), [1, 2]);

      final reloaded = await v1BizRepo.getSettings(existing.business.id);
      expect(reloaded, isNotNull);
      expect(reloaded!.defaultFineDeductionBasis, FineDeductionBasis.none);
      expect(reloaded.defaultFineValuationMode, FineValuationMode.formula);
      expect(reloaded.invoiceNumberIncludeFy, isTrue);
      expect(reloaded.manualRateFallbackEnabled, isTrue);
      expect(reloaded.defaultMakingChargePaise, 0);
      expect(reloaded.defaultWastagePctX10000, 0);
    });

    test(
      'composite FK blocks cross-business product category & ledger links',
      () async {
        final catB = await productRepo.createCategory(
          businessId: bizB.business.id,
          input: const ProductCategoryInput(name: 'Rings'),
        );
        final custB = await customerRepo.createCustomer(
          businessId: bizB.business.id,
          input: const CustomerInput(name: 'Cust B', phone: '9829000002'),
        );

        // Product in A cannot link to Category in B
        expect(
          () => productRepo.createProduct(
            businessId: bizA.business.id,
            input: ProductInput(
              categoryId: catB.id,
              sku: 'CROSS-1',
              name: 'Invalid Product',
            ),
          ),
          throwsA(isA<DatabaseException>()),
        );

        // Ledger entry in A cannot link to Customer in B
        expect(
          () => appDb.db.insert('ledger_entries', {
            'id': 'cross-led-1',
            'business_id': bizA.business.id,
            'customer_id': custB.id,
            'entry_date': '2026-12-22T00:00:00Z',
            'entry_type': 'adjustment',
            'debit_paise': 100,
            'credit_paise': 0,
            'source_type': 'test',
            'created_at': '2026-12-22T00:00:00Z',
            'sync_status': 'pending',
          }),
          throwsA(isA<DatabaseException>()),
        );
      },
    );

    test(
      'ledger_entries append-only triggers block DELETE & business UPDATE, allow sync metadata',
      () async {
        final cust = await customerRepo.createCustomer(
          businessId: bizA.business.id,
          input: const CustomerInput(
            name: 'Trigger Test',
            phone: '9829011111',
            openingBalancePaise: 500000,
          ),
        );
        final entries = await customerRepo.listLedgerEntries(
          businessId: bizA.business.id,
          customerId: cust.id,
        );
        expect(entries.length, 1);
        final entryId = entries.first.id;

        expect(
          () => appDb.db.delete(
            'ledger_entries',
            where: 'id = ?',
            whereArgs: [entryId],
          ),
          throwsA(isA<DatabaseException>()),
        );

        expect(
          () => appDb.db.update(
            'ledger_entries',
            {'debit_paise': 999999},
            where: 'id = ?',
            whereArgs: [entryId],
          ),
          throwsA(isA<DatabaseException>()),
        );

        final count = await appDb.db.update(
          'ledger_entries',
          {
            'sync_status': 'synced',
            'server_updated_at': '2026-12-22T15:00:00Z',
          },
          where: 'id = ?',
          whereArgs: [entryId],
        );
        expect(count, 1);
      },
    );
  });

  group('Customer management', () {
    test(
      'creates, edits, tracks opening balance via append-only reversal without double counting',
      () async {
        // Receivable ₹5,000.00
        final created = await customerRepo.createCustomer(
          businessId: bizA.business.id,
          input: const CustomerInput(
            name: 'Jodhpur Jewellers',
            contactPerson: 'Mahesh Soni',
            phone: '+91 98290 12345',
            gstin: '08abcde1234f1z5',
            city: 'Jodhpur',
            openingBalancePaise: 500000,
            creditLimitPaise: 20000000,
            paymentTermsDays: 15,
          ),
          actorProfileId: bizA.profile.id,
        );

        expect(created.outstandingPaise, 500000);
        expect(created.gstin, '08ABCDE1234F1Z5');
        expect(created.phoneNormalized, '919829012345');

        // Update opening balance to Advance ₹1,200.00 (-120000 paise)
        final updated = await customerRepo.updateCustomer(
          businessId: bizA.business.id,
          customerId: created.id,
          input: const CustomerInput(
            name: 'Jodhpur Jewellers Pvt Ltd',
            phone: '+91 98290 12345',
            gstin: '08ABCDE1234F1Z5',
            openingBalancePaise: -120000,
          ),
          actorProfileId: bizA.profile.id,
        );

        expect(updated.outstandingPaise, -120000);
        final ledger = await customerRepo.listLedgerEntries(
          businessId: bizA.business.id,
          customerId: created.id,
        );
        // 1 original opening + 1 reversal + 1 new opening = 3 immutable rows
        expect(ledger.length, 3);
        expect(ledger.map((e) => e.entryType), [
          'opening_balance',
          'reversal',
          'opening_balance',
        ]);

        // Delete must be blocked because ledger history exists
        expect(
          () => customerRepo.deleteIfUnused(
            businessId: bizA.business.id,
            customerId: created.id,
          ),
          throwsStateError,
        );

        // Soft deactivation keeps ledger intact
        final deactivated = await customerRepo.setCustomerActive(
          businessId: bizA.business.id,
          customerId: created.id,
          isActive: false,
        );
        expect(deactivated.isActive, isFalse);
        expect(deactivated.outstandingPaise, -120000);
      },
    );

    test(
      'detects duplicate phone and GSTIN, isolates businesses, sorts & filters',
      () async {
        final c1 = await customerRepo.createCustomer(
          businessId: bizA.business.id,
          input: const CustomerInput(
            name: 'Zeta Bullion',
            phone: '98290-12345',
            gstin: '08ABCDE1234F1Z5',
            openingBalancePaise: 100000,
          ),
        );
        final c2 = await customerRepo.createCustomer(
          businessId: bizA.business.id,
          input: const CustomerInput(
            name: 'Alpha Ornaments',
            phone: '+44 20 7946 0958', // international phone allowed
            openingBalancePaise: 900000,
          ),
        );

        final dupsPhone = await customerRepo.findDuplicates(
          businessId: bizA.business.id,
          phone: '98290 12345',
        );
        expect(dupsPhone.length, 1);
        expect(dupsPhone.first.matchedPhone, isTrue);
        expect(dupsPhone.first.customer.id, c1.id);

        final dupsGstin = await customerRepo.findDuplicates(
          businessId: bizA.business.id,
          phone: '0000000000',
          gstin: '08abcde1234f1z5',
        );
        expect(dupsGstin.length, 1);
        expect(dupsGstin.first.matchedGstin, isTrue);

        // Business B must not see Business A customers or duplicates
        expect(
          await customerRepo.listCustomers(businessId: bizB.business.id),
          isEmpty,
        );
        expect(
          await customerRepo.findDuplicates(
            businessId: bizB.business.id,
            phone: '98290-12345',
          ),
          isEmpty,
        );

        final byBalance = await customerRepo.listCustomers(
          businessId: bizA.business.id,
          sortOption: CustomerSortOption.balanceHigh,
        );
        expect(byBalance.map((c) => c.id), [c2.id, c1.id]);

        final searchGstin = await customerRepo.listCustomers(
          businessId: bizA.business.id,
          searchQuery: 'abcde1234',
        );
        expect(searchGstin.map((c) => c.id), [c1.id]);
      },
    );

    test(
      'allows deleting unused customer with zero ledger history and rejects invalid inputs',
      () async {
        final unused = await customerRepo.createCustomer(
          businessId: bizA.business.id,
          input: const CustomerInput(name: 'Temp Buyer', phone: '9876543210'),
        );
        await customerRepo.deleteIfUnused(
          businessId: bizA.business.id,
          customerId: unused.id,
        );
        expect(
          await customerRepo.getById(
            businessId: bizA.business.id,
            customerId: unused.id,
          ),
          isNull,
        );

        expect(
          () => customerRepo.createCustomer(
            businessId: bizA.business.id,
            input: const CustomerInput(name: '', phone: '9876543210'),
          ),
          throwsArgumentError,
        );
        expect(
          () => customerRepo.createCustomer(
            businessId: bizA.business.id,
            input: const CustomerInput(
              name: 'Bad GST',
              phone: '9876543210',
              gstin: 'INVALID',
            ),
          ),
          throwsArgumentError,
        );
        expect(
          () => customerRepo.createCustomer(
            businessId: bizA.business.id,
            input: const CustomerInput(name: 'Bad Phone', phone: '123'),
          ),
          throwsArgumentError,
        );
      },
    );
  });

  group('Product & category management', () {
    test(
      'enforces unique category & SKU per business while allowing same codes in another business',
      () async {
        final catA = await productRepo.createCategory(
          businessId: bizA.business.id,
          input: const ProductCategoryInput(name: 'Silver Rings'),
        );
        expect(
          () => productRepo.createCategory(
            businessId: bizA.business.id,
            input: const ProductCategoryInput(name: 'silver rings'),
          ),
          throwsArgumentError,
        );

        final catB = await productRepo.createCategory(
          businessId: bizB.business.id,
          input: const ProductCategoryInput(name: 'Silver Rings'),
        );
        expect(catB.id, isNot(catA.id));

        final prodA = await productRepo.createProduct(
          businessId: bizA.business.id,
          input: ProductInput(
            categoryId: catA.id,
            sku: 'sr-925-001',
            name: 'Classic Ring',
            defaultTouchX100: TouchX100.parse('925').value,
            defaultPieceWeightMg: WeightMg.parseGrams('12.500').milligrams,
            defaultUnit: ProductUnit.gram,
            rateBasis: ProductRateBasis.perGram,
          ),
        );

        // Duplicate normalized SKU rejected in Business A
        expect(
          () => productRepo.createProduct(
            businessId: bizA.business.id,
            input: ProductInput(
              categoryId: catA.id,
              sku: 'SR-925-001',
              name: 'Duplicate SKU Ring',
            ),
          ),
          throwsArgumentError,
        );

        // Allowed in Business B
        final prodB = await productRepo.createProduct(
          businessId: bizB.business.id,
          input: ProductInput(
            categoryId: catB.id,
            sku: 'SR-925-001',
            name: 'Beta Ring',
          ),
        );
        expect(prodB.businessId, bizB.business.id);

        // Category referenced by product cannot be permanently deleted
        expect(
          () => productRepo.deleteCategoryIfUnused(
            businessId: bizA.business.id,
            categoryId: catA.id,
          ),
          throwsStateError,
        );

        // Touch precision & out-of-range check
        expect(prodA.defaultTouchX100, 92500);
        expect(prodA.defaultPieceWeightMg, 12500);
        expect(
          () => productRepo.createProduct(
            businessId: bizA.business.id,
            input: ProductInput(
              categoryId: catA.id,
              sku: 'BAD-TOUCH',
              name: 'Bad Touch',
              defaultTouchX100: 100001,
            ),
          ),
          throwsArgumentError,
        );

        // Filter & deactivate
        await productRepo.setProductActive(
          businessId: bizA.business.id,
          productId: prodA.id,
          isActive: false,
        );
        expect(
          await productRepo.listProducts(
            businessId: bizA.business.id,
            categoryId: catA.id,
            statusFilter: ProductStatusFilter.active,
          ),
          isEmpty,
        );
        expect(
          (await productRepo.listProducts(
            businessId: bizA.business.id,
            categoryId: catA.id,
            statusFilter: ProductStatusFilter.inactive,
          )).map((p) => p.id),
          [prodA.id],
        );
      },
    );
  });

  group('Editable business settings & separation of markup vs deduction', () {
    test(
      'saves settings isolated per business, records audit/outbox, validates inputs',
      () async {
        final updated = await businessRepo.updateBusinessAndSettings(
          businessId: bizA.business.id,
          profileId: bizA.profile.id,
          input: const UpdateBusinessSettingsInput(
            businessName: 'Alpha Silver Manufacturers',
            ownerName: 'Rajesh Mehta',
            phone: '9829012345',
            email: 'alpha@example.com',
            city: 'Jaipur',
            state: 'Rajasthan',
            pinCode: '302001',
            gstin: '08abcde1234f1z5',
            invoicePrefix: 'ASM',
            invoiceFooterTerms: 'Subject to Jaipur jurisdiction.',
            defaultPaymentTermsDays: 30,
            invoiceNumberIncludeFy: true,
            gstEnabled: true,
            defaultGstRatePctX10000: 30000, // 3%
            defaultWeightUnit: 'kg',
            defaultSilverMarkupPctX10000: 20000, // 2%
            roundingMode: RoundingMode.halfUp,
            invoiceTotalRounding: 'none',
            manualRateFallbackEnabled: true,
            defaultFineDeductionPctX10000: 25000, // 2.5% (separate!)
            defaultFineDeductionBasis: FineDeductionBasis.finalValue,
            defaultFineValuationMode: FineValuationMode.formula,
            defaultMakingChargeMethod: 'per_gram',
            defaultMakingChargePaise: 1500, // ₹15/g
            defaultWastageMethod: 'percentage',
            defaultWastagePctX10000: 15000, // 1.5%
            staleRateThresholdHours: 6,
            defaultCreditLimitPaise: 50000000,
            customerSpecificPricingEnabled: true,
          ),
        );

        expect(updated.business.name, 'Alpha Silver Manufacturers');
        expect(updated.settings.invoicePrefix, 'ASM');
        expect(updated.settings.defaultSilverMarkupPctX10000, 20000);
        expect(updated.settings.defaultFineDeductionPctX10000, 25000);
        expect(
          updated.settings.defaultFineDeductionBasis,
          FineDeductionBasis.finalValue,
        );
        expect(updated.settings.defaultMakingChargePaise, 1500);
        expect(updated.settings.defaultWastagePctX10000, 15000);

        // Business B settings must remain untouched
        final settingsB = await businessRepo.getSettings(bizB.business.id);
        expect(settingsB!.invoicePrefix, 'INV');
        expect(settingsB.defaultSilverMarkupPctX10000, 0);
        expect(settingsB.defaultFineDeductionPctX10000, 0);

        // Markup calculation check with configured 2%
        final markup = PercentageX10000(
          updated.settings.defaultSilverMarkupPctX10000,
        );
        expect(
          RatePerKgPaise.parse('150000').applyMarkup(markup).paisePerKg,
          15300000,
        );
        expect(
          RatePerKgPaise.parse('200000').applyMarkup(markup).paisePerKg,
          20400000,
        );

        // Fine silver reference check (2% deduction on ₹138,750 = ₹135,975)
        final fineVal = RateMicroInrPerG.parse('150').valueForWeight(
          WeightMg.parseGrams('1000').fineWeight(TouchX100.parse('925')),
        );
        expect(fineVal.paise, 13875000);
        expect(
          fineVal.applyDeduction(PercentageX10000.parse('2')).paise,
          13597500,
        );

        // Audit log & outbox entries created
        final audits = await appDb.db.query(
          'audit_logs',
          where: "business_id = ? AND action = 'business.settings_updated'",
          whereArgs: [bizA.business.id],
        );
        expect(audits.length, 1);

        // Reject invalid settings
        expect(
          () => businessRepo.updateBusinessAndSettings(
            businessId: bizA.business.id,
            profileId: bizA.profile.id,
            input: const UpdateBusinessSettingsInput(
              businessName: 'Alpha',
              ownerName: 'Owner',
              invoicePrefix: 'INV',
              defaultPaymentTermsDays: 0,
              invoiceNumberIncludeFy: true,
              gstEnabled: false,
              defaultGstRatePctX10000: 0,
              defaultWeightUnit: 'g',
              defaultSilverMarkupPctX10000: -100,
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
              staleRateThresholdHours: 0,
              customerSpecificPricingEnabled: false,
            ),
          ),
          throwsArgumentError,
        );
      },
    );
  });
}
