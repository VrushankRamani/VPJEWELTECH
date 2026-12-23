import 'package:sqflite/sqflite.dart';

/// Contract for a forward SQLite schema migration.
abstract class DatabaseMigration {
  int get version;

  String get description;

  Future<void> up(DatabaseExecutor db);
}
