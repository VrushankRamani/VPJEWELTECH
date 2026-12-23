import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/services/demo_data_seeder.dart';
import '../../../core/sync/sync_providers.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/product.dart';
import '../../../shared/models/user_role.dart';
import '../../business_setup/application/business_providers.dart';
import 'backup_restore_card.dart';

/// Phase 2 expanded Settings screen.
///
/// Manages full business profile, configurable synced `business_settings`,
/// and device-local `device_series_code` (stored strictly in unsynced
/// `app_settings`).
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _formKey = GlobalKey<FormState>();

  // Business profile controllers.
  final _nameCtrl = TextEditingController();
  final _legalNameCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _pinCodeCtrl = TextEditingController();
  final _logoPathCtrl = TextEditingController();

  // Synced business_settings controllers.
  final _invoicePrefixCtrl = TextEditingController();
  final _orderPrefixCtrl = TextEditingController();
  final _batchPrefixCtrl = TextEditingController();
  final _receiptPrefixCtrl = TextEditingController();
  final _defaultGstPctCtrl = TextEditingController();
  final _markupPctCtrl = TextEditingController();
  final _deductionPctCtrl = TextEditingController();
  final _makingChargeRupeesCtrl = TextEditingController();
  final _wastagePctCtrl = TextEditingController();
  final _paymentTermsCtrl = TextEditingController();
  final _staleThresholdCtrl = TextEditingController();
  final _billFooterCtrl = TextEditingController();

  // Device-local (unsynced) app_settings controller.
  final _deviceCodeCtrl = TextEditingController();

  WeightUnit _weightUnit = WeightUnit.gram;
  RoundingPolicy _roundingPolicy = RoundingPolicy.halfUp;
  GstMode _gstMode = GstMode.configurable;
  MakingChargeMode _makingChargeMode = MakingChargeMode.perGram;
  bool _enableGst = true;
  bool _enableRawMaterial = true;
  bool _enableWip = false;
  bool _allowNegStockOverride = false;
  bool _enableCustomerRates = false;

  bool _isSaving = false;
  bool _isSyncing = false;
  String? _loadedBusinessId;
  int? _loadedSettingsVersion;

  @override
  void dispose() {
    for (final c in [
      _nameCtrl,
      _legalNameCtrl,
      _gstinCtrl,
      _phoneCtrl,
      _emailCtrl,
      _addressCtrl,
      _cityCtrl,
      _stateCtrl,
      _pinCodeCtrl,
      _logoPathCtrl,
      _invoicePrefixCtrl,
      _orderPrefixCtrl,
      _batchPrefixCtrl,
      _receiptPrefixCtrl,
      _defaultGstPctCtrl,
      _markupPctCtrl,
      _deductionPctCtrl,
      _makingChargeRupeesCtrl,
      _wastagePctCtrl,
      _paymentTermsCtrl,
      _staleThresholdCtrl,
      _billFooterCtrl,
      _deviceCodeCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _syncFieldsIfNeeded() {
    final business = ref.watch(activeBusinessProvider);
    final settings = ref.watch(activeBusinessSettingsProvider).value;
    final deviceCode = ref.watch(deviceSeriesCodeProvider).value;

    if (business == null || settings == null || deviceCode == null) return;
    if (_loadedBusinessId == business.id &&
        _loadedSettingsVersion == settings.version) {
      return;
    }

    _loadedBusinessId = business.id;
    _loadedSettingsVersion = settings.version;

    _nameCtrl.text = business.name;
    _legalNameCtrl.text = business.legalName ?? '';
    _gstinCtrl.text = business.gstin ?? '';
    _phoneCtrl.text = business.phone ?? '';
    _emailCtrl.text = business.email ?? '';
    _addressCtrl.text = business.address ?? '';
    _cityCtrl.text = business.city ?? '';
    _stateCtrl.text = business.state ?? '';
    _pinCodeCtrl.text = business.pinCode ?? '';
    _logoPathCtrl.text = business.logoPath ?? '';

    _invoicePrefixCtrl.text = settings.invoicePrefix;
    _orderPrefixCtrl.text = settings.orderPrefix;
    _batchPrefixCtrl.text = settings.batchPrefix;
    _receiptPrefixCtrl.text = settings.receiptPrefix;
    _defaultGstPctCtrl.text = PercentageBps.fromBps(
      settings.defaultGstBps,
    ).toPercentDecimal().toString();
    _markupPctCtrl.text = PercentageBps.fromBps(
      settings.defaultMarkupBps,
    ).toPercentDecimal().toString();
    _deductionPctCtrl.text = PercentageBps.fromBps(
      settings.defaultDeductionBps,
    ).toPercentDecimal().toString();
    _makingChargeRupeesCtrl.text = Money.fromPaise(
      settings.defaultMakingChargePaise,
    ).toRupeesDecimal().toString();
    _wastagePctCtrl.text = PercentageBps.fromBps(
      settings.defaultWastageBps,
    ).toPercentDecimal().toString();
    _paymentTermsCtrl.text = settings.defaultPaymentTermsDays.toString();
    _staleThresholdCtrl.text = settings.staleRateThresholdMinutes.toString();
    _billFooterCtrl.text = settings.billFooterTerms ?? '';

    _deviceCodeCtrl.text = deviceCode;

    _weightUnit = settings.defaultWeightUnit;
    _roundingPolicy = settings.roundingPolicy;
    _gstMode = settings.gstMode;
    _makingChargeMode = MakingChargeMode.fromDb(
      settings.defaultMakingChargeMode,
    );
    _enableGst = settings.enableGst;
    _enableRawMaterial = settings.enableRawMaterialTracking;
    _enableWip = settings.enableWipTracking;
    _allowNegStockOverride = settings.allowNegativeStockOverride;
    _enableCustomerRates = settings.enableCustomerSpecificRates;
  }

  String? _nullIfEmpty(TextEditingController ctrl) {
    final v = ctrl.text.trim();
    return v.isEmpty ? null : v;
  }

  int _parsePercentBps(TextEditingController ctrl) {
    final v = ctrl.text.trim();
    if (v.isEmpty) return 0;
    return PercentageBps.fromPercentString(v).bps;
  }

  Future<void> _triggerSyncNow() async {
    setState(() => _isSyncing = true);
    try {
      final report = await ref.read(syncControllerProvider.notifier).syncNow();
      if (!mounted) return;
      final message = !report.probed
          ? (report.errorMessage ?? 'Running locally (backend unreachable).')
          : 'Sync complete: ${report.pushedCount} pushed, '
                '${report.duplicateCount} deduped, '
                '${report.pulledCount} pulled, '
                '${report.conflictCount} conflicts, '
                '${report.failedCount} failed.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  Future<void> _save() async {
    final role =
        ref.read(activeBusinessRoleProvider).value ?? BusinessRole.owner;
    if (!role.canManageSettings) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Owner or manager role is required to modify business settings.',
          ),
        ),
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    final business = ref.read(activeBusinessProvider);
    final settings = ref.read(activeBusinessSettingsProvider).value;
    if (business == null || settings == null) return;

    setState(() => _isSaving = true);
    try {
      final repo = ref.read(businessRepositoryProvider);
      final owner = await repo.getLocalOwnerProfile();

      final gstBps = _parsePercentBps(_defaultGstPctCtrl);
      final markupBps = _parsePercentBps(_markupPctCtrl);
      final deductionBps = _parsePercentBps(_deductionPctCtrl);
      final wastageBps = _parsePercentBps(_wastagePctCtrl);
      final makingChargePaise = _makingChargeRupeesCtrl.text.trim().isEmpty
          ? 0
          : Money.fromRupeesString(
              _makingChargeRupeesCtrl.text,
              policy: _roundingPolicy,
            ).paise;

      await ref
          .read(businessesProvider.notifier)
          .updateBusiness(
            business.copyWith(
              name: _nameCtrl.text.trim(),
              legalName: _nullIfEmpty(_legalNameCtrl),
              gstin: _nullIfEmpty(_gstinCtrl)?.toUpperCase(),
              phone: _nullIfEmpty(_phoneCtrl),
              email: _nullIfEmpty(_emailCtrl),
              address: _nullIfEmpty(_addressCtrl),
              city: _nullIfEmpty(_cityCtrl),
              state: _nullIfEmpty(_stateCtrl),
              pinCode: _nullIfEmpty(_pinCodeCtrl),
              logoPath: _nullIfEmpty(_logoPathCtrl),
            ),
          );

      final updatedSettings = await repo.updateSettings(
        settings.copyWith(
          defaultWeightUnit: _weightUnit,
          roundingPolicy: _roundingPolicy,
          gstMode: _gstMode,
          enableGst: _enableGst,
          defaultGstBps: gstBps,
          invoicePrefix: _invoicePrefixCtrl.text.trim().toUpperCase(),
          orderPrefix: _orderPrefixCtrl.text.trim().toUpperCase(),
          batchPrefix: _batchPrefixCtrl.text.trim().toUpperCase(),
          receiptPrefix: _receiptPrefixCtrl.text.trim().toUpperCase(),
          defaultMarkupBps: markupBps,
          defaultDeductionBps: deductionBps,
          defaultMakingChargeMode: _makingChargeMode.dbValue,
          defaultMakingChargePaise: makingChargePaise,
          defaultWastageBps: wastageBps,
          defaultPaymentTermsDays: int.parse(_paymentTermsCtrl.text.trim()),
          staleRateThresholdMinutes: int.parse(_staleThresholdCtrl.text.trim()),
          enableRawMaterialTracking: _enableRawMaterial,
          enableWipTracking: _enableWip,
          allowNegativeStockOverride: _allowNegStockOverride,
          enableCustomerSpecificRates: _enableCustomerRates,
          billFooterTerms: _nullIfEmpty(_billFooterCtrl),
        ),
        actorProfileId: owner?.id,
      );

      await repo.setDeviceSeriesCode(_deviceCodeCtrl.text);
      _loadedSettingsVersion = updatedSettings.version;

      ref.invalidate(activeBusinessSettingsProvider);
      ref.invalidate(deviceSeriesCodeProvider);
      ref.invalidate(syncHealthProvider);
      ref.invalidate(auditLogCountProvider);

      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Settings saved locally.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to save settings: $e')));
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncFieldsIfNeeded();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final business = ref.watch(activeBusinessProvider);
    final settingsAsync = ref.watch(activeBusinessSettingsProvider);
    final syncHealth = ref.watch(syncHealthProvider).value;
    final auditCount = ref.watch(auditLogCountProvider).value ?? 0;

    final role =
        ref.watch(activeBusinessRoleProvider).value ?? BusinessRole.owner;
    final canManageSettings = role.canManageSettings;

    if (business == null || settingsAsync.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!canManageSettings) ...[
                Card(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: const Padding(
                    padding: EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Icon(Icons.lock_outline, size: 18),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Read-only settings: Owner or Manager role is required to modify business settings.',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              // 1. Business Profile
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Business Profile',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => context.push('/setup?add=1'),
                            icon: const Icon(
                              Icons.add_business_outlined,
                              size: 18,
                            ),
                            label: const Text('Add Business'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 16,
                        runSpacing: 16,
                        children: [
                          SizedBox(
                            width: 280,
                            child: TextFormField(
                              controller: _nameCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Business Name *',
                              ),
                              validator: (v) => AppValidators.requiredText(
                                v,
                                fieldName: 'Business name',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 280,
                            child: TextFormField(
                              controller: _legalNameCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Legal Name (optional)',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 260,
                            child: TextFormField(
                              controller: _gstinCtrl,
                              textCapitalization: TextCapitalization.characters,
                              decoration: const InputDecoration(
                                labelText: 'GSTIN (optional)',
                              ),
                              validator: AppValidators.optionalGstin,
                            ),
                          ),
                          SizedBox(
                            width: 240,
                            child: TextFormField(
                              controller: _phoneCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Phone',
                              ),
                              validator: AppValidators.optionalPhone,
                            ),
                          ),
                          SizedBox(
                            width: 280,
                            child: TextFormField(
                              controller: _emailCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Email (optional)',
                              ),
                              validator: AppValidators.optionalEmail,
                            ),
                          ),
                          SizedBox(
                            width: 240,
                            child: TextFormField(
                              controller: _cityCtrl,
                              decoration: const InputDecoration(
                                labelText: 'City',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 240,
                            child: TextFormField(
                              controller: _stateCtrl,
                              decoration: const InputDecoration(
                                labelText: 'State',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 200,
                            child: TextFormField(
                              controller: _pinCodeCtrl,
                              decoration: const InputDecoration(
                                labelText: 'PIN Code',
                              ),
                              keyboardType: TextInputType.number,
                              validator: AppValidators.optionalPinCode,
                            ),
                          ),
                          SizedBox(
                            width: 340,
                            child: TextFormField(
                              controller: _logoPathCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Logo File Path (optional)',
                                hintText: 'Optional path for business branding',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _addressCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Business Address',
                        ),
                        maxLines: 2,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 2. Synced Business Defaults
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Synced Business Defaults (Tax, Pricing & Numbering)',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 16,
                        runSpacing: 16,
                        children: [
                          SizedBox(
                            width: 220,
                            child: DropdownButtonFormField<WeightUnit>(
                              initialValue: _weightUnit,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Weight Unit',
                              ),
                              items: [
                                for (final unit in WeightUnit.values)
                                  DropdownMenuItem(
                                    value: unit,
                                    child: Text(
                                      unit.label,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) {
                                if (v != null) setState(() => _weightUnit = v);
                              },
                            ),
                          ),
                          SizedBox(
                            width: 260,
                            child: DropdownButtonFormField<RoundingPolicy>(
                              initialValue: _roundingPolicy,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Rounding Policy',
                              ),
                              items: [
                                for (final p in RoundingPolicy.values)
                                  DropdownMenuItem(
                                    value: p,
                                    child: Text(
                                      p.label,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _roundingPolicy = v);
                                }
                              },
                            ),
                          ),
                          SizedBox(
                            width: 260,
                            child: DropdownButtonFormField<GstMode>(
                              initialValue: _gstMode,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'GST Mode',
                              ),
                              items: [
                                for (final m in GstMode.values)
                                  DropdownMenuItem(
                                    value: m,
                                    child: Text(
                                      m.label,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) {
                                if (v != null) setState(() => _gstMode = v);
                              },
                            ),
                          ),
                          SizedBox(
                            width: 190,
                            child: TextFormField(
                              controller: _defaultGstPctCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Default GST %',
                              ),
                              validator: AppValidators.nonNegativePercent,
                            ),
                          ),
                          SizedBox(
                            width: 190,
                            child: TextFormField(
                              controller: _markupPctCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Default Markup %',
                              ),
                              validator: AppValidators.nonNegativePercent,
                            ),
                          ),
                          SizedBox(
                            width: 220,
                            child: TextFormField(
                              controller: _deductionPctCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Fine-Silver Deduction %',
                                helperText: 'Separate from selling markup',
                              ),
                              validator: AppValidators.nonNegativePercent,
                            ),
                          ),
                          SizedBox(
                            width: 240,
                            child: DropdownButtonFormField<MakingChargeMode>(
                              initialValue: _makingChargeMode,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Making Charge Mode',
                              ),
                              items: [
                                for (final m in MakingChargeMode.values)
                                  DropdownMenuItem(
                                    value: m,
                                    child: Text(
                                      m.label,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _makingChargeMode = v);
                                }
                              },
                            ),
                          ),
                          SizedBox(
                            width: 210,
                            child: TextFormField(
                              controller: _makingChargeRupeesCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Default Making (₹)',
                              ),
                              validator: (v) =>
                                  AppValidators.optionalNonNegativeAmount(
                                    v,
                                    fieldName: 'Making charge',
                                  ),
                            ),
                          ),
                          SizedBox(
                            width: 190,
                            child: TextFormField(
                              controller: _wastagePctCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Default Wastage %',
                              ),
                              validator: AppValidators.nonNegativePercent,
                            ),
                          ),
                          SizedBox(
                            width: 200,
                            child: TextFormField(
                              controller: _paymentTermsCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Payment Terms (days)',
                              ),
                              keyboardType: TextInputType.number,
                              validator: (v) => AppValidators.nonNegativeInt(
                                v,
                                fieldName: 'Payment terms',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 230,
                            child: TextFormField(
                              controller: _staleThresholdCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Stale Rate Threshold (min)',
                              ),
                              keyboardType: TextInputType.number,
                              validator: (v) => AppValidators.positiveInt(
                                v,
                                fieldName: 'Stale rate threshold',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Document Prefixes',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 16,
                        runSpacing: 16,
                        children: [
                          SizedBox(
                            width: 160,
                            child: TextFormField(
                              controller: _invoicePrefixCtrl,
                              textCapitalization: TextCapitalization.characters,
                              decoration: const InputDecoration(
                                labelText: 'Invoice Prefix *',
                              ),
                              validator: (v) => AppValidators.requiredText(
                                v,
                                fieldName: 'Invoice prefix',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 160,
                            child: TextFormField(
                              controller: _orderPrefixCtrl,
                              textCapitalization: TextCapitalization.characters,
                              decoration: const InputDecoration(
                                labelText: 'Order Prefix *',
                              ),
                              validator: (v) => AppValidators.requiredText(
                                v,
                                fieldName: 'Order prefix',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 160,
                            child: TextFormField(
                              controller: _batchPrefixCtrl,
                              textCapitalization: TextCapitalization.characters,
                              decoration: const InputDecoration(
                                labelText: 'Batch Prefix *',
                              ),
                              validator: (v) => AppValidators.requiredText(
                                v,
                                fieldName: 'Batch prefix',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 180,
                            child: TextFormField(
                              controller: _receiptPrefixCtrl,
                              textCapitalization: TextCapitalization.characters,
                              decoration: const InputDecoration(
                                labelText: 'Fine Receipt Prefix *',
                              ),
                              validator: (v) => AppValidators.requiredText(
                                v,
                                fieldName: 'Receipt prefix',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _billFooterCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Bill Footer / Terms (optional)',
                        ),
                        maxLines: 3,
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Enable GST billing by default'),
                        value: _enableGst,
                        onChanged: (v) => setState(() => _enableGst = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Track raw silver material'),
                        value: _enableRawMaterial,
                        onChanged: (v) =>
                            setState(() => _enableRawMaterial = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Track work in progress (WIP)'),
                        value: _enableWip,
                        onChanged: (v) => setState(() => _enableWip = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Enable customer-specific rate rules',
                        ),
                        value: _enableCustomerRates,
                        onChanged: (v) =>
                            setState(() => _enableCustomerRates = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Allow negative stock override (with permission & audit reason)',
                        ),
                        value: _allowNegStockOverride,
                        onChanged: (v) =>
                            setState(() => _allowNegStockOverride = v),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 3. Device-local settings
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Device-Local Configuration (Not Synced)',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Stored in local app_settings so syncing business settings between devices never overwrites another device\'s offline invoice series.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: 260,
                        child: TextFormField(
                          controller: _deviceCodeCtrl,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(
                            labelText: 'Device Series Code *',
                            hintText: 'D1',
                          ),
                          validator: AppValidators.deviceSeriesCode,
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 12),
                      Text(
                        'Sync Queue: ${syncHealth?.pendingCount ?? 0} pending • '
                        '${syncHealth?.failedCount ?? 0} failed • '
                        '${syncHealth?.conflictCount ?? 0} conflicts  |  '
                        'Audit Logs: $auditCount  |  '
                        'Last Cloud Sync: ${AppFormatters.formatIsoDateTime(syncHealth?.lastSuccessfulSyncAt)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _isSyncing ? null : _triggerSyncNow,
                            icon: _isSyncing
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.sync, size: 18),
                            label: const Text('Sync now'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () =>
                                context.push('/settings/sync-conflicts'),
                            icon: const Icon(Icons.compare_arrows, size: 18),
                            label: Text(
                              'Conflict Review (${syncHealth?.conflictCount ?? 0})',
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => context.push('/auth'),
                            icon: const Icon(Icons.cloud_outlined, size: 18),
                            label: const Text('Cloud Account'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              try {
                                final msg =
                                    await DemoDataSeeder.seedSampleWorkflow(
                                      ref,
                                    );
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(
                                  context,
                                ).showSnackBar(SnackBar(content: Text(msg)));
                              } catch (e) {
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Demo load failed: $e'),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.science_outlined, size: 18),
                            label: const Text('Load Demo Data'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              // Dedicated Demo Data card with Full Test Case + Expected Totals
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Demo Data & Master Test Case',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Loads an isolated "Test Silver Works" business (+ "Other Silver House" for isolation checks) without touching your existing businesses.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.tonalIcon(
                        onPressed: () async {
                          try {
                            final msg = await DemoDataSeeder.seedFullTestCase(
                              ref,
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(
                              context,
                            ).showSnackBar(SnackBar(content: Text(msg)));
                          } catch (e) {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Test case load failed: $e'),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.fact_check_outlined, size: 18),
                        label: const Text(
                          'Load Full Test Case (Test Silver Works)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      Theme(
                        data: theme.copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: Text(
                            'Expected Test Case Totals',
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          children: const [
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('Active Sales (excl. cancelled)'),
                              trailing: Text('Rs. 1,60,920.75'),
                            ),
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                'Net Dues (Cust A 51,220.75 / B -3,500)',
                              ),
                              trailing: Text('Rs. 47,720.75'),
                            ),
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                'Posted Payments (incl. 14,700 metal)',
                              ),
                              trailing: Text('Rs. 1,12,200.00'),
                            ),
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('Shop Raw Silver / Scrap'),
                              trailing: Text('900.000 g / 80.000 g'),
                            ),
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('Customer Fine Silver (separate)'),
                              trailing: Text('1,024.500 g'),
                            ),
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('Mfg Unexplained Diff (Batch 2)'),
                              trailing: Text('5.000 g'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const BackupRestoreCard(),
              const SizedBox(height: 20),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: (_isSaving || !canManageSettings) ? null : _save,
                  icon: _isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined),
                  label: const Text('Save Settings'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
