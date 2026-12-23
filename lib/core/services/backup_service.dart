import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../database/app_database.dart';
import '../database/app_settings_keys.dart';
import 'app_clock.dart';

/// Exception thrown when a `.ssbak` backup file fails integrity validation.
class BackupValidationException implements Exception {
  const BackupValidationException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Self-describing metadata stored inside every `.ssbak` backup container.
class BackupManifest {
  const BackupManifest({
    required this.format,
    required this.formatVersion,
    required this.schemaVersion,
    required this.appVersion,
    required this.createdAt,
    required this.businessCount,
    required this.deviceSeriesCode,
    required this.dbSizeBytes,
    required this.sha256Hex,
  });

  final String format;
  final int formatVersion;
  final int schemaVersion;
  final String appVersion;
  final String createdAt;
  final int businessCount;
  final String deviceSeriesCode;
  final int dbSizeBytes;
  final String sha256Hex;

  Map<String, Object?> toJson() => {
    'format': format,
    'format_version': formatVersion,
    'schema_version': schemaVersion,
    'app_version': appVersion,
    'created_at': createdAt,
    'business_count': businessCount,
    'device_series_code': deviceSeriesCode,
    'db_size_bytes': dbSizeBytes,
    'sha256': sha256Hex,
  };

  factory BackupManifest.fromJson(Map<String, dynamic> json) {
    final format = json['format'] as String?;
    final formatVersion = json['format_version'] as int?;
    final schemaVersion = json['schema_version'] as int?;
    final appVersion = json['app_version'] as String?;
    final createdAt = json['created_at'] as String?;
    final businessCount = json['business_count'] as int?;
    final deviceSeriesCode = json['device_series_code'] as String?;
    final dbSizeBytes = json['db_size_bytes'] as int?;
    final sha256Hex = json['sha256'] as String?;

    if (format != BackupService.backupFormat ||
        formatVersion != BackupService.backupFormatVersion ||
        schemaVersion == null ||
        appVersion == null ||
        createdAt == null ||
        businessCount == null ||
        deviceSeriesCode == null ||
        dbSizeBytes == null ||
        sha256Hex == null ||
        sha256Hex.isEmpty) {
      throw const BackupValidationException(
        'Backup manifest is missing required fields or has an unsupported format.',
      );
    }

    return BackupManifest(
      format: format!,
      formatVersion: formatVersion!,
      schemaVersion: schemaVersion,
      appVersion: appVersion,
      createdAt: createdAt,
      businessCount: businessCount,
      deviceSeriesCode: deviceSeriesCode,
      dbSizeBytes: dbSizeBytes,
      sha256Hex: sha256Hex,
    );
  }
}

/// Validated `.ssbak` bundle ready to restore.
class ValidatedBackup {
  const ValidatedBackup({required this.manifest, required this.databaseBytes});

  final BackupManifest manifest;
  final Uint8List databaseBytes;
}

/// Result of creating a backup file.
class BackupCreationResult {
  const BackupCreationResult({
    required this.filePath,
    required this.manifest,
    required this.bytes,
  });

  final String filePath;
  final BackupManifest manifest;
  final Uint8List bytes;
}

/// Result of restoring a backup safely.
class BackupRestoreResult {
  const BackupRestoreResult({
    required this.restoredDatabase,
    required this.safetyBackupPath,
    required this.manifest,
    required this.previousDeviceSeriesCode,
  });

  final AppDatabase restoredDatabase;
  final String safetyBackupPath;
  final BackupManifest manifest;
  final String previousDeviceSeriesCode;

  bool get deviceSeriesCodeChanged =>
      previousDeviceSeriesCode != manifest.deviceSeriesCode;
}

/// Device-local automatic backup configuration persisted in `app_settings`.
class AutoBackupConfig {
  const AutoBackupConfig({
    this.enabled = false,
    this.intervalDays = 1,
    this.retentionCount = 7,
    this.lastBackupAt,
  });

  final bool enabled;
  final int intervalDays;
  final int retentionCount;
  final String? lastBackupAt;
}

/// Offline-first local SQLite backup & restore service (`BK-01`–`BK-05`).
///
/// Uses `PRAGMA wal_checkpoint(TRUNCATE);` + `VACUUM INTO` (with checkpointed
/// file-copy fallback) so zero uncommitted WAL frames are lost. Packages DB
/// bytes inside a single self-validating `.ssbak` JSON container with SHA-256
/// checksum and schema metadata.
class BackupService {
  const BackupService({this._clock = const AppClock()});

