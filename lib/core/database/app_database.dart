import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'database_migration.dart';
import 'migrations/migration_v1.dart';
import 'migrations/migration_v2.dart';
import 'migrations/migration_v3.dart';
import 'migrations/migration_v4.dart';
import 'migrations/migration_v5.dart';
import 'migrations/migration_v6.dart';
import 'migrations/migration_v7.dart';

/// Manages SQLite initialization (FFI on Windows/tests, native on Android),
/// pragmas, and versioned transactional migrations.
class AppDatabase {
  AppDatabase._(this._db, this.path);

  static const String databaseFileName = 'silvershop_management.db';

  /// Ordered list of all schema migrations. Never mutate a shipped migration;
  /// append a new migration class (`MigrationV2`, `MigrationV3`, ...).
  static const List<DatabaseMigration> defaultMigrations = [
    MigrationV1(),
    MigrationV2(),
    MigrationV3(),
    MigrationV4(),
    MigrationV5(),
    MigrationV6(),
    MigrationV7(),
  ];

  static int get latestVersion => defaultMigrations.last.version;

  final Database _db;
  final String path;

  Database get raw => _db;

  /// Ensures the platform-appropriate SQLite factory is initialized.
  static void initializePlatformFactory() {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
  }

  /// Opens the production database inside the app support directory.
  static Future<AppDatabase> openDefault({
    List<DatabaseMigration> migrations = defaultMigrations,
  }) async {
    initializePlatformFactory();
    final dir = await getApplicationSupportDirectory();
    final dbPath = p.join(dir.path, databaseFileName);
    return openAtPath(dbPath, migrations: migrations);
  }

  /// Opens a database at [path] (pass [inMemoryDatabasePath] in unit tests).
  static Future<AppDatabase> openAtPath(
    String path, {
    List<DatabaseMigration> migrations = defaultMigrations,
    bool enableWal = true,
  }) async {
    final sorted = List<DatabaseMigration>.from(migrations)
      ..sort((a, b) => a.version.compareTo(b.version));
    final targetVersion = sorted.last.version;

    final db = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: targetVersion,
        onConfigure: (database) async {
          await database.execute('PRAGMA foreign_keys = ON;');
          await database.execute('PRAGMA busy_timeout = 5000;');
          if (enableWal && path != inMemoryDatabasePath) {
            await database.rawQuery('PRAGMA journal_mode = WAL;');
          }
        },
        onCreate: (database, version) async {
          await database.transaction((txn) async {
            for (final migration in sorted) {
              if (migration.version <= version) {
                await migration.up(txn);
              }
            }
          });
        },
        onUpgrade: (database, oldVersion, newVersion) async {
          await database.transaction((txn) async {
            for (final migration in sorted) {
              if (migration.version > oldVersion &&
                  migration.version <= newVersion) {
                await migration.up(txn);
              }
            }
          });
        },
      ),
    );

    return AppDatabase._(db, path);
  }

  Future<T> transaction<T>(Future<T> Function(Transaction txn) action) {
    return _db.transaction(action);
  }

  Future<void> close() => _db.close();
}
