import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/supabase_config.dart';

enum CloudAuthMode { localOnly, signedOut, signedIn, error }

@immutable
final class CloudAuthState {
  const CloudAuthState({
    required this.mode,
    this.userId,
    this.email,
    this.message,
    this.busy = false,
  });

  final CloudAuthMode mode;
  final String? userId;
  final String? email;
  final String? message;
  final bool busy;

  bool get isSignedIn => mode == CloudAuthMode.signedIn && userId != null;

  CloudAuthState copyWith({
    CloudAuthMode? mode,
    String? userId,
    String? email,
    String? message,
    bool? busy,
  }) {
    return CloudAuthState(
      mode: mode ?? this.mode,
      userId: userId ?? this.userId,
      email: email ?? this.email,
      message: message,
      busy: busy ?? this.busy,
    );
  }
}

/// Abstract auth gateway so automated tests can mock Supabase cleanly without
/// requiring live network access.
abstract interface class CloudAuthGateway {
  bool get isConfigured;
  String? get currentUserId;
  String? get currentEmail;
  Future<void> signInWithEmail(String email, String password);
  Future<void> registerWithEmail(String email, String password, String name);
  Future<void> sendPasswordReset(String email);
  Future<void> signOut();
}

/// Real Supabase Auth implementation (active ONLY when `--dart-define` config is valid).
final class SupabaseAuthGateway implements CloudAuthGateway {
  SupabaseAuthGateway(this._client);
  final SupabaseClient _client;

  @override
  bool get isConfigured => true;

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  @override
  String? get currentEmail => _client.auth.currentUser?.email;

  @override
  Future<void> signInWithEmail(String email, String password) async {
    await _client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
  }

  @override
  Future<void> registerWithEmail(
    String email,
    String password,
    String name,
  ) async {
    await _client.auth.signUp(
      email: email.trim(),
      password: password,
      data: {'full_name': name.trim()},
    );
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    await _client.auth.resetPasswordForEmail(email.trim());
  }

  @override
  Future<void> signOut() async {
    await _client.auth.signOut();
  }
}

/// Safe offline-only fallback when Supabase credentials are not configured.
final class LocalOnlyAuthGateway implements CloudAuthGateway {
  const LocalOnlyAuthGateway();

  @override
  bool get isConfigured => false;
  @override
  String? get currentUserId => null;
  @override
  String? get currentEmail => null;
  @override
  Future<void> signInWithEmail(String email, String password) async =>
      throw StateError(
        'Supabase is not configured. Running in Local-Only Mode.',
      );
  @override
  Future<void> registerWithEmail(
    String email,
    String password,
    String name,
  ) async => throw StateError(
    'Supabase is not configured. Running in Local-Only Mode.',
  );
  @override
  Future<void> sendPasswordReset(String email) async => throw StateError(
    'Supabase is not configured. Running in Local-Only Mode.',
  );
  @override
  Future<void> signOut() async {}
}

final supabaseConfigProvider = Provider<SupabaseConfig>((ref) {
  return SupabaseConfig.fromEnvironment();
});

final cloudAuthGatewayProvider = Provider<CloudAuthGateway>((ref) {
  final cfg = ref.watch(supabaseConfigProvider);
  if (!cfg.isConfigured || cfg.validate() != null) {
    return const LocalOnlyAuthGateway();
  }
  try {
    return SupabaseAuthGateway(Supabase.instance.client);
  } catch (_) {
    return const LocalOnlyAuthGateway();
  }
});

class CloudAuthController extends Notifier<CloudAuthState> {
  @override
  CloudAuthState build() {
    final cfg = ref.watch(supabaseConfigProvider);
    final validationErr = cfg.validate();
    if (!cfg.isConfigured) {
      return const CloudAuthState(
        mode: CloudAuthMode.localOnly,
        message: 'Running offline in Local-Only Mode (no cloud configured).',
      );
    }
    if (validationErr != null) {
      return CloudAuthState(mode: CloudAuthMode.error, message: validationErr);
    }
    final gw = ref.watch(cloudAuthGatewayProvider);
    if (!gw.isConfigured) {
      return const CloudAuthState(
        mode: CloudAuthMode.localOnly,
        message: 'Supabase client unavailable; running locally.',
      );
    }
    if (gw.currentUserId != null) {
      return CloudAuthState(
        mode: CloudAuthMode.signedIn,
        userId: gw.currentUserId,
        email: gw.currentEmail,
      );
    }
    return const CloudAuthState(mode: CloudAuthMode.signedOut);
  }

  Future<void> signIn(String email, String password) async {
    if (email.trim().isEmpty || password.isEmpty) {
      state = state.copyWith(message: 'Enter email and password.');
      return;
    }
    state = state.copyWith(busy: true, message: null);
    try {
      final gw = ref.read(cloudAuthGatewayProvider);
      await gw.signInWithEmail(email, password);
      state = CloudAuthState(
        mode: CloudAuthMode.signedIn,
        userId: gw.currentUserId,
        email: gw.currentEmail,
        message: 'Signed in to Supabase cloud.',
      );
    } catch (e) {
      state = CloudAuthState(
        mode: CloudAuthMode.signedOut,
        message: _friendlyError(e),
      );
    }
  }

  Future<void> register(String name, String email, String password) async {
    if (name.trim().isEmpty || email.trim().isEmpty || password.length < 6) {
      state = state.copyWith(
        message: 'Enter name, valid email, and password (6+ characters).',
      );
      return;
    }
    state = state.copyWith(busy: true, message: null);
    try {
      final gw = ref.read(cloudAuthGatewayProvider);
      await gw.registerWithEmail(email, password, name);
      state = CloudAuthState(
        mode: gw.currentUserId != null
            ? CloudAuthMode.signedIn
            : CloudAuthMode.signedOut,
        userId: gw.currentUserId,
        email: gw.currentEmail,
        message: gw.currentUserId != null
            ? 'Account created and signed in.'
            : 'Registration submitted. Check your email to confirm.',
      );
    } catch (e) {
      state = CloudAuthState(
        mode: CloudAuthMode.signedOut,
        message: _friendlyError(e),
      );
    }
  }

  Future<void> resetPassword(String email) async {
    if (email.trim().isEmpty) {
      state = state.copyWith(message: 'Enter your email address first.');
      return;
    }
    state = state.copyWith(busy: true, message: null);
    try {
      await ref.read(cloudAuthGatewayProvider).sendPasswordReset(email);
      state = state.copyWith(
        busy: false,
        message: 'Password reset link sent (if the email is registered).',
      );
    } catch (e) {
      state = state.copyWith(busy: false, message: _friendlyError(e));
    }
  }

  /// Signs out of cloud session ONLY. NEVER deletes local SQLite business data.
  Future<void> signOut() async {
    state = state.copyWith(busy: true, message: null);
    await ref.read(cloudAuthGatewayProvider).signOut();
    state = const CloudAuthState(
      mode: CloudAuthMode.signedOut,
      message: 'Signed out. All local business data remains safely on device.',
    );
  }

  String _friendlyError(Object e) {
    final text = e.toString();
    if (text.contains('Invalid login credentials')) {
      return 'Invalid email or password.';
    }
    if (text.contains('SocketException') || text.contains('timeout')) {
      return 'Network unavailable. Local offline workspace remains active.';
    }
    return text
        .replaceFirst('Exception: ', '')
        .replaceFirst('StateError: ', '');
  }
}

final cloudAuthControllerProvider =
    NotifierProvider<CloudAuthController, CloudAuthState>(
      CloudAuthController.new,
    );
