import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'core/config/supabase_config.dart';
import 'core/database/app_database.dart';
import 'core/database/repositories/sqlite_app_settings_repository.dart';
import 'core/providers/core_providers.dart';
import 'core/security/secure_local_storage.dart';
import 'core/services/backup_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final database = await AppDatabase.open();

  // Best-effort daily local backup check (never blocks startup or offline use).
  try {
    final settingsRepo = SqliteAppSettingsRepository(database.db);
    await const BackupService().runAutoBackupIfDue(
      db: database.db,
      appSettings: settingsRepo,
    );
  } catch (_) {
    // Failure is recorded cleanly or retried on next launch; never block app.
  }

  // Initialize Supabase ONLY when valid public build-time config is provided.
  // Never crashes or blocks offline Local-Only Mode.
  final supaConfig = SupabaseConfig.fromEnvironment();
  if (supaConfig.isConfigured && supaConfig.validate() == null) {
    await Supabase.initialize(
      url: supaConfig.url,
      publishableKey: supaConfig.anonKey,
      authOptions: FlutterAuthClientOptions(
        localStorage: SecureSupabaseStorage(),
      ),
    );
  }

  runApp(
    ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(database)],
      child: const SilverWholesaleApp(),
    ),
  );
}
