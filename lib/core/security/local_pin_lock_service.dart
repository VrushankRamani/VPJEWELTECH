import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/business_setup/application/business_providers.dart';
import '../../shared/repositories/business_repository.dart';
import '../database/app_settings_keys.dart';

/// Device-local PIN lock service for offline protection.
///
/// Stores only a CSPRNG-salted, iterated SHA-256 digest in unsynced
/// `app_settings` (never plaintext, never synced to Supabase).
class LocalPinLockService {
  const LocalPinLockService({this.iterations = 10000});

  final int iterations;

  /// Validates PIN format: 4 to 8 ASCII digits.
  static String? validatePinFormat(String? raw) {
    final pin = raw?.trim() ?? '';
    if (pin.length < 4 || pin.length > 8) {
      return 'PIN must be 4 to 8 digits.';
    }
    if (!RegExp(r'^\d+$').hasMatch(pin)) {
      return 'PIN must contain digits only.';
    }
    return null;
  }

  Future<bool> isPinEnabled(BusinessRepository repo) async {
    final enabled = await repo.getAppSetting(AppSettingsKeys.localPinEnabled);
    final hash = await repo.getAppSetting(AppSettingsKeys.localPinHash);
    final salt = await repo.getAppSetting(AppSettingsKeys.localPinSalt);
    return enabled == '1' &&
        hash != null &&
        hash.isNotEmpty &&
        salt != null &&
        salt.isNotEmpty;
  }

  Future<void> setPin(BusinessRepository repo, String pin) async {
    final validationError = validatePinFormat(pin);
    if (validationError != null) {
      throw ArgumentError(validationError);
    }
    final salt = _generateSaltHex(16);
    final hash = _deriveHash(pin.trim(), salt);
    await repo.setAppSetting(AppSettingsKeys.localPinSalt, salt);
    await repo.setAppSetting(AppSettingsKeys.localPinHash, hash);
    await repo.setAppSetting(AppSettingsKeys.localPinEnabled, '1');
  }

  Future<bool> verifyPin(BusinessRepository repo, String pin) async {
    final savedSalt = await repo.getAppSetting(AppSettingsKeys.localPinSalt);
    final savedHash = await repo.getAppSetting(AppSettingsKeys.localPinHash);
    if (savedSalt == null ||
        savedSalt.isEmpty ||
        savedHash == null ||
        savedHash.isEmpty) {
      return false;
    }
    final candidate = _deriveHash(pin.trim(), savedSalt);
    return _constantTimeEquals(candidate, savedHash);
  }

  Future<void> disablePin(BusinessRepository repo) async {
    await repo.setAppSetting(AppSettingsKeys.localPinEnabled, '0');
    await repo.setAppSetting(AppSettingsKeys.localPinHash, '');
    await repo.setAppSetting(AppSettingsKeys.localPinSalt, '');
  }

  String _generateSaltHex(int byteLength) {
    final rng = Random.secure();
    final bytes = List<int>.generate(byteLength, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  String _deriveHash(String pin, String saltHex) {
    List<int> digest = utf8.encode('$saltHex:$pin');
    for (var i = 0; i < iterations; i++) {
      digest = sha256.convert(digest).bytes;
    }
    return digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}

final localPinLockServiceProvider = Provider<LocalPinLockService>(
  (ref) => const LocalPinLockService(),
);

/// True when the user has configured a device-local offline PIN lock.
final localPinEnabledProvider = FutureProvider<bool>((ref) async {
  final repo = ref.watch(businessRepositoryProvider);
  final service = ref.watch(localPinLockServiceProvider);
  return service.isPinEnabled(repo);
});

/// Session-only flag: true once the user explicitly chooses "Continue Offline".
class OfflineBypassNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void continueOffline() => state = true;
  void reset() => state = false;
}

final offlineBypassProvider = NotifierProvider<OfflineBypassNotifier, bool>(
  OfflineBypassNotifier.new,
);

/// Session-only flag: true once the user unlocks the local PIN for this session.
class LocalPinUnlockedNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void unlock() => state = true;
  void lock() => state = false;
}

final localPinUnlockedProvider =
    NotifierProvider<LocalPinUnlockedNotifier, bool>(
      LocalPinUnlockedNotifier.new,
    );
