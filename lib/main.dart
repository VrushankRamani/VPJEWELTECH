import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'core/database/app_database.dart';
import 'core/security/supabase_config.dart';
import 'core/services/backup_providers.dart';
import 'core/services/backup_service.dart';
import 'core/sync/sync_providers.dart';
import 'features/business_setup/application/business_providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final database = await AppDatabase.openDefault();
  final supabaseConfig = SupabaseConfig.fromEnvironment();
  var supabaseInitialized = false;
  String? supabaseInitError;

  // Trigger optional automatic local backup on startup when enabled & due.
  try {
    await const BackupService().runAutoBackupIfDue(database);
  } catch (_) {
    // Non-fatal: never block app launch on a background backup error.
  }

  if (supabaseConfig.isConfigured && supabaseConfig.isSafeClientKey) {
    try {
      await Supabase.initialize(
        url: supabaseConfig.url,
        publishableKey: supabaseConfig.anonKey,
      );
      supabaseInitialized = true;
    } catch (e) {
      // Fall back cleanly to local owner mode if backend is unreachable/paused.
      supabaseInitError = e.toString();
    }
  }

  runApp(
    _AppRootHost(
      initialDatabase: database,
      supabaseConfig: supabaseConfig,
      supabaseInitialized: supabaseInitialized,
      supabaseInitError: supabaseInitError,
    ),
  );
}

/// Hosts the active [AppDatabase] so a backup restore cleanly replaces the DB
/// and rebuilds the entire `ProviderScope` with zero stale cached state.
class _AppRootHost extends StatefulWidget {
  const _AppRootHost({
    required this.initialDatabase,
    required this.supabaseConfig,
    required this.supabaseInitialized,
    required this.supabaseInitError,
  });

  final AppDatabase initialDatabase;
  final SupabaseConfig supabaseConfig;
  final bool supabaseInitialized;
  final String? supabaseInitError;

  @override
  State<_AppRootHost> createState() => _AppRootHostState();
}

class _AppRootHostState extends State<_AppRootHost> {
  late AppDatabase _database;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _database = widget.initialDatabase;
  }

  void _replaceDatabase(AppDatabase nextDb) {
    setState(() {
      _database = nextDb;
      _generation++;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      key: ValueKey('db-gen-$_generation'),
      overrides: [
        appDatabaseProvider.overrideWithValue(_database),
        databaseReplacerProvider.overrideWithValue(_replaceDatabase),
        supabaseConfigProvider.overrideWithValue(widget.supabaseConfig),
        supabaseInitializedProvider.overrideWithValue(
          widget.supabaseInitialized,
        ),
        supabaseInitErrorProvider.overrideWithValue(widget.supabaseInitError),
      ],
      child: const SilverWholesaleApp(),
    );
  }
}
