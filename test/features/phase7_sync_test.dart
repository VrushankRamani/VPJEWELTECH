import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:silvershop_management/core/database/app_database.dart';
import 'package:silvershop_management/core/database/local_mutation_recorder.dart';
import 'package:silvershop_management/core/database/migrations/migration_v1.dart';
import 'package:silvershop_management/core/database/migrations/migration_v2.dart';
import 'package:silvershop_management/core/database/migrations/migration_v3.dart';
import 'package:silvershop_management/core/database/migrations/migration_v4.dart';
import 'package:silvershop_management/core/database/migrations/migration_v5.dart';
import 'package:silvershop_management/core/database/migrations/migration_v6.dart';
import 'package:silvershop_management/core/database/migrations/migration_v7.dart';
import 'package:silvershop_management/core/security/supabase_config.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
import 'package:silvershop_management/core/sync/sync_engine.dart';
import 'package:silvershop_management/core/sync/sync_transport.dart';
import 'package:silvershop_management/features/billing/data/sqlite_invoice_repository.dart';
import 'package:silvershop_management/features/business_setup/data/sqlite_business_repository.dart';
import 'package:silvershop_management/features/customers/data/sqlite_customer_repository.dart';
import 'package:silvershop_management/features/fine_silver/data/sqlite_fine_silver_repository.dart';
import 'package:silvershop_management/features/inventory/data/sqlite_inventory_repository.dart';
import 'package:silvershop_management/features/ledger/data/sqlite_ledger_repository.dart';
import 'package:silvershop_management/features/manufacturing/data/sqlite_manufacturing_repository.dart';
import 'package:silvershop_management/features/orders/data/sqlite_order_repository.dart';
import 'package:silvershop_management/features/payments/data/sqlite_payment_repository.dart';
import 'package:silvershop_management/features/products/data/sqlite_product_repository.dart';
import 'package:silvershop_management/features/returns/data/sqlite_returns_repository.dart';
import 'package:silvershop_management/shared/models/finance.dart';
import 'package:silvershop_management/shared/models/invoice.dart';
import 'package:silvershop_management/shared/models/manufacturing.dart';
import 'package:silvershop_management/shared/models/product.dart';
import 'package:silvershop_management/shared/models/returns.dart';
import 'package:silvershop_management/shared/models/stock_movement.dart';
import 'package:silvershop_management/shared/repositories/business_repository.dart';
import 'package:silvershop_management/shared/repositories/customer_repository.dart';
import 'package:silvershop_management/shared/repositories/product_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeSyncTransport implements SyncTransport {
  _FakeSyncTransport({this.probeOk = true});

  bool probeOk;
  bool failNextPush = false;
  bool commitThenTimeoutNextPush = false;

  final List<SyncOutboxItem> receivedPushes = [];
  final Map<String, Map<String, Object?>> committedByIdempotencyKey = {};
  final Map<String, List<SyncPullRecord>> pullFixture = {};
  final List<String> pulledBusinessIds = [];
  final Map<String, SyncPushResult> forcedResultsByEntityId = {};

  @override
  Future<bool> probeBackend() async => probeOk;

  @override
  Future<SyncPushResult> pushMutation(SyncOutboxItem item) async {
    receivedPushes.add(item);

    final forced = forcedResultsByEntityId.remove(item.entityId);
    if (forced != null) return forced;

    if (failNextPush) {
      failNextPush = false;
      return const SyncPushResult.failed('Network timeout');
    }

    if (committedByIdempotencyKey.containsKey(item.idempotencyKey)) {
      return const SyncPushResult.duplicateIgnored();
    }

    committedByIdempotencyKey[item.idempotencyKey] = item.payload;

    if (commitThenTimeoutNextPush) {
      commitThenTimeoutNextPush = false;
      // Server committed, client saw timeout before confirmation (`OFF-06`).
      throw Exception('Simulated timeout after server commit');
    }

    return const SyncPushResult.synced();
  }

  @override
  Future<List<SyncPullRecord>> pullChanges({
    required String businessId,
    required String entityType,
    String? sinceIso,
  }) async {
    pulledBusinessIds.add(businessId);
    final rows = pullFixture[entityType] ?? const [];
    return rows.where((r) {
      if (sinceIso != null && r.serverUpdatedAt.compareTo(sinceIso) <= 0) {
        return false;
      }
      return true;
    }).toList();
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('SupabaseConfig safety', () {
    test('unconfigured local mode and service_role guard', () {
      const empty = SupabaseConfig(url: '', anonKey: '');
      expect(empty.isConfigured, isFalse);

      const valid = SupabaseConfig(
        url: 'https://demo.supabase.co',
        anonKey: 'anon-public-key',
      );
      expect(valid.isConfigured, isTrue);
      expect(valid.isSafeClientKey, isTrue);

      const unsafe = SupabaseConfig(
        url: 'https://demo.supabase.co',
        anonKey: 'eyJ_service_role_secret',
      );
      expect(unsafe.isSafeClientKey, isFalse);

      const unsafeNewSecret = SupabaseConfig(
        url: 'https://demo.supabase.co',
        anonKey: 'sb_secret_live_example',
      );
      expect(unsafeNewSecret.isSafeClientKey, isFalse);

      const validPublishable = SupabaseConfig(
        url: 'https://demo.supabase.co',
        anonKey: 'sb_publishable_public_example',
      );
      expect(validPublishable.isConfigured, isTrue);
      expect(validPublishable.isSafeClientKey, isTrue);
    });

    test(
      'Legacy business_members outbox entry is skipped cleanly without calling pushMutation',
      () async {
        final dir = await Directory.systemTemp.createTemp('silver_p7_bm_');
        addTearDown(() async {
          if (dir.existsSync()) await dir.delete(recursive: true);
        });
        final db = await AppDatabase.openAtPath(
          p.join(dir.path, 'bm.db'),
          enableWal: true,
        );
        addTearDown(db.close);

        final idGen = IdGenerator();
        const clock = AppClock();
        final recorder = LocalMutationRecorder(
          idGenerator: idGen,
          clock: clock,
        );
        final bizRepo = SqliteBusinessRepository(
          database: db,
          idGenerator: idGen,
          clock: clock,
          mutationRecorder: recorder,
        );
        final engine = SyncEngine(
          database: db,
          idGenerator: idGen,
          clock: clock,
          mutationRecorder: recorder,
        );

        final biz = await bizRepo.createBusiness(
          const CreateBusinessInput(
            businessName: 'PV silver',
            ownerName: 'Owner',
          ),
        );

        // Simulate legacy outbox row from pre-fix local business creation.
        await db.transaction((txn) async {
          await recorder.enqueueOutbox(
            txn,
            businessId: biz.id,
            entityType: 'business_members',
            entityId: idGen.newId(),
            operation: 'insert',
            payload: {'business_id': biz.id, 'role': 'owner'},
          );
        });

        final transport = _FakeSyncTransport(probeOk: true);
        final report = await engine.syncBusiness(
          businessId: biz.id,
          transport: transport,
          pullEntities: const [],
        );

        expect(report.failedCount, 0);
        expect(
          transport.receivedPushes.any(
            (e) => e.entityType == 'business_members',
          ),
          isFalse,
        );
        expect(
          transport.receivedPushes.any((e) => e.entityType == 'businesses'),
          isTrue,
        );
        expect(
          transport.receivedPushes.any(
            (e) => e.entityType == 'business_settings',
          ),
          isTrue,
        );
      },
    );
  });

  test(
    'v6 -> v7 migration preserves Phase 1-6 data and adds sync_cursors',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('silver_p7_mig_');
      final dbPath = p.join(tempDir.path, 'phase7.db');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });

      final dbV6 = await AppDatabase.openAtPath(
        dbPath,
        migrations: const [
          MigrationV1(),
          MigrationV2(),
          MigrationV3(),
          MigrationV4(),
          MigrationV5(),
          MigrationV6(),
        ],
        enableWal: false,
      );
      await dbV6.raw.insert('businesses', {
        'id': 'biz-1',
        'name': 'Seed Silver',
        'is_active': 1,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });
      await dbV6.raw.insert('customers', {
        'id': 'cust-1',
        'business_id': 'biz-1',
        'business_name': 'Jaipur Jewels',
        'opening_balance_paise': 250000,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });
      await dbV6.close();

      final dbV7 = await AppDatabase.openAtPath(
        dbPath,
        migrations: const [
          MigrationV1(),
          MigrationV2(),
          MigrationV3(),
          MigrationV4(),
          MigrationV5(),
          MigrationV6(),
          MigrationV7(),
        ],
        enableWal: false,
      );
      addTearDown(() async => dbV7.close());

      expect(await dbV7.raw.getVersion(), 7);
      final customers = await dbV7.raw.query('customers');
      expect(customers, hasLength(1));
      expect(customers.first['business_name'], 'Jaipur Jewels');

      final cursorsTable = await dbV7.raw.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'sync_cursors'",
      );
      expect(cursorsTable, hasLength(1));
    },
  );

  test(
    'OFF-02 to OFF-06: offline pending persists, probe failure backs off, timeout retry causes zero duplicates',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('silver_p7_sync_');
      final dbPath = p.join(tempDir.path, 'sync.db');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });

      final idGen = IdGenerator();
      const clock = AppClock();
      final recorder = LocalMutationRecorder(idGenerator: idGen, clock: clock);

      // Session 1: Create business & customer offline, then close DB.
      final db1 = await AppDatabase.openAtPath(dbPath, enableWal: false);
      final bizRepo1 = SqliteBusinessRepository(
        database: db1,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final biz = await bizRepo1.createBusiness(
        const CreateBusinessInput(
          businessName: 'Alpha Works',
          ownerName: 'Owner',
        ),
      );
      final custRepo1 = SqliteCustomerRepository(
        database: db1,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final cust = await custRepo1.createCustomer(
        CustomerInput(
          businessId: biz.id,
          businessName: 'Royal Traders',
          phone: '9876543210',
        ),
      );
      await db1.close();

      // Session 2: Reopen DB — rows must still be pending (`OFF-02`–`OFF-03`).
      final db2 = await AppDatabase.openAtPath(dbPath, enableWal: false);
      addTearDown(() async => db2.close());

      final engine = SyncEngine(
        database: db2,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
        baseBackoffSeconds: 60,
      );

      final pendingBefore = await db2.raw.query(
        'sync_outbox',
        where: "business_id = ? AND status = 'pending'",
        whereArgs: [biz.id],
      );
      expect(pendingBefore.length, greaterThanOrEqualTo(3));

      // OFF-05: Backend probe fails (paused/offline) -> nothing marked synced.
      final transport = _FakeSyncTransport(probeOk: false);
      final pausedReport = await engine.syncBusiness(
        businessId: biz.id,
        transport: transport,
        pullEntities: const [],
      );
      expect(pausedReport.probed, isFalse);
      expect(transport.receivedPushes, isEmpty);

      // OFF-05: Push failure increments retry_count & sets next_retry_at backoff.
      transport
        ..probeOk = true
        ..failNextPush = true;
      final failReport = await engine.syncBusiness(
        businessId: biz.id,
        transport: transport,
        pullEntities: const [],
      );
      expect(failReport.failedCount, 1);
      final failedRows = await db2.raw.query(
        'sync_outbox',
        where: "business_id = ? AND status = 'failed'",
        whereArgs: [biz.id],
      );
      expect(failedRows, hasLength(1));
      expect(failedRows.first['retry_count'], 1);
      expect(failedRows.first['next_retry_at'], isNotNull);

      // OFF-06: Commit on server then throw timeout; retry with same idempotency key.
      transport.commitThenTimeoutNextPush = true;
      final timeoutReport = await engine.syncBusiness(
        businessId: biz.id,
        transport: transport,
        pullEntities: const [],
        ignoreBackoff: true,
      );
      expect(timeoutReport.failedCount, 1);

      final retryReport = await engine.syncBusiness(
        businessId: biz.id,
        transport: transport,
        pullEntities: const [],
        ignoreBackoff: true,
      );
      expect(retryReport.failedCount, 0);
      expect(retryReport.duplicateCount, 1);
      expect(
        transport.committedByIdempotencyKey.length,
        pendingBefore.length,
      ); // zero duplicates

      // Customer row is now marked synced after explicit confirmation (`OFF-04`).
      final custAfter = await db2.raw.query(
        'customers',
        where: 'id = ?',
        whereArgs: [cust.id],
      );
      expect(custAfter.first['sync_status'], 'synced');
    },
  );

  test(
    'OFF-07 & SEC-05: conflict preserves both payloads, resolves with audit log, and isolates businesses',
    () async {
      final db = await AppDatabase.openAtPath(
        inMemoryDatabasePath,
        enableWal: false,
      );
      addTearDown(() async => db.close());

      final idGen = IdGenerator();
      const clock = AppClock();
      final recorder = LocalMutationRecorder(idGenerator: idGen, clock: clock);
      final bizRepo = SqliteBusinessRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final bizA = await bizRepo.createBusiness(
        const CreateBusinessInput(businessName: 'Biz A', ownerName: 'Owner A'),
      );
      final bizB = await bizRepo.createBusiness(
        const CreateBusinessInput(businessName: 'Biz B', ownerName: 'Owner B'),
      );

      final custRepo = SqliteCustomerRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final custA = await custRepo.createCustomer(
        CustomerInput(
          businessId: bizA.id,
          businessName: 'Local Edit Name',
          phone: '9000000001',
        ),
      );
      await custRepo.createCustomer(
        CustomerInput(
          businessId: bizB.id,
          businessName: 'Business B Secret',
          phone: '9000000002',
        ),
      );

      final engine = SyncEngine(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final transport = _FakeSyncTransport(probeOk: true);

      // Push Business A only: Business B must NOT be pushed (`SEC-05`).
      // Simulate pull returning BOTH Business A diverged edit AND a Business B row.
      final serverCustA = Map<String, Object?>.from(custA.toMap())
        ..['business_name'] = 'Server Diverged Name'
        ..['version'] = 3
        ..['sync_status'] = 'synced';
      final rogueBizBRow = Map<String, Object?>.from(custA.toMap())
        ..['id'] = 'rogue-b'
        ..['business_id'] = bizB.id
        ..['business_name'] = 'Leaked From B';

      transport.pullFixture['customers'] = [
        SyncPullRecord(
          entityType: 'customers',
          entityId: custA.id,
          payload: serverCustA,
          serverUpdatedAt: '2026-12-22T10:00:00Z',
        ),
        SyncPullRecord(
          entityType: 'customers',
          entityId: 'rogue-b',
          payload: rogueBizBRow,
          serverUpdatedAt: '2026-12-22T10:01:00Z',
        ),
      ];

      // Force conflict on custA during push so we verify no silent overwrite.
      transport.forcedResultsByEntityId[custA.id] = SyncPushResult.conflict(
        reason: 'server_version_diverged',
        serverPayload: serverCustA,
      );

      final report = await engine.syncBusiness(
        businessId: bizA.id,
        transport: transport,
        pullEntities: const ['customers'],
      );
      expect(report.conflictCount, greaterThanOrEqualTo(1));

      // SEC-05: Business B rows were NOT pushed or injected into Business A.
      expect(
        transport.receivedPushes.every((p) => p.businessId == bizA.id),
        isTrue,
      );
      final rogueCheck = await db.raw.query(
        'customers',
        where: 'id = ?',
        whereArgs: ['rogue-b'],
      );
      expect(rogueCheck, isEmpty);

      // OFF-07: Conflict preserved both payloads; local row NOT silently overwritten.
      final conflicts = await engine.listConflicts(bizA.id, openOnly: true);
      expect(conflicts, isNotEmpty);
      final c = conflicts.first;
      expect(c.localPayload['business_name'], 'Local Edit Name');
      expect(c.serverPayload['business_name'], 'Server Diverged Name');

      final localCust = await db.raw.query(
        'customers',
        where: 'id = ?',
        whereArgs: [custA.id],
      );
      expect(localCust.first['business_name'], 'Local Edit Name');
      expect(localCust.first['sync_status'], 'conflict');

      // Resolve via Accept Server with required audit notes.
      await engine.resolveConflict(
        businessId: bizA.id,
        conflictId: c.id,
        resolution: 'server',
        notes: 'Verified updated name with customer over phone',
        actorProfileId: 'owner-1',
      );
      final resolved = await db.raw.query(
        'customers',
        where: 'id = ?',
        whereArgs: [custA.id],
      );
      expect(resolved.first['business_name'], 'Server Diverged Name');
      expect(resolved.first['sync_status'], 'synced');

      final audits = await db.raw.query(
        'audit_logs',
        where: "business_id = ? AND action = 'sync_conflict_resolved_server'",
        whereArgs: [bizA.id],
      );
      expect(audits, hasLength(1));
      expect(
        jsonDecode(audits.first['after_json']! as String)['business_name'],
        'Server Diverged Name',
      );
    },
  );

  test(
    'All 8 child/audit tables enqueue parent-before-child in FIFO order, retry idempotently, and backfill cleanly',
    () async {
      final dir = await Directory.systemTemp.createTemp('silver_p7_8tbl_');
      addTearDown(() async {
        if (dir.existsSync()) await dir.delete(recursive: true);
      });
      final db = await AppDatabase.openAtPath(
        p.join(dir.path, 'eight_tables.db'),
        enableWal: true,
      );
      addTearDown(db.close);

      final idGen = IdGenerator();
      const clock = AppClock();
      final recorder = LocalMutationRecorder(idGenerator: idGen, clock: clock);
      final bizRepo = SqliteBusinessRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final custRepo = SqliteCustomerRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final prodRepo = SqliteProductRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final invRepo = SqliteInventoryRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final orderRepo = SqliteOrderRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final mfgRepo = SqliteManufacturingRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
        inventoryRepository: invRepo,
      );
      final fineRepo = SqliteFineSilverRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final billRepo = SqliteInvoiceRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
        inventoryRepository: invRepo,
      );
      final ledgerRepo = SqliteLedgerRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final payRepo = SqlitePaymentRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
        ledgerRepository: ledgerRepo,
      );
      final retRepo = SqliteReturnsRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
        inventoryRepository: invRepo,
        ledgerRepository: ledgerRepo,
      );
      final engine = SyncEngine(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );

      final biz = await bizRepo.createBusiness(
        const CreateBusinessInput(businessName: 'Sync Works', ownerName: 'O'),
      );
      final cust = await custRepo.createCustomer(
        CustomerInput(businessId: biz.id, businessName: 'Buyer A'),
      );
      final prod = await prodRepo.createProduct(
        ProductInput(
          businessId: biz.id,
          name: 'Ring 925',
          defaultUnit: ProductUnit.piece,
          defaultTouchScaled: 92500,
        ),
      );
      await invRepo.postMovement(
        PostStockMovementInput(
          businessId: biz.id,
          movementDate: '2026-12-23',
          stockBucket: StockBucket.rawSilver,
          movementType: StockMovementType.opening,
          direction: MovementDirection.stockIn,
          weightMg: 200000,
          touchScaled: 99900,
        ),
      );

      // 1. orders -> order_items
      final order = await orderRepo.createOrder(
        CreateOrderInput(
          businessId: biz.id,
          customerId: cust.id,
          orderDate: '2026-12-23',
          items: [
            OrderItemInput(
              productId: prod.id,
              quantity: 2,
              targetGrossWeightMg: 20000,
              touchScaled: 92500,
            ),
          ],
        ),
      );

      // 2. production_batches -> production_inputs & production_outputs
      await mfgRepo.createBatch(
        CreateBatchInput(
          businessId: biz.id,
          productionDate: '2026-12-23',
          orderId: order.id,
          completeImmediately: true,
          inputs: const [
            BatchInputLine(
              materialType: InputMaterialType.rawSilver,
              grossWeightMg: 20000,
              touchScaled: 99900,
            ),
          ],
          outputs: [
            BatchOutputLine(
              outputType: OutputMaterialType.finishedGoods,
              orderItemId: order.items.first.id,
              productId: prod.id,
              quantity: 2,
              grossWeightMg: 20000,
              touchScaled: 92500,
            ),
          ],
        ),
      );

      // 3. fine_silver_deposits & fine_silver_allocations -> fine_silver_movements
      final dep = await fineRepo.recordDeposit(
        RecordFineSilverDepositInput(
          businessId: biz.id,
          customerId: cust.id,
          grossWeightMg: 100000,
          touchScaled: 92500,
          agreedRateE4PerG: 1500000,
        ),
      );
      await fineRepo.allocateToOrder(
        AllocateFineSilverInput(
          businessId: biz.id,
          depositId: dep.id,
          orderId: order.id,
          consumedFineWeightMg: 20000,
        ),
      );

      // 4. invoices -> invoice_items
      final inv = await billRepo.createInvoice(
        CreateInvoiceInput(
          businessId: biz.id,
          customerId: cust.id,
          orderId: order.id,
          invoiceDate: '2026-12-23',
          isGstInvoice: true,
          gstMode: InvoiceGstMode.intraState,
          issueImmediately: true,
          items: [
            InvoiceItemInput(
              orderItemId: order.items.first.id,
              productId: prod.id,
              hsnCode: '7113',
              quantity: 2,
              grossWeightMg: 20000,
              touchScaled: 92500,
              baseRateE4PerG: 1500000,
              appliedRateE4PerG: 1500000,
              gstBps: 300,
            ),
          ],
        ),
      );

      // 5. payments -> payment_allocations
      await payRepo.recordPayment(
        RecordPaymentInput(
          businessId: biz.id,
          customerId: cust.id,
          paymentDate: '2026-12-23',
          amountPaise: 50000,
          method: PaymentMethod.cash,
          allocations: [
            PaymentAllocationInput(invoiceId: inv.id, allocatedPaise: 50000),
          ],
        ),
      );

      // 6. returns -> return_items (plus audit_logs automatically on all ops)
      await retRepo.createReturn(
        CreateReturnInput(
          businessId: biz.id,
          invoiceId: inv.id,
          returnDate: '2026-12-23',
          reasonCategory: ReturnReason.defect,
          items: [
            CreateReturnItemInput(
              invoiceItemId: inv.items.first.id,
              returnedQuantity: 1,
              returnedWeightMg: 10000,
            ),
          ],
        ),
      );

      final transport = _FakeSyncTransport(probeOk: true);
      final report = await engine.syncBusiness(
        businessId: biz.id,
        transport: transport,
        pullEntities: const [],
      );
      expect(report.failedCount, 0);

      final pushedTypes = transport.receivedPushes
          .map((e) => e.entityType)
          .toList();
      for (final expected in [
        'order_items',
        'production_inputs',
        'production_outputs',
        'fine_silver_movements',
        'invoice_items',
        'payment_allocations',
        'return_items',
        'audit_logs',
      ]) {
        expect(
          pushedTypes.contains(expected),
          isTrue,
          reason: 'Expected $expected to be pushed in sync_outbox',
        );
      }

      // Verify strict parent-before-child FIFO ordering.
      expect(
        pushedTypes.indexOf('orders'),
        lessThan(pushedTypes.indexOf('order_items')),
      );
      expect(
        pushedTypes.indexOf('production_batches'),
        lessThan(pushedTypes.indexOf('production_inputs')),
      );
      expect(
        pushedTypes.indexOf('production_batches'),
        lessThan(pushedTypes.indexOf('production_outputs')),
      );
      expect(
        pushedTypes.indexOf('fine_silver_deposits'),
        lessThan(pushedTypes.indexOf('fine_silver_movements')),
      );
      expect(
        pushedTypes.indexOf('fine_silver_allocations'),
        lessThan(pushedTypes.lastIndexOf('fine_silver_movements')),
      );
      expect(
        pushedTypes.indexOf('invoices'),
        lessThan(pushedTypes.indexOf('invoice_items')),
      );
      expect(
        pushedTypes.indexOf('payments'),
        lessThan(pushedTypes.indexOf('payment_allocations')),
      );
      expect(
        pushedTypes.indexOf('returns'),
        lessThan(pushedTypes.indexOf('return_items')),
      );

      // Verify idempotent retry (re-enqueueing same keys yields duplicate_ignored).
      final firstOrderItem = transport.receivedPushes.firstWhere(
        (e) => e.entityType == 'order_items',
      );
      final retryRes = await transport.pushMutation(firstOrderItem);
      expect(retryRes.outcome, SyncMutationOutcome.duplicateIgnored);

      // Simulate legacy local DB: wipe outbox & run backfillMissingChildRecords.
      await db.raw.delete(
        'sync_outbox',
        where: 'business_id = ?',
        whereArgs: [biz.id],
      );
      final firstBackfill = await engine.backfillMissingChildRecords(
        businessId: biz.id,
      );
      for (final table in [
        'order_items',
        'production_inputs',
        'production_outputs',
        'fine_silver_movements',
        'invoice_items',
        'payment_allocations',
        'return_items',
        'audit_logs',
      ]) {
        expect(
          firstBackfill[table],
          greaterThan(0),
          reason: 'Backfill should queue missing rows for $table',
        );
      }

      // Calling backfill a second time must be a strict no-op (idempotent).
      final secondBackfill = await engine.backfillMissingChildRecords(
        businessId: biz.id,
      );
      expect(secondBackfill, isEmpty);

      // Backfilled FIFO push must preserve parent-before-child ordering too.
      final transport2 = _FakeSyncTransport(probeOk: true);
      final backfillReport = await engine.syncBusiness(
        businessId: biz.id,
        transport: transport2,
        pullEntities: const [],
      );
      expect(backfillReport.failedCount, 0);
      final bTypes = transport2.receivedPushes
          .map((e) => e.entityType)
          .toList();
      expect(bTypes.indexOf('orders'), lessThan(bTypes.indexOf('order_items')));
      expect(
        bTypes.indexOf('invoices'),
        lessThan(bTypes.indexOf('invoice_items')),
      );
      expect(
        bTypes.indexOf('payments'),
        lessThan(bTypes.indexOf('payment_allocations')),
      );
      expect(
        bTypes.indexOf('returns'),
        lessThan(bTypes.indexOf('return_items')),
      );
      expect(
        bTypes.indexOf('production_batches'),
        lessThan(bTypes.indexOf('production_inputs')),
      );
      expect(
        bTypes.indexOf('fine_silver_deposits'),
        lessThan(bTypes.indexOf('fine_silver_movements')),
      );
    },
  );
}
