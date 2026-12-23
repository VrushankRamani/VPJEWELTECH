import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Build-time Supabase configuration read strictly from `--dart-define`.
///
/// SECURITY RULE: NEVER embed real credentials in source code and NEVER pass
/// a Supabase `service_role` key to the Flutter client!
@immutable
final class SupabaseConfig {
  const SupabaseConfig({required this.url, required this.anonKey});

  final String url;
  final String anonKey;

  static const _envUrl = String.fromEnvironment('SUPABASE_URL');
  static const _envAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  factory SupabaseConfig.fromEnvironment() {
    return const SupabaseConfig(url: _envUrl, anonKey: _envAnonKey);
  }

  bool get isConfigured => url.trim().isNotEmpty && anonKey.trim().isNotEmpty;

  /// Defensive check: rejects accidental `service_role` JWT pasted into Flutter.
  String? validate() {
    if (!isConfigured) {
      return 'Supabase is not configured. Running in offline Local-Only Mode.';
    }
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme || !uri.scheme.startsWith('http')) {
      return 'Invalid SUPABASE_URL format.';
    }
    if (_looksLikeServiceRoleKey(anonKey.trim())) {
      return 'SECURITY ERROR: service_role key detected! Refusing to initialize. Use only the public anon/publishable key.';
    }
    return null;
  }

  static bool _looksLikeServiceRoleKey(String key) {
    if (key.toLowerCase().contains('service_role')) return true;
    final parts = key.split('.');
    if (parts.length == 3) {
      try {
        final normalized = base64Url.normalize(parts[1]);
        final decoded = utf8.decode(base64Url.decode(normalized));
        final map = jsonDecode(decoded) as Map<String, dynamic>;
        return map['role'] == 'service_role';
      } catch (_) {
        return false;
      }
    }
    return false;
  }
}
