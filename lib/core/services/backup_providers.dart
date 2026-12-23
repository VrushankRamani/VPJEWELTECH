import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/business_setup/application/business_providers.dart';
import '../database/app_database.dart';
import 'backup_service.dart';

final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(clock: ref.watch(appClockProvider));
});

/// Optional callback overridden in `main.dart` to swap the live [AppDatabase]
/// and rebuild the root `ProviderScope` cleanly after a backup restore.
final databaseReplacerProvider = Provider<void Function(AppDatabase)>((ref) {
  return (_) {};
});

final autoBackupConfigProvider = FutureProvider<AutoBackupConfig>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  return ref.watch(backupServiceProvider).readAutoBackupConfig(db);
});
