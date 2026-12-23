import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../shared/repositories/app_settings_repository.dart';

final class SqliteAppSettingsRepository implements AppSettingsRepository {
  SqliteAppSettingsRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<String?> getValue(String key) async {
    final rows = await _db.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  @override
  Future<void> setValue(String key, String value) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.insert('app_settings', {
      'key': key,
      'value': value,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<String> getOrCreateDeviceId() async {
    final existing = await getValue(AppSettingsRepository.keyDeviceId);
    if (existing != null && existing.trim().isNotEmpty) {
      return existing;
    }
    final generated = _uuid.v4();
    await setValue(AppSettingsRepository.keyDeviceId, generated);
    return generated;
  }
}