  final AppClock _clock;

  static const String backupFormat = 'silvershop_backup';
  static const int backupFormatVersion = 1;
  static const String appVersionLabel = '1.0.0+1';
  static const String backupExtension = 'ssbak';

  static const List<int> _sqliteMagic = [
    0x53, 0x51, 0x4C, 0x69, 0x74, 0x65, 0x20, 0x66, // "SQLite f"
    0x6F, 0x72, 0x6D, 0x61, 0x74, 0x20, 0x33, 0x00, // "ormat 3\0"
  ];

  /// Returns `<appSupportDir>/backups`, creating it if necessary.
  Future<Directory> getDefaultBackupDirectory() async {
    final supportDir = await getApplicationSupportDirectory();
    final backupDir = Directory(p.join(supportDir.path, 'backups'));
    if (!backupDir.existsSync()) {
      await backupDir.create(recursive: true);
    }
    return backupDir;
  }

  /// Creates a WAL-safe snapshot and writes a self-validating `.ssbak` file
  /// into [targetDirectory] (defaults to [getDefaultBackupDirectory]).
  Future<BackupCreationResult> createBackup(
    AppDatabase database, {
    Directory? targetDirectory,
    String filePrefix = 'silvershop_backup',
  }) async {
    if (database.path == inMemoryDatabasePath) {
      throw const BackupValidationException(
        'In-memory databases cannot be exported to a backup file.',
      );
    }

    final dir = targetDirectory ?? await getDefaultBackupDirectory();
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }

    final rawDb = database.raw;
    // Flush WAL so zero uncommitted data is missing from the snapshot (`BK-01`).
    try {
      await rawDb.rawQuery('PRAGMA wal_checkpoint(TRUNCATE);');
    } catch (_) {
      // Non-WAL journals ignore checkpoint safely.
    }

    final tempDir = await Directory.systemTemp.createTemp('ss_snap_');
    final snapshotPath = p.join(tempDir.path, 'snapshot.db');
    Uint8List dbBytes;
    try {
      try {
        final escaped = snapshotPath.replaceAll("'", "''");
        await rawDb.execute("VACUUM INTO '$escaped'");
        dbBytes = await File(snapshotPath).readAsBytes();
      } catch (_) {
        // Fallback: copy checkpointed database file directly.
        dbBytes = await File(database.path).readAsBytes();
      }
    } finally {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    }

    final schemaVersion = await rawDb.getVersion();
    final bizRes = await rawDb.rawQuery(
      'SELECT COUNT(*) AS cnt FROM businesses',
    );
    final businessCount = (bizRes.first['cnt'] as int?) ?? 0;
    final devRows = await rawDb.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [AppSettingsKeys.deviceSeriesCode],
      limit: 1,
    );
    final deviceSeriesCode = devRows.isNotEmpty
        ? (devRows.first['value'] as String? ?? 'D1')
        : 'D1';

    final checksum = sha256.convert(dbBytes).toString();
    final nowIso = _clock.nowIsoUtc();
    final manifest = BackupManifest(
      format: backupFormat,
      formatVersion: backupFormatVersion,
      schemaVersion: schemaVersion,
      appVersion: appVersionLabel,
      createdAt: nowIso,
      businessCount: businessCount,
      deviceSeriesCode: deviceSeriesCode,
      dbSizeBytes: dbBytes.length,
      sha256Hex: checksum,
    );

    final containerJson = jsonEncode({
      'manifest': manifest.toJson(),
      'db_base64': base64Encode(dbBytes),
    });
    final containerBytes = Uint8List.fromList(utf8.encode(containerJson));

    final stamp = nowIso
        .replaceAll(':', '-')
        .replaceAll('.', '-')
        .replaceAll('Z', '');
    final fileName = '${filePrefix}_$stamp.$backupExtension';
    final outFile = File(p.join(dir.path, fileName));
    await outFile.writeAsBytes(containerBytes, flush: true);

