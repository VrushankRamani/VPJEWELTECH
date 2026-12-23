import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../shared/repositories/app_settings_repository.dart';
import '../database/app_database.dart';

enum BackupKind {
  manual('manual', 'Manual'),
  auto('auto', 'Auto'),
  safety('safety', 'Safety');

  const BackupKind(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static BackupKind fromDbValue(String? value) {
    return BackupKind.values.firstWhere(
      (k) => k.dbValue == value,
      orElse: () => BackupKind.manual,
    );
  }
}

final class BackupValidationResult {
  const BackupValidationResult({
    required this.isValid,
    required this.message,
    this.schemaVersion,
    this.businessCount,
    this.sha256Hex,
    this.fileSizeBytes,
    this.manifestPath,
  });

  final bool isValid;
  final String message;
  final int? schemaVersion;
  final int? businessCount;
  final String? sha256Hex;
  final int? fileSizeBytes;
  final String? manifestPath;
}

final class BackupRecordInfo {
  const BackupRecordInfo({
    required this.fileName,
    required this.filePath,
    required this.kind,
    required this.createdAt,
    required this.fileSizeBytes,
    this.schemaVersion,
    this.sha256Hex,
  });

  final String fileName;
  final String filePath;
  final BackupKind kind;
  final String createdAt;
  final int fileSizeBytes;
  final int? schemaVersion;
  final String? sha256Hex;
}

final class AutoBackupResult {
  const AutoBackupResult({
    required this.ran,
    required this.success,
    required this.message,
    this.backupPath,
    this.prunedCount = 0,
  });

  final bool ran;
  final bool success;
  final String message;
  final String? backupPath;
  final int prunedCount;
}

/// Safe local SQLite backup, SHA-256 manifest, daily auto-backup retention,
/// validation, and restore service.
///
/// NOTE: Cloud synchronization (Phase 7) is NOT a substitute for backups.
/// - Manual exports and pre-restore safety backups are NEVER auto-deleted.
/// - Automatic retention deletes ONLY the oldest successful `auto` backups.
final class BackupService {
  const BackupService();

  static const int defaultFrequencyDays = 1;
  static const int defaultRetentionCount = 7;

  static const String autoPrefix = 'auto_vp_silver_backup_';
  static const String manualPrefix = 'vp_silver_backup_';
  static const String safetyPrefix = 'safety_before_restore_';

  static const List<int> _sqliteHeaderBytes = [
    0x53, 0x51, 0x4C, 0x69, 0x74, 0x65, 0x20, 0x66,
    0x6F, 0x72, 0x6D, 0x61, 0x74, 0x20, 0x33, 0x00, // "SQLite format 3\0"
  ];

  static String manifestPathFor(String dbPath) => '$dbPath.manifest.json';

  static String generateFileName({
    BackupKind kind = BackupKind.manual,
    DateTime? now,
  }) {
    final t = (now ?? DateTime.now()).toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';
    final prefix = switch (kind) {
      BackupKind.auto => autoPrefix,
      BackupKind.safety => safetyPrefix,
      BackupKind.manual => manualPrefix,
    };
    return '$prefix${stamp}_v${AppDatabase.latestSchemaVersion}.db';
  }

  Future<Directory> getDefaultBackupDir() async {
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, 'backups'));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<String> computeSha256(String filePath) async {
    final bytes = await File(filePath).readAsBytes();
    return sha256.convert(bytes).toString();
  }

