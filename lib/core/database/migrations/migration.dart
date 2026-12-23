import 'package:sqflite_common/sqlite_api.dart';

/// Represents a forward-only, versioned SQLite schema migration.
abstract interface class DatabaseMigration {
  int get version;
  String get name;
  Future<void> up(DatabaseExecutor executor);
}