    return BackupCreationResult(
      filePath: outFile.path,
      manifest: manifest,
      bytes: containerBytes,
    );
  }

  /// Validates container JSON, manifest fields, schema version, SHA-256
  /// checksum, SQLite header magic bytes, and `PRAGMA integrity_check;`.
  Future<ValidatedBackup> validateBackupBytes(
    Uint8List containerBytes, {
    int? maxSupportedSchemaVersion,
  }) async {
    final maxSchema = maxSupportedSchemaVersion ?? AppDatabase.latestVersion;

    Map<String, dynamic> envelope;
    try {
      final decoded = jsonDecode(utf8.decode(containerBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const BackupValidationException(
          'Backup file is not a valid JSON container.',
        );
      }
      envelope = decoded;
    } on BackupValidationException {
      rethrow;
    } catch (_) {
      throw const BackupValidationException(
        'Backup file is corrupt or not in .ssbak format.',
      );
    }

    final rawManifest = envelope['manifest'];
    final dbBase64 = envelope['db_base64'];
    if (rawManifest is! Map<String, dynamic> || dbBase64 is! String) {
      throw const BackupValidationException(
        'Backup file is missing manifest or database payload.',
      );
    }

    final manifest = BackupManifest.fromJson(rawManifest);
    if (manifest.schemaVersion > maxSchema) {
      throw BackupValidationException(
        'Backup schema v${manifest.schemaVersion} is newer than this app supports (v$maxSchema). Please update the app first.',
      );
    }

    Uint8List dbBytes;
    try {
      dbBytes = base64Decode(dbBase64);
    } catch (_) {
      throw const BackupValidationException(
        'Backup database payload could not be decoded.',
      );
    }

    if (dbBytes.length != manifest.dbSizeBytes) {
      throw const BackupValidationException(
        'Backup database size does not match manifest (file may be truncated).',
      );
    }

    final actualSha256 = sha256.convert(dbBytes).toString();
    if (actualSha256 != manifest.sha256Hex) {
      throw const BackupValidationException(
        'Backup SHA-256 checksum mismatch. File may be corrupt or tampered with.',
      );
    }

    if (dbBytes.length < _sqliteMagic.length) {
      throw const BackupValidationException(
        'Backup database payload is too small to be a valid SQLite file.',
      );
    }
    for (var i = 0; i < _sqliteMagic.length; i++) {
      if (dbBytes[i] != _sqliteMagic[i]) {
        throw const BackupValidationException(
          'Backup payload does not have a valid SQLite header.',
        );
      }
    }

    // Run PRAGMA integrity_check on an isolated temporary copy.
    final tempDir = await Directory.systemTemp.createTemp('ss_verify_');
    final tempDbPath = p.join(tempDir.path, 'verify.db');
    Database? verifyDb;
    try {
      await File(tempDbPath).writeAsBytes(dbBytes, flush: true);
      verifyDb = await databaseFactory.openDatabase(
        tempDbPath,
        options: OpenDatabaseOptions(readOnly: true),
      );
      final check = await verifyDb.rawQuery('PRAGMA integrity_check;');
      final status = check.isNotEmpty
          ? (check.first.values.first?.toString().toLowerCase() ?? '')
          : '';
      if (status != 'ok') {
        throw BackupValidationException(
          'SQLite integrity_check failed: $status',
        );
      }
    } on BackupValidationException {
      rethrow;
    } catch (e) {
      throw BackupValidationException(
        'Could not open backup database for verification: $e',
      );
    } finally {
      await verifyDb?.close();
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    }

    return ValidatedBackup(manifest: manifest, databaseBytes: dbBytes);
  }

  /// Validates [containerBytes], creates a pre-restore safety backup of
  /// [currentDatabase], replaces the live DB file cleanly, removes stale WAL/SHM
  /// sidecar files, and returns a freshly opened [AppDatabase].
  Future<BackupRestoreResult> restoreBackup({
    required AppDatabase currentDatabase,
    required Uint8List containerBytes,
    Directory? safetyBackupDirectory,
    String? overrideDeviceSeriesCode,
  }) async {
    final validated = await validateBackupBytes(containerBytes);
    final dbPath = currentDatabase.path;

    // Remember current device_series_code before replacing.
    final devRows = await currentDatabase.raw.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [AppSettingsKeys.deviceSeriesCode],
      limit: 1,
    );
    final previousDeviceCode = devRows.isNotEmpty
        ? (devRows.first['value'] as String? ?? 'D1')
        : 'D1';

    // Always create a pre-restore safety backup first (`BK-04`).
    final safety = await createBackup(
      currentDatabase,
      targetDirectory: safetyBackupDirectory,
      filePrefix: 'pre_restore_safety',
    );

    await currentDatabase.close();

    // Remove stale WAL/SHM files so old frames cannot corrupt restored DB.
    for (final suffix in const ['-wal', '-shm']) {
      final sidecar = File('$dbPath$suffix');
      if (sidecar.existsSync()) {
        await sidecar.delete();
      }
    }

    await File(dbPath).writeAsBytes(validated.databaseBytes, flush: true);

    final reopened = await AppDatabase.openAtPath(dbPath);
    if (overrideDeviceSeriesCode != null &&
        overrideDeviceSeriesCode.trim().isNotEmpty) {
      await reopened.raw.insert('app_settings', {
        'key': AppSettingsKeys.deviceSeriesCode,
        'value': overrideDeviceSeriesCode.trim().toUpperCase(),
        'updated_at': _clock.nowIsoUtc(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }

    return BackupRestoreResult(
      restoredDatabase: reopened,
      safetyBackupPath: safety.filePath,
      manifest: validated.manifest,
      previousDeviceSeriesCode: previousDeviceCode,
    );
  }

  /// Reads automatic backup configuration from device-local `app_settings`.
  Future<AutoBackupConfig> readAutoBackupConfig(AppDatabase database) async {
    final rows = await database.raw.query(
      'app_settings',
      where: 'key IN (?, ?, ?, ?)',
      whereArgs: [
        AppSettingsKeys.autoBackupEnabled,
        AppSettingsKeys.autoBackupIntervalDays,
        AppSettingsKeys.autoBackupRetentionCount,
        AppSettingsKeys.lastAutoBackupAt,
      ],
    );
    final map = {
      for (final row in rows) row['key']! as String: row['value'] as String?,
    };
    return AutoBackupConfig(
      enabled: map[AppSettingsKeys.autoBackupEnabled] == '1',
      intervalDays:
          int.tryParse(map[AppSettingsKeys.autoBackupIntervalDays] ?? '') ?? 1,
      retentionCount:
          int.tryParse(map[AppSettingsKeys.autoBackupRetentionCount] ?? '') ??
          7,
      lastBackupAt: map[AppSettingsKeys.lastAutoBackupAt],
    );
  }

  /// Saves automatic backup configuration to device-local `app_settings`.
  Future<void> saveAutoBackupConfig(
    AppDatabase database,
    AutoBackupConfig config,
  ) async {
    final now = _clock.nowIsoUtc();
    await database.transaction((txn) async {
      Future<void> put(String key, String value) => txn.insert('app_settings', {
        'key': key,
        'value': value,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

      await put(AppSettingsKeys.autoBackupEnabled, config.enabled ? '1' : '0');
      await put(
        AppSettingsKeys.autoBackupIntervalDays,
        config.intervalDays.clamp(1, 30).toString(),
      );
      await put(
        AppSettingsKeys.autoBackupRetentionCount,
        config.retentionCount.clamp(1, 50).toString(),
      );
    });
  }

  /// Runs an automatic local backup if enabled and past its due interval, then
  /// prunes older `auto_backup_*.ssbak` files beyond `retentionCount`.
  Future<BackupCreationResult?> runAutoBackupIfDue(
    AppDatabase database, {
    Directory? targetDirectory,
  }) async {
    final config = await readAutoBackupConfig(database);
    if (!config.enabled) return null;

    if (config.lastBackupAt != null) {
      final last = DateTime.tryParse(config.lastBackupAt!);
      if (last != null) {
        final elapsed = _clock.nowUtc().difference(last);
        if (elapsed < Duration(days: config.intervalDays)) {
          return null;
        }
      }
    }

    final created = await createBackup(
      database,
      targetDirectory: targetDirectory,
      filePrefix: 'auto_backup',
    );
    await database.raw.insert('app_settings', {
      'key': AppSettingsKeys.lastAutoBackupAt,
      'value': created.manifest.createdAt,
      'updated_at': _clock.nowIsoUtc(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);

    // Prune older auto_backup_*.ssbak files beyond retentionCount.
    final dir = targetDirectory ?? await getDefaultBackupDirectory();
    if (dir.existsSync()) {
      final autoFiles =
          dir
              .listSync()
              .whereType<File>()
              .where((f) => p.basename(f.path).startsWith('auto_backup_'))
              .toList()
            ..sort((a, b) => b.path.compareTo(a.path));
      if (autoFiles.length > config.retentionCount) {
        for (final stale in autoFiles.sublist(config.retentionCount)) {
          try {
            await stale.delete();
          } catch (_) {}
        }
      }
    }

    return created;
  }

  /// Lists existing `.ssbak` backup files in [directory] newest-first.
  Future<List<File>> listBackups({Directory? directory}) async {
    final dir = directory ?? await getDefaultBackupDirectory();
    if (!dir.existsSync()) return const [];
    final files =
        dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.$backupExtension'))
            .toList()
          ..sort((a, b) => b.path.compareTo(a.path));
    return files;
  }
}
