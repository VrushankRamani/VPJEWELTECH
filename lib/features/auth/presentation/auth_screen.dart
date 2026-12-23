import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/security/local_pin_lock_service.dart';
import '../../../core/sync/sync_providers.dart';
import '../../business_setup/application/business_providers.dart';

enum _AuthFormMode { signIn, signUp, forgotPassword }

/// Branded VPJEWELTECH Login, Sign Up, Forgot Password, Local Offline PIN Lock,
/// and Cloud Account & Sync management screen (`/auth`).
class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _fullNameCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  final _otpEmailCtrl = TextEditingController();
  final _otpCodeCtrl = TextEditingController();
  final _newPinCtrl = TextEditingController();
  final _confirmNewPinCtrl = TextEditingController();

  _AuthFormMode _mode = _AuthFormMode.signIn;
  bool _obscurePassword = true;
  bool _obscurePin = true;
  bool _obscureNewPin = true;
  bool _busy = false;
  bool _showForgotPinOtp = false;
  int _failedPinAttempts = 0;
  DateTime? _pinCooldownUntil;
  String? _statusMessage;
  String? _errorMessage;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _fullNameCtrl.dispose();
    _pinCtrl.dispose();
    _otpEmailCtrl.dispose();
    _otpCodeCtrl.dispose();
    _newPinCtrl.dispose();
    _confirmNewPinCtrl.dispose();
    super.dispose();
  }

  void _clearMessages() {
    _statusMessage = null;
    _errorMessage = null;
  }

  String _friendlyError(Object e) {
    final raw = e.toString();
    final msgMatch = RegExp(r'message:\s*([^,\)]+)').firstMatch(raw);
    if (msgMatch != null) return msgMatch.group(1)!.trim();
    return raw.replaceFirst(RegExp(r'^Exception:\s*'), '');
  }

  Future<void> _submitAuth() async {
    if (!_formKey.currentState!.validate()) return;
    final client = ref.read(supabaseClientProvider);
    if (client == null) return;

    setState(() {
      _busy = true;
      _clearMessages();
    });

    try {
      final email = _emailCtrl.text.trim();
      if (_mode == _AuthFormMode.forgotPassword) {
        await client.auth.resetPasswordForEmail(email);
        _statusMessage =
            'Password reset email sent to $email. Check your inbox and spam folder.';
      } else if (_mode == _AuthFormMode.signUp) {
        final fullName = _fullNameCtrl.text.trim();
        final res = await client.auth.signUp(
          email: email,
          password: _passwordCtrl.text,
          data: fullName.isEmpty ? null : {'full_name': fullName},
        );
        if (res.session == null) {
          _statusMessage =
              'Account created. Check your email to confirm before signing in.';
          _mode = _AuthFormMode.signIn;
        } else {
          ref.read(localPinUnlockedProvider.notifier).unlock();
          ref.read(offlineBypassProvider.notifier).reset();
          ref.invalidate(supabaseAuthUserProvider);
          ref.invalidate(syncTransportProvider);
          ref.invalidate(activeBusinessRoleProvider);
          _showForgotPinOtp = false;
          _statusMessage = 'Signed up and authenticated.';
        }
      } else {
        await client.auth.signInWithPassword(
          email: email,
          password: _passwordCtrl.text,
        );
        ref.read(localPinUnlockedProvider.notifier).unlock();
        ref.read(offlineBypassProvider.notifier).reset();
        ref.invalidate(supabaseAuthUserProvider);
        ref.invalidate(syncTransportProvider);
        ref.invalidate(activeBusinessRoleProvider);
        _showForgotPinOtp = false;
        _statusMessage = 'Signed in successfully.';
      }
    } catch (e) {
      _errorMessage = _friendlyError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    final client = ref.read(supabaseClientProvider);
    if (client == null) return;
    setState(() {
      _busy = true;
      _clearMessages();
    });
    try {
      await client.auth.signOut();
      ref.read(offlineBypassProvider.notifier).reset();
      ref.read(localPinUnlockedProvider.notifier).lock();
      ref.invalidate(supabaseAuthUserProvider);
      ref.invalidate(syncTransportProvider);
      ref.invalidate(activeBusinessRoleProvider);
      _statusMessage = 'Signed out. You can sign in again or continue offline.';
    } catch (e) {
      _errorMessage = _friendlyError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleContinueOffline() async {
    final pinEnabled = await ref.read(localPinEnabledProvider.future);
    final pinUnlocked = ref.read(localPinUnlockedProvider);
    if (pinEnabled && !pinUnlocked) {
      setState(() {
        _showForgotPinOtp = false;
        _clearMessages();
      });
      return;
    }
    ref.read(offlineBypassProvider.notifier).continueOffline();
    if (!mounted) return;
    final hasBusiness = (ref.read(businessesProvider).value ?? const [])
        .isNotEmpty;
    context.go(hasBusiness ? '/dashboard' : '/setup');
  }

  Future<void> _submitPinUnlock() async {
    final cooldown = _pinCooldownUntil;
    if (cooldown != null && DateTime.now().isBefore(cooldown)) {
      final secs = cooldown.difference(DateTime.now()).inSeconds + 1;
      setState(() {
        _errorMessage = 'Too many attempts. Try again in ${secs}s.';
      });
      return;
    }

    final formatError = LocalPinLockService.validatePinFormat(_pinCtrl.text);
    if (formatError != null) {
      setState(() => _errorMessage = formatError);
      return;
    }

    setState(() {
      _busy = true;
      _clearMessages();
    });
    try {
      final repo = ref.read(businessRepositoryProvider);
      final service = ref.read(localPinLockServiceProvider);
      final ok = await service.verifyPin(repo, _pinCtrl.text);
      if (!ok) {
        _failedPinAttempts++;
        if (_failedPinAttempts >= 5) {
          _pinCooldownUntil = DateTime.now().add(const Duration(seconds: 30));
          _failedPinAttempts = 0;
          _errorMessage =
              'Incorrect PIN 5 times. Locked temporarily for 30 seconds.';
        } else {
          _errorMessage =
              'Incorrect PIN (${5 - _failedPinAttempts} attempt(s) left).';
        }
        return;
      }

      _failedPinAttempts = 0;
      _pinCooldownUntil = null;
      _pinCtrl.clear();
      ref.read(localPinUnlockedProvider.notifier).unlock();
      ref.read(offlineBypassProvider.notifier).continueOffline();
      if (!mounted) return;
      final hasBusiness = (ref.read(businessesProvider).value ?? const [])
          .isNotEmpty;
      context.go(hasBusiness ? '/dashboard' : '/setup');
    } catch (e) {
      _errorMessage = _friendlyError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSetOrChangePinDialog({required bool hasExistingPin}) async {
    final currentCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? dialogError;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            hasExistingPin ? 'Change Offline PIN' : 'Enable Offline PIN Lock',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasExistingPin) ...[
                  TextField(
                    controller: currentCtrl,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    maxLength: 8,
                    decoration: const InputDecoration(labelText: 'Current PIN'),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  controller: newCtrl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  maxLength: 8,
                  decoration: const InputDecoration(
                    labelText: 'New PIN (4–8 digits)',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: confirmCtrl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  maxLength: 8,
                  decoration: const InputDecoration(
                    labelText: 'Confirm New PIN',
                  ),
                ),
                if (dialogError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    dialogError!,
                    style: const TextStyle(color: AppTheme.danger, fontSize: 13),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final repo = ref.read(businessRepositoryProvider);
                final service = ref.read(localPinLockServiceProvider);
                if (hasExistingPin) {
                  final ok = await service.verifyPin(repo, currentCtrl.text);
                  if (!ok) {
                    setDialogState(
                      () => dialogError = 'Current PIN is incorrect.',
                    );
                    return;
                  }
                }
                final fmtErr = LocalPinLockService.validatePinFormat(
                  newCtrl.text,
                );
                if (fmtErr != null) {
                  setDialogState(() => dialogError = fmtErr);
                  return;
                }
                if (newCtrl.text.trim() != confirmCtrl.text.trim()) {
                  setDialogState(() => dialogError = 'PINs do not match.');
                  return;
                }
                await service.setPin(repo, newCtrl.text);
                ref.invalidate(localPinEnabledProvider);
                ref.read(localPinUnlockedProvider.notifier).unlock();
                if (ctx.mounted) Navigator.of(ctx).pop(true);
              },
              child: Text(hasExistingPin ? 'Update PIN' : 'Save PIN'),
            ),
          ],
        ),
      ),
    );

    currentCtrl.dispose();
    newCtrl.dispose();
    confirmCtrl.dispose();

    if (saved == true && mounted) {
      setState(() {
        _clearMessages();
        _statusMessage = hasExistingPin
            ? 'Offline PIN updated (stored locally as salted SHA-256 hash).'
            : 'Offline PIN lock enabled on this device.';
      });
    }
  }

  Future<void> _openRemovePinDialog() async {
    final currentCtrl = TextEditingController();
    String? dialogError;

    final removed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Remove Offline PIN'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Enter your current PIN to disable local PIN lock.'),
              const SizedBox(height: 12),
              TextField(
                controller: currentCtrl,
                obscureText: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                maxLength: 8,
                decoration: const InputDecoration(labelText: 'Current PIN'),
              ),
              if (dialogError != null) ...[
                const SizedBox(height: 6),
                Text(
                  dialogError!,
                  style: const TextStyle(color: AppTheme.danger, fontSize: 13),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
              onPressed: () async {
                final repo = ref.read(businessRepositoryProvider);
                final service = ref.read(localPinLockServiceProvider);
                final ok = await service.verifyPin(repo, currentCtrl.text);
                if (!ok) {
                  setDialogState(
                    () => dialogError = 'Current PIN is incorrect.',
                  );
                  return;
                }
                await service.disablePin(repo);
                ref.invalidate(localPinEnabledProvider);
                ref.read(localPinUnlockedProvider.notifier).unlock();
                if (ctx.mounted) Navigator.of(ctx).pop(true);
              },
              child: const Text('Remove PIN'),
            ),
          ],
        ),
      ),
    );

    currentCtrl.dispose();

    if (removed == true && mounted) {
      setState(() {
        _clearMessages();
        _statusMessage = 'Offline PIN lock disabled on this device.';
      });
    }
  }

  Future<void> _linkActiveBusiness() async {
    final client = ref.read(supabaseClientProvider);
    final business = ref.read(activeBusinessProvider);
    final owner = ref.read(localOwnerProfileProvider).value;
    if (client == null || business == null) return;

    setState(() {
      _busy = true;
      _clearMessages();
    });
    try {
      final res = await client.rpc(
        'bootstrap_business',
        params: {
          'p_business_id': business.id,
          'p_name': business.name,
          'p_full_name': owner?.fullName ?? 'Owner',
          'p_gstin': business.gstin,
          'p_city': business.city,
          'p_state': business.state,
          'p_phone': business.phone,
        },
      );
      final status = res is Map ? res['status']?.toString() : 'linked';
      _statusMessage =
          'Cloud business status: $status. Local profile UUIDs preserved intact.';

      final db = ref.read(appDatabaseProvider);
      final recorder = ref.read(mutationRecorderProvider);
      await db.transaction((txn) async {
        await recorder.writeAuditLog(
          txn,
          businessId: business.id,
          actorProfileId: owner?.id,
          action: 'cloud_business_link_requested',
          entityType: 'businesses',
          entityId: business.id,
          reason:
              'Linked to Supabase user ${client.auth.currentUser?.id ?? 'unknown'} ($status)',
        );
      });
      ref.invalidate(auditLogCountProvider);
      ref.invalidate(activeBusinessRoleProvider);
    } catch (e) {
      _errorMessage = _friendlyError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _queueMissingChildRecords() async {
    final business = ref.read(activeBusinessProvider);
    if (business == null) return;

    setState(() {
      _busy = true;
      _clearMessages();
    });
    try {
      final counts = await ref
          .read(syncEngineProvider)
          .backfillMissingChildRecords(businessId: business.id);
      final total = counts.values.fold<int>(0, (a, b) => a + b);
      ref.invalidate(syncHealthProvider);
      if (total == 0) {
        _statusMessage =
            'All child & audit records for "${business.name}" are already queued.';
      } else {
        final detail = counts.entries
            .map((e) => '${e.key}: ${e.value}')
            .join(', ');
        _statusMessage =
            'Queued $total missing record(s) for "${business.name}" ($detail). Tap Sync now to upload.';
      }
    } catch (e) {
      _errorMessage = _friendlyError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openForgotPinOtpView(String? signedInEmail) {
    final ownerEmail = ref.read(localOwnerProfileProvider).value?.email;
    final bizEmail = ref.read(activeBusinessProvider)?.email;
    final prefill =
        signedInEmail?.trim().isNotEmpty == true
            ? signedInEmail!.trim()
            : ownerEmail?.trim().isNotEmpty == true
            ? ownerEmail!.trim()
            : (bizEmail?.trim() ?? '');
    setState(() {
      _otpEmailCtrl.text = prefill;
      _otpCodeCtrl.clear();
      _newPinCtrl.clear();
      _confirmNewPinCtrl.clear();
      _showForgotPinOtp = true;
      _clearMessages();
    });
  }

  Future<void> _verifyPasswordAndResetPin(String? signedInEmail) async {
    final client = ref.read(supabaseClientProvider);
    if (client == null) {
      setState(() {
        _errorMessage =
            'Cloud sync is not configured. Password verification requires Supabase and an internet connection.';
      });
      return;
    }

    final email = _otpEmailCtrl.text.trim();
    if (!email.contains('@') || !email.contains('.')) {
      setState(() => _errorMessage = 'Enter a valid registered email address.');
      return;
    }

    if (signedInEmail != null &&
        signedInEmail.trim().isNotEmpty &&
        email.toLowerCase() != signedInEmail.trim().toLowerCase()) {
      setState(() {
        _errorMessage =
            'Use your registered signed-in email ($signedInEmail) to reset this device PIN.';
      });
      return;
    }

    final password = _otpCodeCtrl.text;
    if (password.length < 6) {
      setState(
        () => _errorMessage = 'Enter your account password (min 6 characters).',
      );
      return;
    }

    final pinErr = LocalPinLockService.validatePinFormat(_newPinCtrl.text);
    if (pinErr != null) {
      setState(() => _errorMessage = pinErr);
      return;
    }
    if (_newPinCtrl.text.trim() != _confirmNewPinCtrl.text.trim()) {
      setState(() => _errorMessage = 'New PIN and confirmation do not match.');
      return;
    }

    setState(() {
      _busy = true;
      _clearMessages();
    });
    try {
      await client.auth.signInWithPassword(
        email: email,
        password: password,
      );

      final repo = ref.read(businessRepositoryProvider);
      final service = ref.read(localPinLockServiceProvider);
      await service.setPin(repo, _newPinCtrl.text);

      _failedPinAttempts = 0;
      _pinCooldownUntil = null;
      _pinCtrl.clear();
      _otpCodeCtrl.clear();
      _newPinCtrl.clear();
      _confirmNewPinCtrl.clear();
      _showForgotPinOtp = false;

      ref.invalidate(localPinEnabledProvider);
      ref.invalidate(supabaseAuthUserProvider);
      ref.invalidate(syncTransportProvider);
      ref.invalidate(activeBusinessRoleProvider);
      ref.read(localPinUnlockedProvider.notifier).unlock();
      ref.read(offlineBypassProvider.notifier).continueOffline();

      if (!mounted) return;
      final hasBusiness = (ref.read(businessesProvider).value ?? const [])
          .isNotEmpty;
      context.go(hasBusiness ? '/dashboard' : '/setup');
    } catch (e) {
      _errorMessage = _friendlyError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final config = ref.watch(supabaseConfigProvider);
    final initialized = ref.watch(supabaseInitializedProvider);
    final initError = ref.watch(supabaseInitErrorProvider);
    final client = ref.watch(supabaseClientProvider);
    final user =
        ref.watch(supabaseAuthUserProvider).value ?? client?.auth.currentUser;
    final activeBusiness = ref.watch(activeBusinessProvider);
    final pinEnabled = ref.watch(localPinEnabledProvider).value ?? false;
    final pinUnlocked = ref.watch(localPinUnlockedProvider);
    final offlineBypass = ref.watch(offlineBypassProvider);

    final isCloudReady =
        config.isConfigured && config.isSafeClientKey && initialized;
    final showPinUnlock = pinEnabled && !pinUnlocked;
    final canGoBack =
        Navigator.of(context).canPop() ||
        (!showPinUnlock && (user != null || offlineBypass || !isCloudReady));

    final formContent = _buildMainContent(
      theme: theme,
      scheme: scheme,
      configConfigured: config.isConfigured,
      isSafeClientKey: config.isSafeClientKey,
      initError: initError,
      isCloudReady: isCloudReady,
      userEmail: user?.email,
      userId: user?.id,
      activeBusinessName: activeBusiness?.name,
      pinEnabled: pinEnabled,
      pinUnlocked: pinUnlocked,
      showPinUnlock: showPinUnlock,
    );

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 860;
          if (isWide) {
            return Row(
              children: [
                const Expanded(flex: 5, child: _BrandPanel(isWide: true)),
                Expanded(
                  flex: 6,
                  child: SafeArea(
                    child: Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 40,
                          vertical: 32,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (canGoBack)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    onPressed: () {
                                      if (Navigator.of(context).canPop()) {
                                        Navigator.of(context).pop();
                                      } else {
                                        final hasBiz =
                                            (ref
                                                        .read(
                                                          businessesProvider,
                                                        )
                                                        .value ??
                                                    const [])
                                                .isNotEmpty;
                                        context.go(
                                          hasBiz ? '/dashboard' : '/setup',
                                        );
                                      }
                                    },
                                    icon: const Icon(
                                      Icons.arrow_back,
                                      size: 18,
                                    ),
                                    label: const Text('Back to App'),
                                  ),
                                ),
                              formContent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }

          return Column(
            children: [
              _BrandPanel(
                isWide: false,
                showBack: canGoBack,
                onBack: () {
                  if (Navigator.of(context).canPop()) {
                    Navigator.of(context).pop();
                  } else {
                    final hasBiz =
                        (ref.read(businessesProvider).value ?? const [])
                            .isNotEmpty;
                    context.go(hasBiz ? '/dashboard' : '/setup');
                  }
                },
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 20, 18, 28),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: formContent,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildMainContent({
    required ThemeData theme,
    required ColorScheme scheme,
    required bool configConfigured,
    required bool isSafeClientKey,
    required String? initError,
    required bool isCloudReady,
    required String? userEmail,
    required String? userId,
    required String? activeBusinessName,
    required bool pinEnabled,
    required bool pinUnlocked,
    required bool showPinUnlock,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showPinUnlock && _showForgotPinOtp)
          _buildForgotPinOtpCard(theme, scheme, isCloudReady, userEmail)
        else if (showPinUnlock)
          _buildPinUnlockCard(theme, scheme, isCloudReady, userEmail)
        else if (!isCloudReady)
          _buildLocalModeCard(
            theme,
            scheme,
            configConfigured: configConfigured,
            isSafeClientKey: isSafeClientKey,
            initError: initError,
          )
        else if (userId != null)
          _buildSignedInCard(
            theme,
            scheme,
            userEmail: userEmail,
            userId: userId,
            activeBusinessName: activeBusinessName,
          )
        else
          _buildCloudAuthCard(theme, scheme),
        if (!showPinUnlock && (userId != null || !isCloudReady)) ...[
          const SizedBox(height: 16),
          _buildPinManagementCard(theme, scheme, pinEnabled, pinUnlocked),
        ],
        if (_statusMessage != null) ...[
          const SizedBox(height: 14),
          _FeedbackBanner(
            message: _statusMessage!,
            color: AppTheme.success,
            icon: Icons.check_circle_outline,
          ),
        ],
        if (_errorMessage != null) ...[
          const SizedBox(height: 14),
          _FeedbackBanner(
            message: _errorMessage!,
            color: AppTheme.danger,
            icon: Icons.error_outline,
          ),
        ],
        const SizedBox(height: 18),
        Text(
          'Cloud sync is optional and not a substitute for local backup. Free-tier Supabase projects may pause after inactivity.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildPinUnlockCard(
    ThemeData theme,
    ColorScheme scheme,
    bool isCloudReady,
    String? userEmail,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppTheme.brandNavy.withValues(alpha: 0.1),
                  foregroundColor: AppTheme.brandNavy,
                  child: const Icon(Icons.lock_outline),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Unlock VPJEWELTECH',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'Enter your device-local offline PIN to continue.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _pinCtrl,
              obscureText: _obscurePin,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 8,
              onSubmitted: (_) => _busy ? null : _submitPinUnlock(),
              decoration: InputDecoration(
                labelText: 'Offline PIN',
                prefixIcon: const Icon(Icons.pin_outlined),
                counterText: '',
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePin
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () => setState(() => _obscurePin = !_obscurePin),
                ),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _submitPinUnlock,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.lock_open_outlined, size: 18),
              label: const Text('Unlock'),
            ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: _busy ? null : () => _openForgotPinOtpView(userEmail),
              icon: const Icon(Icons.lock_reset_outlined, size: 18),
              label: const Text('Forgot PIN? Reset with Account Password'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildForgotPinOtpCard(
    ThemeData theme,
    ColorScheme scheme,
    bool isCloudReady,
    String? userEmail,
  ) {
    final isEmailLocked =
        userEmail != null && userEmail.trim().isNotEmpty;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _showForgotPinOtp = false;
                          _clearMessages();
                        }),
                  icon: const Icon(Icons.arrow_back),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    'Reset Offline PIN',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              isCloudReady
                  ? 'Verify your registered account password to set a new 4–8 digit offline PIN immediately.'
                  : 'Password reset requires Supabase cloud sync to be configured and an active internet connection.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            if (isCloudReady) ...[
              TextField(
                controller: _otpEmailCtrl,
                enabled: !_busy && !isEmailLocked,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: 'Registered Email Address',
                  prefixIcon: const Icon(Icons.email_outlined),
                  helperText: isEmailLocked
                      ? 'Locked to your signed-in cloud account'
                      : null,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _otpCodeCtrl,
                obscureText: _obscurePassword,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: 'Account Password',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _newPinCtrl,
                obscureText: _obscureNewPin,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                maxLength: 8,
                decoration: InputDecoration(
                  labelText: 'New PIN (4–8 digits)',
                  prefixIcon: const Icon(Icons.pin_outlined),
                  counterText: '',
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureNewPin
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                    onPressed: () =>
                        setState(() => _obscureNewPin = !_obscureNewPin),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _confirmNewPinCtrl,
                obscureText: _obscureNewPin,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                maxLength: 8,
                onSubmitted: (_) =>
                    _busy ? null : _verifyPasswordAndResetPin(userEmail),
                decoration: const InputDecoration(
                  labelText: 'Confirm New PIN',
                  prefixIcon: Icon(Icons.lock_reset_outlined),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy
                    ? null
                    : () => _verifyPasswordAndResetPin(userEmail),
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_circle_outline, size: 18),
                label: const Text('Verify Password & Reset PIN'),
              ),
            ] else
              OutlinedButton(
                onPressed: () => setState(() {
                  _showForgotPinOtp = false;
                  _clearMessages();
                }),
                child: const Text('Back to PIN Unlock'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocalModeCard(
    ThemeData theme,
    ColorScheme scheme, {
    required bool configConfigured,
    required bool isSafeClientKey,
    required String? initError,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.cloud_off_outlined, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Local Mode (Supabase not configured)',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              !isSafeClientKey
                  ? 'Refused to initialize because the supplied key looks like a server secret key (service_role / sb_secret_). Provide only the public anon or sb_publishable_ key.'
                  : initError != null
                  ? 'Supabase could not be initialized ($initError). The app continues safely in offline local mode.'
                  : configConfigured
                  ? 'Supabase configuration could not be initialized. All business data is saved safely to local SQLite.'
                  : 'No SUPABASE_URL / SUPABASE_ANON_KEY --dart-define values were provided at build time. '
                        'All business data is saved safely to local SQLite.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Text(
              'To enable optional cloud sync later, follow docs/SUPABASE_SETUP.md and run with '
              '--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _handleContinueOffline,
              icon: const Icon(Icons.arrow_forward, size: 18),
              label: const Text('Continue Offline'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCloudAuthCard(ThemeData theme, ColorScheme scheme) {
    final isSignUp = _mode == _AuthFormMode.signUp;
    final isForgot = _mode == _AuthFormMode.forgotPassword;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!isForgot) ...[
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(
                      alpha: 0.7,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _ModeTab(
                          label: 'Sign In',
                          selected: _mode == _AuthFormMode.signIn,
                          onTap: _busy
                              ? null
                              : () => setState(() {
                                  _mode = _AuthFormMode.signIn;
                                  _clearMessages();
                                }),
                        ),
                      ),
                      Expanded(
                        child: _ModeTab(
                          label: 'Sign Up',
                          selected: _mode == _AuthFormMode.signUp,
                          onTap: _busy
                              ? null
                              : () => setState(() {
                                  _mode = _AuthFormMode.signUp;
                                  _clearMessages();
                                }),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ] else ...[
                Row(
                  children: [
                    IconButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _mode = _AuthFormMode.signIn;
                              _clearMessages();
                            }),
                      icon: const Icon(Icons.arrow_back),
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Reset Password',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Enter your account email and we will send a password reset link.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (isSignUp) ...[
                TextFormField(
                  controller: _fullNameCtrl,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Full Name (optional)',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              TextFormField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                textInputAction: isForgot
                    ? TextInputAction.done
                    : TextInputAction.next,
                autofillHints: const [AutofillHints.email],
                onFieldSubmitted: isForgot
                    ? (_) => _busy ? null : _submitAuth()
                    : null,
                decoration: const InputDecoration(
                  labelText: 'Email Address',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
                validator: (v) {
                  final trimmed = v?.trim() ?? '';
                  if (!trimmed.contains('@') || !trimmed.contains('.')) {
                    return 'Enter a valid email address';
                  }
                  return null;
                },
              ),
              if (!isForgot) ...[
                const SizedBox(height: 14),
                TextFormField(
                  controller: _passwordCtrl,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.done,
                  autofillHints: [
                    isSignUp
                        ? AutofillHints.newPassword
                        : AutofillHints.password,
                  ],
                  onFieldSubmitted: (_) => _busy ? null : _submitAuth(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      tooltip: _obscurePassword
                          ? 'Show password'
                          : 'Hide password',
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () => setState(
                        () => _obscurePassword = !_obscurePassword,
                      ),
                    ),
                  ),
                  validator: (v) => (v == null || v.length < 6)
                      ? 'Minimum 6 characters'
                      : null,
                ),
              ],
              if (_mode == _AuthFormMode.signIn)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _mode = _AuthFormMode.forgotPassword;
                            _clearMessages();
                          }),
                    child: const Text('Forgot password?'),
                  ),
                )
              else
                const SizedBox(height: 18),
              FilledButton(
                onPressed: _busy ? null : _submitAuth,
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        isForgot
                            ? 'Send Reset Link'
                            : isSignUp
                            ? 'Create Account'
                            : 'Sign In',
                      ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Expanded(child: Divider()),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      'OR',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const Expanded(child: Divider()),
                ],
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: _busy ? null : _handleContinueOffline,
                icon: const Icon(Icons.offline_bolt_outlined, size: 18),
                label: const Text('Continue Offline'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSignedInCard(
    ThemeData theme,
    ColorScheme scheme, {
    required String? userEmail,
    required String userId,
    required String? activeBusinessName,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppTheme.success.withValues(alpha: 0.12),
                  foregroundColor: AppTheme.success,
                  child: const Icon(Icons.verified_user_outlined),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Signed in to Supabase Cloud',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        userEmail ?? 'N/A',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Cloud User ID: $userId',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontFamily: 'monospace',
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Local-only owner profile IDs are preserved to avoid breaking historical '
              'created_by / audit references. Use the audited button below to link your active business.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            if (activeBusinessName != null) ...[
              FilledButton.icon(
                onPressed: _busy ? null : _linkActiveBusiness,
                icon: const Icon(Icons.link, size: 18),
                label: Text('Link "$activeBusinessName" to Cloud'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _busy ? null : _queueMissingChildRecords,
                icon: const Icon(Icons.playlist_add_check, size: 18),
                label: const Text('Queue Missing Child Records'),
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _busy
                        ? null
                        : () {
                            final hasBiz =
                                (ref.read(businessesProvider).value ?? const [])
                                    .isNotEmpty;
                            context.go(hasBiz ? '/dashboard' : '/setup');
                          },
                    icon: const Icon(Icons.dashboard_outlined, size: 18),
                    label: const Text('Open App'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _signOut,
                    icon: const Icon(Icons.logout, size: 18),
                    label: const Text('Sign Out'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPinManagementCard(
    ThemeData theme,
    ColorScheme scheme,
    bool pinEnabled,
    bool pinUnlocked,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  pinEnabled ? Icons.shield_outlined : Icons.security_outlined,
                  color: pinEnabled ? AppTheme.success : AppTheme.brandNavy,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Offline PIN Lock',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        pinEnabled
                            ? 'Enabled on this device (salted SHA-256 hash, never synced).'
                            : 'Optional 4–8 digit lock to protect local data offline.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                if (!pinEnabled)
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _openSetOrChangePinDialog(hasExistingPin: false),
                    icon: const Icon(Icons.pin_outlined, size: 18),
                    label: const Text('Set Offline PIN'),
                  )
                else ...[
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _openSetOrChangePinDialog(hasExistingPin: true),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Change PIN'),
                  ),
                  if (pinUnlocked)
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () {
                              ref
                                  .read(localPinUnlockedProvider.notifier)
                                  .lock();
                              ref.read(offlineBypassProvider.notifier).reset();
                              setState(() {
                                _showForgotPinOtp = false;
                                _clearMessages();
                              });
                            },
                      icon: const Icon(Icons.lock_outline, size: 18),
                      label: const Text('Lock Now'),
                    ),
                  TextButton(
                    onPressed: _busy ? null : _openRemovePinDialog,
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.danger,
                    ),
                    child: const Text('Remove PIN'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _BrandPanel extends StatelessWidget {
  const _BrandPanel({
    required this.isWide,
    this.showBack = false,
    this.onBack,
  });

  final bool isWide;
  final bool showBack;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final gradient = const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFF0F233D),
          AppTheme.brandNavy,
          Color(0xFF155E75),
        ],
      ),
    );

    final badge = Container(
      width: isWide ? 96 : 72,
      height: isWide ? 96 : 72,
      decoration: BoxDecoration(
        color: const Color(0xFFF9F8F3),
        borderRadius: BorderRadius.circular(isWide ? 22 : 16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/images/vp_jewel_tech_mark.png',
        fit: BoxFit.cover,
      ),
    );

    if (isWide) {
      return Container(
        decoration: gradient,
        padding: const EdgeInsets.all(48),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            badge,
            const SizedBox(height: 24),
            const Text(
              'VPJEWELTECH',
              style: TextStyle(
                color: Colors.white,
                fontSize: 34,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.6,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Silver Wholesale & Manufacturing Management',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 36),
            const _BrandFeatureRow(
              icon: Icons.offline_pin_outlined,
              text: 'Offline-first SQLite with optional cloud sync',
            ),
            const SizedBox(height: 14),
            const _BrandFeatureRow(
              icon: Icons.scale_outlined,
              text: 'Exact fine-silver weight, touch & GST billing',
            ),
            const SizedBox(height: 14),
            const _BrandFeatureRow(
              icon: Icons.verified_user_outlined,
              text: 'Tenant-isolated cloud backup & local PIN lock',
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      decoration: gradient,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 26),
          child: Column(
            children: [
              if (showBack)
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    onPressed: onBack,
                    color: Colors.white,
                    icon: const Icon(Icons.arrow_back),
                  ),
                ),
              badge,
              const SizedBox(height: 12),
              const Text(
                'VPJEWELTECH',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Silver Wholesale & Manufacturing',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrandFeatureRow extends StatelessWidget {
  const _BrandFeatureRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: Colors.white.withValues(alpha: 0.9), size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 14,
            ),
          ),
        ),
      ],
    );
  }
}

class _ModeTab extends StatelessWidget {
  const _ModeTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected
                ? AppTheme.brandNavy
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _FeedbackBanner extends StatelessWidget {
  const _FeedbackBanner({
    required this.message,
    required this.color,
    required this.icon,
  });

  final String message;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: color, fontSize: 13.5),
            ),
          ),
        ],
      ),
    );
  }
}