  /// Creates a consistent single-file backup using `VACUUM INTO`, writes a
  /// SHA-256 JSON manifest sidecar, and validates the resulting file.
  Future<BackupValidationResult> createBackup({
    required Database db,
    required String destinationPath,
    BackupKind kind = BackupKind.manual,
    DateTime? now,
  }) async {
    final destFile = File(destinationPath);
    if (destFile.existsSync()) {
      await destFile.delete();
    }
    final sidecar = File(manifestPathFor(destinationPath));
    if (sidecar.existsSync()) {
      await sidecar.delete();
    }
    await destFile.parent.create(recursive: true);

    final escaped = destinationPath.replaceAll("'", "''");
    await db.execute("VACUUM INTO '$escaped'");

    final check = await validateBackupFile(destinationPath);
    if (!check.isValid) {
      return check;
    }

    final digest = await computeSha256(destinationPath);
    final size = await destFile.length();
    final createdAt = (now ?? DateTime.now()).toUtc().toIso8601String();
    final manifest = <String, Object?>{
      'kind': kind.dbValue,
      'file_name': p.basename(destinationPath),
      'created_at': createdAt,
      'schema_version': check.schemaVersion,
      'business_count': check.businessCount,
      'file_size_bytes': size,
      'sha256': digest,
    };
    await sidecar.writeAsString(
      const JsonEncoder.withIndent('  ').convert(manifest),
    );

    return BackupValidationResult(
      isValid: true,
      message: '${check.message} SHA-256: ${digest.substring(0, 12)}...',
      schemaVersion: check.schemaVersion,
      businessCount: check.businessCount,
      sha256Hex: digest,
      fileSizeBytes: size,
      manifestPath: sidecar.path,
    );
  }

