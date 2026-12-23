import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:silvershop_management/core/database/app_database.dart';
import 'package:silvershop_management/core/database/local_mutation_recorder.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/backup_service.dart';
import 'package:silvershop_management/core/services/csv_exporter.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
import 'package:silvershop_management/core/services/pdf_service.dart';
import 'package:silvershop_management/features/business_setup/data/sqlite_business_repository.dart';
import 'package:silvershop_management/features/customers/data/sqlite_customer_repository.dart';
import 'package:silvershop_management/features/reports/data/sqlite_reports_repository.dart';
import 'package:silvershop_management/shared/repositories/business_repository.dart';
import 'package:silvershop_management/shared/repositories/customer_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('CSV RFC 4180 escaping', () {
    test('quotes commas, double quotes, and newlines properly', () {
      final csv = CsvExporter.encode(
        headers: ['Customer', 'Notes', 'Total'],
        rows: [
          ['Alpha, "Sons" & Co.', 'Line 1\nLine 2', 'Rs. 1000.00'],
        ],
      );
      expect(
        csv,
        contains('"Alpha, ""Sons"" & Co.","Line 1\nLine 2",Rs. 1000.00'),
      );
    });
  });

  group('Backup & Restore (BK-01 to BK-05)', () {
    test(
      'WAL snapshot backup, SHA-256 tamper rejection, newer-schema rejection, pre-restore safety backup & clean restore',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('silver_p8_bk_');
        final dbPath = p.join(tempDir.path, 'live.db');
        final backupDir = Directory(p.join(tempDir.path, 'backups'));
        final safetyDir = Directory(p.join(tempDir.path, 'safety'));
        addTearDown(() async {
          if (tempDir.existsSync()) await tempDir.delete(recursive: true);
        });

        final idGen = IdGenerator();
        const clock = AppClock();
        final recorder = LocalMutationRecorder(
          idGenerator: idGen,
          clock: clock,
        );
        const backupService = BackupService(clock: clock);

        // Open real WAL-mode SQLite DB (cloud sync completely disabled -> BK-05).
        final db = await AppDatabase.openAtPath(dbPath, enableWal: true);
        final bizRepo = SqliteBusinessRepository(
          database: db,
          idGenerator: idGen,
          clock: clock,
          mutationRecorder: recorder,
        );
        final biz = await bizRepo.createBusiness(
          const CreateBusinessInput(
            businessName: 'Backup Test Works',
            ownerName: 'Owner',
            deviceSeriesCode: 'D1',
          ),
        );
        final custRepo = SqliteCustomerRepository(
          database: db,
          idGenerator: idGen,
          clock: clock,
          mutationRecorder: recorder,
        );
        await custRepo.createCustomer(
          CustomerInput(
            businessId: biz.id,
            businessName: 'Original Customer',
            phone: '9876543210',
          ),
        );

        // BK-01: Create WAL-safe backup container with manifest & SHA-256.
        final created = await backupService.createBackup(
          db,
          targetDirectory: backupDir,
        );
        expect(File(created.filePath).existsSync(), isTrue);
        expect(created.manifest.schemaVersion, AppDatabase.latestVersion);
        expect(created.manifest.businessCount, 1);
        expect(created.manifest.deviceSeriesCode, 'D1');

        // Mutate live DB after backup.
        await custRepo.createCustomer(
          CustomerInput(
            businessId: biz.id,
            businessName: 'Post-Backup Customer',
            phone: '9111111111',
          ),
        );

        // BK-03: Reject tampered SHA-256 checksum without touching live DB.
        final envelope =
            jsonDecode(utf8.decode(created.bytes)) as Map<String, dynamic>;
        final tamperedManifest = Map<String, dynamic>.from(
          envelope['manifest'] as Map<String, dynamic>,
        )..['sha256'] = 'deadbeef';
        final tamperedBytes = Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'manifest': tamperedManifest,
              'db_base64': envelope['db_base64'],
            }),
          ),
        );
        await expectLater(
          backupService.validateBackupBytes(tamperedBytes),
          throwsA(isA<BackupValidationException>()),
        );

        // BK-03: Reject unsupported newer schema_version.
        await expectLater(
          backupService.validateBackupBytes(
            created.bytes,
            maxSupportedSchemaVersion: 1,
          ),
          throwsA(isA<BackupValidationException>()),
        );

        // BK-03: Reject corrupt garbage bytes.
        await expectLater(
          backupService.validateBackupBytes(
            Uint8List.fromList(utf8.encode('not-json-at-all')),
          ),
          throwsA(isA<BackupValidationException>()),
        );

        // Live DB still intact with 2 customers after rejected restores.
        final beforeRestore = await custRepo.listCustomers(businessId: biz.id);
        expect(beforeRestore, hasLength(2));

        // BK-02 / BK-04: Restore valid backup -> creates pre-restore safety backup.
        final restored = await backupService.restoreBackup(
          currentDatabase: db,
          containerBytes: created.bytes,
          safetyBackupDirectory: safetyDir,
          overrideDeviceSeriesCode: 'D2',
        );
        addTearDown(() async => restored.restoredDatabase.close());

        expect(File(restored.safetyBackupPath).existsSync(), isTrue);
        final restoredCustRepo = SqliteCustomerRepository(
          database: restored.restoredDatabase,
          idGenerator: idGen,
          clock: clock,
          mutationRecorder: recorder,
        );
        final afterRestore = await restoredCustRepo.listCustomers(
          businessId: biz.id,
        );
        expect(afterRestore, hasLength(1));
        expect(afterRestore.first.businessName, 'Original Customer');

        final restoredBizRepo = SqliteBusinessRepository(
          database: restored.restoredDatabase,
          idGenerator: idGen,
          clock: clock,
          mutationRecorder: recorder,
        );
        expect(await restoredBizRepo.getDeviceSeriesCode(), 'D2');

        // Auto backup config & due check + retention pruning.
        await backupService.saveAutoBackupConfig(
          restored.restoredDatabase,
          const AutoBackupConfig(
            enabled: true,
            intervalDays: 1,
            retentionCount: 1,
          ),
        );
        final autoRes = await backupService.runAutoBackupIfDue(
          restored.restoredDatabase,
          targetDirectory: backupDir,
        );
        expect(autoRes, isNotNull);
        final secondSkip = await backupService.runAutoBackupIfDue(
          restored.restoredDatabase,
          targetDirectory: backupDir,
        );
        expect(secondSkip, isNull);
      },
    );
  });

  test(
    'All 9 reports isolate businesses and render valid %PDF- bytes',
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
        const CreateBusinessInput(businessName: 'Biz A', ownerName: 'A'),
      );
      final bizB = await bizRepo.createBusiness(
        const CreateBusinessInput(businessName: 'Biz B', ownerName: 'B'),
      );
      final custRepo = SqliteCustomerRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      await custRepo.createCustomer(
        CustomerInput(businessId: bizB.id, businessName: 'Secret B Buyer'),
      );

      final reportsRepo = SqliteReportsRepository(database: db);
      const pdfService = PdfService();

      for (final type in ReportType.values) {
        final report = await reportsRepo.generate(
          businessId: bizA.id,
          type: type,
        );
        expect(report.headers, isNotEmpty);
        for (final row in report.rows) {
          expect(row.join(' '), isNot(contains('Secret B Buyer')));
        }
        final pdfBytes = await pdfService.buildReportPdf(
          title: report.title,
          businessName: bizA.name,
          dateRangeLabel: report.dateRangeLabel,
          headers: report.headers,
          rows: report.rows,
          summary: report.summary,
          footnote: report.footnote,
        );
        expect(pdfBytes.length, greaterThan(100));
        expect(utf8.decode(pdfBytes.take(5).toList()), '%PDF-');
      }
    },
  );
}
