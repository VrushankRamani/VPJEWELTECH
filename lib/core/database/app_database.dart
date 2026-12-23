import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'migrations/migration.dart';
import 'migrations/migration_v1.dart';
import 'migrations/migration_v2.dart';
import 'migrations/migration_v3.dart';
import 'migrations/migration_v4.dart';
import 'migrations/migration_v5.dart';
import 'migrations/migration_v6.dart';
import 'migrations/migration_v7.dart';
import 'migrations/migration_v8.dart';

/// Manages the local SQLite database across Windows (FFI) and Android (native).
///
/// Enforces:
/// - `PRAGMA foreign_keys = ON` on every connection (required for composite tenant FKs).
/// - Forward-only versioned migrations tracked in `schema_migrations`.
/// - WAL journal mode for safe concurrent reads during background sync.
class AppDatabase {
  AppDatabase._(this._db, this.path, {this.enableWal = true});

  Database _db;
  final String path;
  final bool enableWal;

  Database get db => _db;

  static const String defaultFileName = 'vp_silver_wholesale.db';

  static const List<DatabaseMigration> migrations = [
    MigrationV1(),
    MigrationV2(),
    MigrationV3(),
    MigrationV4(),
    MigrationV5(),
    MigrationV6(),
    MigrationV7(),
    MigrationV8(),
  ];

  static int get latestSchemaVersion =>
      migrations.isEmpty ? 0 : migrations.last.version;

  static bool _ffiInitialized = false;

  static void _ensurePlatformDriver() {
    if (!kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      if (!_ffiInitialized) {
        sqfliteFfiInit();
        _ffiInitialized = true;
      }
      databaseFactory = databaseFactoryFfi;
    }
  }

  /// Opens the persistent application database in the platform app-support directory.
  static Future<AppDatabase> open({
    String? customPath,
    bool enableWal = true,
  }) async {
    _ensurePlatformDriver();
    final dbPath = customPath ?? await _resolveDefaultPath();
    final factory =
        (!kIsWeb &&
            (Platform.isWindows || Platform.isLinux || Platform.isMacOS))
        ? databaseFactoryFfi
        : sqflite.databaseFactory;

    final database = await factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: latestSchemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON;');
          await db.execute('PRAGMA busy_timeout = 5000;');
          if (enableWal && dbPath != inMemoryDatabasePath) {
            await db.rawQuery('PRAGMA journal_mode = WAL;');
          }
        },
        onCreate: (db, version) async {
          await runMigrations(db, fromVersion: 0, toVersion: version);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          await runMigrations(
            db,
            fromVersion: oldVersion,
            toVersion: newVersion,
          );
        },
      ),
    );
    return AppDatabase._(database, dbPath, enableWal: enableWal);
  }

  /// Safely reopens the database file after an atomic backup restore swap.
  /// Leaves all existing migration and pragma guarantees active.
  Future<void> reopen() async {
    if (path == inMemoryDatabasePath) return;
    if (_db.isOpen) {
      await _db.close();
    }
    _ensurePlatformDriver();
    final factory =
        (!kIsWeb &&
            (Platform.isWindows || Platform.isLinux || Platform.isMacOS))
        ? databaseFactoryFfi
        : sqflite.databaseFactory;

    _db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: latestSchemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON;');
          await db.execute('PRAGMA busy_timeout = 5000;');
          if (enableWal) {
            await db.rawQuery('PRAGMA journal_mode = WAL;');
          }
        },
        onCreate: (db, version) async {
          await runMigrations(db, fromVersion: 0, toVersion: version);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          await runMigrations(
            db,
            fromVersion: oldVersion,
            toVersion: newVersion,
          );
        },
      ),
    );
  }

  /// Opens an isolated in-memory database via FFI for fast automated tests.
  static Future<AppDatabase> openInMemory({
    List<DatabaseMigration>? customMigrations,
    int? targetVersion,
  }) async {
    if (!_ffiInitialized) {
      sqfliteFfiInit();
      _ffiInitialized = true;
    }
    final activeMigrations = customMigrations ?? migrations;
    final version = targetVersion ?? activeMigrations.last.version;

    final database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: version,
        singleInstance: false,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON;');
        },
        onCreate: (db, v) async {
          await runMigrations(
            db,
            fromVersion: 0,
            toVersion: v,
            migrationList: activeMigrations,
          );
        },
        onUpgrade: (db, oldV, newV) async {
          await runMigrations(
            db,
            fromVersion: oldV,
            toVersion: newV,
            migrationList: activeMigrations,
          );
        },
      ),
    );
    return AppDatabase._(database, inMemoryDatabasePath);
  }

  static Future<String> _resolveDefaultPath() async {
    final supportDir = await getApplicationSupportDirectory();
    final dbDir = Directory(p.join(supportDir.path, 'data'));
    if (!dbDir.existsSync()) {
      await dbDir.create(recursive: true);
    }
    return p.join(dbDir.path, defaultFileName);
  }

  /// Executes all migrations with `fromVersion < m.version <= toVersion`
  /// and records each applied migration in `schema_migrations`.
  static Future<void> runMigrations(
    Database db, {
    required int fromVersion,
    required int toVersion,
    List<DatabaseMigration>? migrationList,
  }) async {
    final list =
        (migrationList ?? migrations)
            .where((m) => m.version > fromVersion && m.version <= toVersion)
            .toList()
          ..sort((a, b) => a.version.compareTo(b.version));

    for (final migration in list) {
      await db.transaction((txn) async {
        await migration.up(txn);
        await txn.insert('schema_migrations', {
          'version': migration.version,
          'name': migration.name,
          'applied_at': DateTime.now().toUtc().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
    }
  }

  Future<List<Map<String, Object?>>> appliedMigrations() {
    return _db.query('schema_migrations', orderBy: 'version ASC');
  }

  Future<void> close() => _db.close();
}