  /// Validates SQLite magic header, optional sidecar SHA-256 checksum,
  /// `PRAGMA integrity_check`, schema version compatibility, and foreign keys.
  Future<BackupValidationResult> validateBackupFile(
    String filePath, {
    String? expectedSha256,
  }) async {
    final file = File(filePath);
    if (!file.existsSync()) {
      return const BackupValidationResult(
        isValid: false,
        message: 'Backup file does not exist.',
      );
    }
    final len = await file.length();
    if (len < 100) {
      return const BackupValidationResult(
        isValid: false,
        message: 'File is too small to be a valid SQLite backup.',
      );
    }

    // Check exact SQLite magic header bytes.
    final raf = await file.open();
    final header = await raf.read(16);
    await raf.close();
    if (header.length < 16) {
      return const BackupValidationResult(
        isValid: false,
        message: 'Invalid SQLite file header.',
      );
    }
    for (var i = 0; i < 16; i++) {
      if (header[i] != _sqliteHeaderBytes[i]) {
        return const BackupValidationResult(
          isValid: false,
          message: 'Selected file is not a valid SQLite database.',
        );
      }
    }

    // Verify SHA-256 checksum when sidecar manifest or expected hash is present.
    final actualSha = await computeSha256(filePath);
    String? sidecarSha;
    final sidecar = File(manifestPathFor(filePath));
    if (sidecar.existsSync()) {
      try {
        final decoded =
            jsonDecode(await sidecar.readAsString()) as Map<String, dynamic>;
        sidecarSha = decoded['sha256'] as String?;
      } catch (_) {
        return const BackupValidationResult(
          isValid: false,
          message: 'Backup manifest file is corrupted or unreadable.',
        );
      }
    }
    final targetSha = expectedSha256 ?? sidecarSha;
    if (targetSha != null &&
        targetSha.isNotEmpty &&
        actualSha.toLowerCase() != targetSha.toLowerCase()) {
      return BackupValidationResult(
        isValid: false,
        message:
            'SHA-256 checksum mismatch! Backup file may have been modified or corrupted.',
        sha256Hex: actualSha,
        fileSizeBytes: len,
      );
    }

    sqfliteFfiInit();
    Database? checkDb;
    try {
      checkDb = await databaseFactoryFfi.openDatabase(
        filePath,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );

      final integrityRows = await checkDb.rawQuery('PRAGMA integrity_check;');
      final integrityMsg = integrityRows.first.values.first?.toString() ?? '';
      if (integrityMsg.toLowerCase() != 'ok') {
        return BackupValidationResult(
          isValid: false,
          message: 'Database integrity check failed: $integrityMsg',
        );
      }

      final tables = await checkDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'schema_migrations'",
      );
      if (tables.isEmpty) {
        return const BackupValidationResult(
          isValid: false,
          message: 'Backup is missing VP Silver schema_migrations metadata.',
        );
      }

      final verRows = await checkDb.rawQuery(
        'SELECT COALESCE(MAX(version), 0) AS ver FROM schema_migrations',
      );
      final schemaVer = (verRows.first['ver'] as int?) ?? 0;
      if (schemaVer <= 0 || schemaVer > AppDatabase.latestSchemaVersion) {
        return BackupValidationResult(
          isValid: false,
          message:
              'Incompatible backup schema version v$schemaVer (app supports up to v${AppDatabase.latestSchemaVersion}).',
          schemaVersion: schemaVer,
        );
      }

      final fkRows = await checkDb.rawQuery('PRAGMA foreign_key_check;');
      if (fkRows.isNotEmpty) {
        return BackupValidationResult(
          isValid: false,
          message:
              'Foreign-key check failed (${fkRows.length} broken reference(s)).',
          schemaVersion: schemaVer,
        );
      }

      final bizRows = await checkDb.rawQuery(
        'SELECT COUNT(*) AS cnt FROM businesses',
      );
      final bizCount = (bizRows.first['cnt'] as int?) ?? 0;

      return BackupValidationResult(
        isValid: true,
        message:
            'Valid backup (Schema v$schemaVer, $bizCount business(es), integrity OK).',
        schemaVersion: schemaVer,
        businessCount: bizCount,
        sha256Hex: actualSha,
        fileSizeBytes: len,
        manifestPath: sidecar.existsSync() ? sidecar.path : null,
      );
    } catch (e) {
      return BackupValidationResult(
        isValid: false,
        message: 'Backup file appears corrupted or unreadable: $e',
      );
    } finally {
      await checkDb?.close();
    }
  }

  /// Runs a daily (configurable) automatic local backup if due.
  ///
  /// Retention guarantee: deletes ONLY the oldest successful automatic backups
  /// (`auto_vp_silver_backup_*.db` with manifest `kind == 'auto'`).
  /// Manual exports and pre-restore safety backups are NEVER deleted.
  Future<AutoBackupResult> runAutoBackupIfDue({
    required Database db,
    required AppSettingsRepository appSettings,
    Directory? backupDir,
    DateTime? now,
  }) async {
    final current = (now ?? DateTime.now()).toUtc();
    final enabledRaw = await appSettings.getValue(
      AppSettingsRepository.keyAutoBackupEnabled,
    );
    final enabled = enabledRaw == null ? true : enabledRaw == '1';
    if (!enabled) {
      return const AutoBackupResult(
        ran: false,
        success: true,
        message: 'Automatic local backup is disabled.',
      );
    }

    final freqDays =
        int.tryParse(
          await appSettings.getValue(
                AppSettingsRepository.keyAutoBackupFrequencyDays,
              ) ??
              '',
        ) ??
        defaultFrequencyDays;
    final retention =
        int.tryParse(
          await appSettings.getValue(
                AppSettingsRepository.keyBackupRetentionCount,
              ) ??
              '',
        ) ??
        defaultRetentionCount;

    final lastIso = await appSettings.getValue(
      AppSettingsRepository.keyLastAutoBackupAt,
    );
    if (lastIso != null && lastIso.isNotEmpty) {
      final lastDt = DateTime.tryParse(lastIso)?.toUtc();
      if (lastDt != null &&
          current.difference(lastDt) < Duration(days: freqDays.clamp(1, 365))) {
        return const AutoBackupResult(
          ran: false,
          success: true,
          message: 'Automatic backup is up to date.',
        );
      }
    }

    final dir = backupDir ?? await getDefaultBackupDir();
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    final filePath = p.join(
      dir.path,
      generateFileName(kind: BackupKind.auto, now: current),
    );
    final res = await createBackup(
      db: db,
      destinationPath: filePath,
      kind: BackupKind.auto,
      now: current,
    );
    if (!res.isValid) {
      await appSettings.setValue(
        AppSettingsRepository.keyLastAutoBackupStatus,
        'Failed: ${res.message}',
      );
      return AutoBackupResult(ran: true, success: false, message: res.message);
    }

    await appSettings.setValue(
      AppSettingsRepository.keyLastAutoBackupAt,
      current.toIso8601String(),
    );
    await appSettings.setValue(
      AppSettingsRepository.keyLastAutoBackupStatus,
      'OK (${p.basename(filePath)})',
    );

    final pruned = await pruneOldAutoBackups(
      backupDir: dir,
      keepCount: retention.clamp(1, 90),
    );

    return AutoBackupResult(
      ran: true,
      success: true,
      message: res.message,
      backupPath: filePath,
      prunedCount: pruned,
    );
  }

  /// Deletes ONLY the oldest successful automatic backups beyond `keepCount`.
  /// Strictly ignores manual exports and pre-restore safety backups.
  Future<int> pruneOldAutoBackups({
    required Directory backupDir,
    int keepCount = defaultRetentionCount,
  }) async {
    if (!backupDir.existsSync()) return 0;
    final all = await listBackups(backupDir);
    final autoBackups = all
        .where(
          (b) => b.kind == BackupKind.auto && b.fileName.startsWith(autoPrefix),
        )
        .toList();
    if (autoBackups.length <= keepCount) return 0;

    // `listBackups` sorts newest first; prune from index `keepCount` onward.
    var pruned = 0;
    for (final old in autoBackups.sublist(keepCount)) {
      final dbFile = File(old.filePath);
      if (dbFile.existsSync()) {
        await dbFile.delete();
        pruned++;
      }
      final manifest = File(manifestPathFor(old.filePath));
      if (manifest.existsSync()) {
        await manifest.delete();
      }
    }
    return pruned;
  }

  /// Lists backup files inside `backupDir`, newest first.
  Future<List<BackupRecordInfo>> listBackups(Directory backupDir) async {
    if (!backupDir.existsSync()) return const [];
    final entries = <BackupRecordInfo>[];
    for (final entity in backupDir.listSync()) {
      if (entity is! File) continue;
      if (!entity.path.endsWith('.db')) continue;

      final name = p.basename(entity.path);
      final sidecar = File(manifestPathFor(entity.path));
      BackupKind kind = name.startsWith(autoPrefix)
          ? BackupKind.auto
          : name.startsWith(safetyPrefix)
          ? BackupKind.safety
          : BackupKind.manual;
      String createdAt = entity.lastModifiedSync().toUtc().toIso8601String();
      int? schemaVer;
      String? sha;

      if (sidecar.existsSync()) {
        try {
          final m =
              jsonDecode(await sidecar.readAsString()) as Map<String, dynamic>;
          kind = BackupKind.fromDbValue(m['kind'] as String?);
          createdAt = (m['created_at'] as String?) ?? createdAt;
          schemaVer = m['schema_version'] as int?;
          sha = m['sha256'] as String?;
        } catch (_) {
          // Keep filesystem metadata if sidecar cannot be read.
        }
      }
      entries.add(
        BackupRecordInfo(
          fileName: name,
          filePath: entity.path,
          kind: kind,
          createdAt: createdAt,
          fileSizeBytes: await entity.length(),
          schemaVersion: schemaVer,
          sha256Hex: sha,
        ),
      );
    }
    entries.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return entries;
  }

  /// Safely restores `backupPath` into `activeDbPath`:
  /// 1. Validates the selected backup (SHA-256 checksum if manifest exists,
  ///    header, SQLite integrity, schema version, foreign keys).
  /// 2. Creates a verified pre-restore safety backup (`kind: safety`).
  /// 3. Closes current database, removes stale WAL/SHM, copies file.
  /// 4. Re-validates the restored database file before reporting success.
  Future<({BackupValidationResult result, String safetyBackupPath})>
  restoreBackup({
    required Database activeDb,
    required String activeDbPath,
    required String backupPath,
    required String safetyBackupPath,
  }) async {
    final preCheck = await validateBackupFile(backupPath);
    if (!preCheck.isValid) {
      return (result: preCheck, safetyBackupPath: '');
    }

    // Step 2: create safety backup BEFORE overwriting anything.
    final safetyCheck = await createBackup(
      db: activeDb,
      destinationPath: safetyBackupPath,
      kind: BackupKind.safety,
    );
    if (!safetyCheck.isValid) {
      return (
        result: BackupValidationResult(
          isValid: false,
          message:
              'Aborted: could not create safety backup (${safetyCheck.message}).',
        ),
        safetyBackupPath: '',
      );
    }

    // Step 3: close active DB and replace file safely (removing WAL/SHM).
    await activeDb.close();
    for (final suffix in ['-wal', '-shm']) {
      final walFile = File('$activeDbPath$suffix');
      if (walFile.existsSync()) {
        await walFile.delete();
      }
    }
    await File(backupPath).copy(activeDbPath);

    // Step 4: verify restored file (match SHA-256 of source backup!).
    final postCheck = await validateBackupFile(
      activeDbPath,
      expectedSha256: preCheck.sha256Hex,
    );
    return (result: postCheck, safetyBackupPath: safetyBackupPath);
  }
}
