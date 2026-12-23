import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/core_providers.dart';
import '../../../core/services/backup_service.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../../auth/presentation/cloud_sync_settings_card.dart';
import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';

/// Phase 2 fully editable Business Settings screen covering:
/// 1. Business profile & local logo picker
/// 2. Invoice preferences (preserving device-prefixed numbering)
/// 3. Silver pricing & markup defaults (with live fixed-precision preview)
/// 4. Fine silver defaults (kept strictly separate from selling markup)
/// 5. Making charges & wastage defaults
/// 6. Local business switcher
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _formKey = GlobalKey<FormState>();

  final _businessNameCtrl = TextEditingController();
  final _ownerNameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();

  final _invoicePrefixCtrl = TextEditingController();
  final _invoiceFooterCtrl = TextEditingController();
  final _paymentTermsCtrl = TextEditingController();
  final _defaultGstPctCtrl = TextEditingController();
  final _creditLimitCtrl = TextEditingController();

  final _markupPctCtrl = TextEditingController();
  final _staleHoursCtrl = TextEditingController();

  final _fineDeductionPctCtrl = TextEditingController();

  final _makingChargePaiseCtrl = TextEditingController();
  final _wastagePctCtrl = TextEditingController();

  String? _loadedBusinessId;
  String? _logoPath;
  bool _gstEnabled = false;
  bool _includeFy = true;
  String _weightUnit = 'g';
  RoundingMode _roundingMode = RoundingMode.halfUp;
  String _invoiceTotalRounding = 'none';
  bool _manualRateFallback = true;
  bool _customerSpecificPricing = false;
  FineDeductionBasis _fineDeductionBasis = FineDeductionBasis.none;
  FineValuationMode _fineValuationMode = FineValuationMode.formula;
  MakingChargeMethod _makingChargeMethod = MakingChargeMethod.perGram;
  WastageMethod _wastageMethod = WastageMethod.none;

  bool _dirty = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _businessNameCtrl.dispose();
    _ownerNameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _cityCtrl.dispose();
    _stateCtrl.dispose();
    _pinCtrl.dispose();
    _gstinCtrl.dispose();
    _invoicePrefixCtrl.dispose();
    _invoiceFooterCtrl.dispose();
    _paymentTermsCtrl.dispose();
    _defaultGstPctCtrl.dispose();
    _creditLimitCtrl.dispose();
    _markupPctCtrl.dispose();
    _staleHoursCtrl.dispose();
    _fineDeductionPctCtrl.dispose();
    _makingChargePaiseCtrl.dispose();
    _wastagePctCtrl.dispose();
    super.dispose();
  }

  void _populateFrom(ActiveBusinessSummary active) {
    final b = active.business;
    final s = active.settings;

    _loadedBusinessId = b.id;
    _businessNameCtrl.text = b.name;
    _ownerNameCtrl.text = active.profile.fullName;
    _phoneCtrl.text = b.phone ?? '';
    _emailCtrl.text = b.email ?? '';
    _addressCtrl.text = b.address ?? '';
    _cityCtrl.text = b.city ?? '';
    _stateCtrl.text = b.state ?? '';
    _pinCtrl.text = b.pinCode ?? '';
    _gstinCtrl.text = b.gstin ?? '';
    _logoPath = b.logoPath;

    _invoicePrefixCtrl.text = s.invoicePrefix;
    _invoiceFooterCtrl.text = s.invoiceFooterTerms ?? '';
    _paymentTermsCtrl.text = s.defaultPaymentTermsDays.toString();
    _defaultGstPctCtrl.text = _formatPct(s.defaultGstRatePctX10000);
    _creditLimitCtrl.text = s.defaultCreditLimitPaise == null
        ? ''
        : MoneyPaise(
            s.defaultCreditLimitPaise!,
          ).formatInr(includeSymbol: false).replaceAll(',', '');

    _markupPctCtrl.text = _formatPct(s.defaultSilverMarkupPctX10000);
    _staleHoursCtrl.text = s.staleRateThresholdHours.toString();

    _fineDeductionPctCtrl.text = _formatPct(s.defaultFineDeductionPctX10000);
    _fineDeductionBasis = s.defaultFineDeductionBasis;
    _fineValuationMode = s.defaultFineValuationMode;

    _makingChargeMethod = MakingChargeMethod.fromDbValue(
      s.defaultMakingChargeMethod,
    );
    _makingChargePaiseCtrl.text = s.defaultMakingChargePaise == 0
        ? ''
        : MoneyPaise(
            s.defaultMakingChargePaise,
          ).formatInr(includeSymbol: false).replaceAll(',', '');
    _wastageMethod = WastageMethod.fromDbValue(s.defaultWastageMethod);
    _wastagePctCtrl.text = _formatPct(s.defaultWastagePctX10000);

    _gstEnabled = s.gstEnabled;
    _includeFy = s.invoiceNumberIncludeFy;
    _weightUnit = s.defaultWeightUnit;
    _roundingMode = s.roundingMode;
    _invoiceTotalRounding = s.invoiceTotalRounding;
    _manualRateFallback = s.manualRateFallbackEnabled;
    _customerSpecificPricing = s.customerSpecificPricingEnabled;
    _dirty = false;
    _error = null;
  }

  String _formatPct(int pctX10000) {
    if (pctX10000 == 0) return '0';
    return PercentageX10000(pctX10000).format().replaceAll('%', '');
  }

  Future<void> _pickLogo(String businessId) async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
      );
      final path = result.isEmpty ? null : result.first.path;
      if (path == null) return;
      final savedPath = await ref
          .read(logoStorageServiceProvider)
          .saveBusinessLogo(businessId: businessId, sourcePath: path);
      setState(() {
        _logoPath = savedPath;
        _dirty = true;
        _error = null;
      });
    } catch (e) {
      setState(() {
        _error = e.toString().replaceFirst('Invalid argument(s): ', '');
      });
    }
  }

  Future<void> _save(ActiveBusinessSummary active) async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final input = UpdateBusinessSettingsInput(
        businessName: _businessNameCtrl.text,
        ownerName: _ownerNameCtrl.text,
        phone: _phoneCtrl.text,
        email: _emailCtrl.text,
        address: _addressCtrl.text,
        city: _cityCtrl.text,
        state: _stateCtrl.text,
        pinCode: _pinCtrl.text,
        gstin: _gstinCtrl.text,
        logoPath: _logoPath,
        invoicePrefix: _invoicePrefixCtrl.text,
        invoiceFooterTerms: _invoiceFooterCtrl.text,
        defaultPaymentTermsDays: int.parse(_paymentTermsCtrl.text.trim()),
        invoiceNumberIncludeFy: _includeFy,
        gstEnabled: _gstEnabled,
        defaultGstRatePctX10000: _defaultGstPctCtrl.text.trim().isEmpty
            ? 0
            : PercentageX10000.parse(_defaultGstPctCtrl.text).value,
        defaultWeightUnit: _weightUnit,
        defaultSilverMarkupPctX10000: _markupPctCtrl.text.trim().isEmpty
            ? 0
            : PercentageX10000.parse(_markupPctCtrl.text).value,
        roundingMode: _roundingMode,
        invoiceTotalRounding: _invoiceTotalRounding,
        manualRateFallbackEnabled: _manualRateFallback,
        defaultFineDeductionPctX10000: _fineDeductionPctCtrl.text.trim().isEmpty
            ? 0
            : PercentageX10000.parse(_fineDeductionPctCtrl.text).value,
        defaultFineDeductionBasis: _fineDeductionBasis,
        defaultFineValuationMode: _fineValuationMode,
        defaultMakingChargeMethod: _makingChargeMethod.dbValue,
        defaultMakingChargePaise: _makingChargePaiseCtrl.text.trim().isEmpty
            ? 0
            : MoneyPaise.parse(_makingChargePaiseCtrl.text).paise,
        defaultWastageMethod: _wastageMethod.dbValue,
        defaultWastagePctX10000: _wastagePctCtrl.text.trim().isEmpty
            ? 0
            : PercentageX10000.parse(_wastagePctCtrl.text).value,
        staleRateThresholdHours: int.parse(_staleHoursCtrl.text.trim()),
        defaultCreditLimitPaise: _creditLimitCtrl.text.trim().isEmpty
            ? null
            : MoneyPaise.parse(_creditLimitCtrl.text).paise,
        customerSpecificPricingEnabled: _customerSpecificPricing,
      );

      final updated = await ref
          .read(activeBusinessProvider.notifier)
          .updateSettings(input);

      if (mounted) {
        setState(() {
          _populateFrom(updated);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Business settings saved.')),
        );
      }
    } catch (e) {
      setState(() {
        _error = e
            .toString()
            .replaceFirst('Invalid argument(s): ', '')
            .replaceFirst('FormatException: ', '');
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _previewInvoiceNumber(ActiveBusinessSummary active) {
    final prefix = _invoicePrefixCtrl.text.trim().isEmpty
        ? 'INV'
        : _invoicePrefixCtrl.text.trim().toUpperCase();
    final deviceCode = active.device?.deviceCode ?? 'W1';
    if (_includeFy) return '$prefix-2627-$deviceCode-0001';
    return '$prefix-$deviceCode-0001';
  }

  String _markupPreviewLine() {
    try {
      final markup = _markupPctCtrl.text.trim().isEmpty
          ? PercentageX10000.zero
          : PercentageX10000.parse(_markupPctCtrl.text);
      final r1 = RatePerKgPaise.parse(
        '150000',
      ).applyMarkup(markup, rounding: _roundingMode);
      final r2 = RatePerKgPaise.parse(
        '200000',
      ).applyMarkup(markup, rounding: _roundingMode);
      return 'Preview at ${markup.format()}: '
          '₹1,50,000/kg → ${r1.formatInrPerKg()}  |  '
          '₹2,00,000/kg → ${r2.formatInrPerKg()}';
    } catch (_) {
      return 'Enter a valid markup percentage (0%–100%) to preview.';
    }
  }

  String _fineSilverReferenceLine() {
    final gross = WeightMg.parseGrams('1000');
    final fine = gross.fineWeight(TouchX100.parse('925'));
    final rate = RateMicroInrPerG.parse('150');
    final fineVal = rate.valueForWeight(fine);
    final accepted = fineVal.applyDeduction(PercentageX10000.parse('2'));
    return 'Reference check (1,000 g @ 925 touch = ${fine.formatGrams(trimTrailingZeros: true)} fine × ₹150/g = ${fineVal.formatInr()}): '
        'Less 2% deduction = ${accepted.formatInr()}';
  }

  @override
  Widget build(BuildContext context) {
    final activeAsync = ref.watch(activeBusinessProvider);
    final businessesAsync = ref.watch(businessesListProvider);

    return activeAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) =>
          ErrorStateView(message: 'Failed to load settings: $err'),
      data: (active) {
        if (active == null) {
          return const Center(child: Text('No active business selected.'));
        }
        if (_loadedBusinessId != active.business.id) {
          _populateFrom(active);
        }
        final businesses = businessesAsync.value ?? const [];

        return PopScope(
          canPop: !_dirty,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Form(
                  key: _formKey,
                  onChanged: () {
                    if (!_dirty) setState(() => _dirty = true);
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_error != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFFECACA)),
                          ),
                          child: Text(
                            _error!,
                            style: const TextStyle(color: Color(0xFF991B1B)),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // 1. Business Profile
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Business Profile',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                  FilledButton.tonalIcon(
                                    onPressed: () =>
                                        context.push('/setup?add=true'),
                                    icon: const Icon(
                                      Icons.add_business_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('Add Business'),
                                  ),
                                ],
                              ),
                              const Divider(height: 24),
                              _LogoRow(
                                logoPath: _logoPath,
                                onPick: () => _pickLogo(active.business.id),
                                onClear: _logoPath == null
                                    ? null
                                    : () => setState(() {
                                        _logoPath = null;
                                        _dirty = true;
                                      }),
                              ),
                              const SizedBox(height: 16),
                              _Pair(
                                first: TextFormField(
                                  controller: _businessNameCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Business Name *',
                                  ),
                                  validator: (v) =>
                                      (v == null || v.trim().isEmpty)
                                      ? 'Business name is required.'
                                      : null,
                                ),
                                second: TextFormField(
                                  controller: _ownerNameCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Owner Name *',
                                  ),
                                  validator: (v) =>
                                      (v == null || v.trim().isEmpty)
                                      ? 'Owner name is required.'
                                      : null,
                                ),
                              ),
                              const SizedBox(height: 12),
                              _Pair(
                                first: TextFormField(
                                  controller: _phoneCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Mobile / Phone',
                                  ),
                                  validator: (v) => Validators.validatePhone(
                                    v,
                                    required: false,
                                  ),
                                ),
                                second: TextFormField(
                                  controller: _emailCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Email',
                                  ),
                                  validator: Validators.validateEmail,
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _addressCtrl,
                                maxLines: 2,
                                decoration: const InputDecoration(
                                  labelText: 'Business Address',
                                ),
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                children: [
                                  SizedBox(
                                    width: 220,
                                    child: TextFormField(
                                      controller: _cityCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'City',
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 220,
                                    child: TextFormField(
                                      controller: _stateCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'State',
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 160,
                                    child: TextFormField(
                                      controller: _pinCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'PIN Code',
                                      ),
                                      validator: Validators.validatePinCode,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _gstinCtrl,
                                textCapitalization:
                                    TextCapitalization.characters,
                                decoration: const InputDecoration(
                                  labelText: 'GSTIN (optional)',
                                ),
                                validator: Validators.validateGstin,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // 2. Invoice Preferences
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Invoice Preferences',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Device-prefixed numbering format preview: ${_previewInvoiceNumber(active)} '
                                '(Device ${active.device?.deviceCode ?? '-'} • issued snapshots are never altered).',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF475569),
                                ),
                              ),
                              const Divider(height: 24),
                              _Pair(
                                first: TextFormField(
                                  controller: _invoicePrefixCtrl,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  decoration: const InputDecoration(
                                    labelText: 'Invoice Prefix *',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                  validator: (v) {
                                    final code = (v ?? '').trim().toUpperCase();
                                    if (!RegExp(
                                      r'^[A-Z0-9_-]{1,12}$',
                                    ).hasMatch(code)) {
                                      return 'Use 1–12 A–Z, 0–9, _ or -.';
                                    }
                                    return null;
                                  },
                                ),
                                second: TextFormField(
                                  controller: _paymentTermsCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Default Payment Terms (days)',
                                  ),
                                  validator: (v) {
                                    final parsed = int.tryParse(
                                      (v ?? '').trim(),
                                    );
                                    if (parsed == null || parsed < 0) {
                                      return 'Enter 0 or positive whole days.';
                                    }
                                    return null;
                                  },
                                ),
                              ),
                              const SizedBox(height: 12),
                              _Pair(
                                first: DropdownButtonFormField<String>(
                                  isExpanded: true,
                                  initialValue: _weightUnit,
                                  decoration: const InputDecoration(
                                    labelText: 'Default Weight Unit',
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                      value: 'g',
                                      child: Text('Gram (g)'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'kg',
                                      child: Text('Kilogram (kg)'),
                                    ),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) {
                                      setState(() {
                                        _weightUnit = v;
                                        _dirty = true;
                                      });
                                    }
                                  },
                                ),
                                second: TextFormField(
                                  controller: _creditLimitCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: const InputDecoration(
                                    labelText: 'Default Credit Limit (INR)',
                                  ),
                                  validator: (v) {
                                    if (v == null || v.trim().isEmpty) {
                                      return null;
                                    }
                                    try {
                                      if (MoneyPaise.parse(v).paise < 0) {
                                        return 'Cannot be negative.';
                                      }
                                      return null;
                                    } on FormatException catch (e) {
                                      return e.message;
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(height: 8),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text(
                                  'Include Financial Year in Invoice Number',
                                ),
                                value: _includeFy,
                                onChanged: (v) => setState(() {
                                  _includeFy = v;
                                  _dirty = true;
                                }),
                              ),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Enable GST Invoice Mode'),
                                value: _gstEnabled,
                                onChanged: (v) => setState(() {
                                  _gstEnabled = v;
                                  _dirty = true;
                                }),
                              ),
                              if (_gstEnabled) ...[
                                const SizedBox(height: 8),
                                SizedBox(
                                  width: 240,
                                  child: TextFormField(
                                    controller: _defaultGstPctCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Default GST Rate (%)',
                                    ),
                                    validator: _validatePercentage,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _invoiceFooterCtrl,
                                maxLines: 2,
                                decoration: const InputDecoration(
                                  labelText: 'Invoice Footer / Terms',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // 3. Silver Pricing & Markup Settings
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Silver Pricing & Selling Markup',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Selling markup is separate from fine silver deduction. Formula: selling_rate = market_rate × (1 + markup / 100).',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF475569),
                                ),
                              ),
                              const Divider(height: 24),
                              _Pair(
                                first: TextFormField(
                                  controller: _markupPctCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: const InputDecoration(
                                    labelText: 'Default Silver Markup (%)',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                  validator: _validatePercentage,
                                ),
                                second: TextFormField(
                                  controller: _staleHoursCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Stale Rate Threshold (hours)',
                                  ),
                                  validator: (v) {
                                    final parsed = int.tryParse(
                                      (v ?? '').trim(),
                                    );
                                    if (parsed == null || parsed <= 0) {
                                      return 'Must be at least 1 hour.';
                                    }
                                    return null;
                                  },
                                ),
                              ),
                              const SizedBox(height: 10),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF0F9FF),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFBAE6FD),
                                  ),
                                ),
                                child: Text(
                                  _markupPreviewLine(),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF0C4A6E),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              _Pair(
                                first: DropdownButtonFormField<RoundingMode>(
                                  isExpanded: true,
                                  initialValue: _roundingMode,
                                  decoration: const InputDecoration(
                                    labelText: 'Rounding Mode',
                                  ),
                                  items: [
                                    for (final m in RoundingMode.values)
                                      DropdownMenuItem(
                                        value: m,
                                        child: Text(m.dbValue),
                                      ),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) {
                                      setState(() {
                                        _roundingMode = v;
                                        _dirty = true;
                                      });
                                    }
                                  },
                                ),
                                second: DropdownButtonFormField<String>(
                                  isExpanded: true,
                                  initialValue: _invoiceTotalRounding,
                                  decoration: const InputDecoration(
                                    labelText: 'Invoice Total Rounding',
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                      value: 'none',
                                      child: Text('None (keep paise)'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'nearest_rupee',
                                      child: Text('Nearest Rupee (₹1)'),
                                    ),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) {
                                      setState(() {
                                        _invoiceTotalRounding = v;
                                        _dirty = true;
                                      });
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(height: 8),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text(
                                  'Allow Manual Silver Rate Fallback',
                                ),
                                value: _manualRateFallback,
                                onChanged: (v) => setState(() {
                                  _manualRateFallback = v;
                                  _dirty = true;
                                }),
                              ),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text(
                                  'Enable Customer-Specific Pricing Overrides',
                                ),
                                subtitle: const Text(
                                  'Enables future override rules (Phase 4)',
                                ),
                                value: _customerSpecificPricing,
                                onChanged: (v) => setState(() {
                                  _customerSpecificPricing = v;
                                  _dirty = true;
                                }),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // 4. Fine Silver Settings (Separate from Markup)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Fine Silver Defaults (Separate from Selling Markup)',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const Divider(height: 24),
                              Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                children: [
                                  SizedBox(
                                    width: 220,
                                    child: TextFormField(
                                      controller: _fineDeductionPctCtrl,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                            decimal: true,
                                          ),
                                      decoration: const InputDecoration(
                                        labelText: 'Default Deduction (%)',
                                      ),
                                      validator: _validatePercentage,
                                    ),
                                  ),
                                  SizedBox(
                                    width: 240,
                                    child:
                                        DropdownButtonFormField<
                                          FineDeductionBasis
                                        >(
                                          isExpanded: true,
                                          initialValue: _fineDeductionBasis,
                                          decoration: const InputDecoration(
                                            labelText: 'Deduction Basis',
                                          ),
                                          items: [
                                            for (final b
                                                in FineDeductionBasis.values)
                                              DropdownMenuItem(
                                                value: b,
                                                child: Text(b.label),
                                              ),
                                          ],
                                          onChanged: (v) {
                                            if (v != null) {
                                              setState(() {
                                                _fineDeductionBasis = v;
                                                _dirty = true;
                                              });
                                            }
                                          },
                                        ),
                                  ),
                                  SizedBox(
                                    width: 240,
                                    child:
                                        DropdownButtonFormField<
                                          FineValuationMode
                                        >(
                                          isExpanded: true,
                                          initialValue: _fineValuationMode,
                                          decoration: const InputDecoration(
                                            labelText: 'Valuation Mode',
                                          ),
                                          items: [
                                            for (final m
                                                in FineValuationMode.values)
                                              DropdownMenuItem(
                                                value: m,
                                                child: Text(m.label),
                                              ),
                                          ],
                                          onChanged: (v) {
                                            if (v != null) {
                                              setState(() {
                                                _fineValuationMode = v;
                                                _dirty = true;
                                              });
                                            }
                                          },
                                        ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFCBD5E1),
                                  ),
                                ),
                                child: Text(
                                  _fineSilverReferenceLine(),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF334155),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // 5. Making Charges & Wastage
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Making Charges & Wastage Defaults',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const Divider(height: 24),
                              _Pair(
                                first:
                                    DropdownButtonFormField<MakingChargeMethod>(
                                      isExpanded: true,
                                      initialValue: _makingChargeMethod,
                                      decoration: const InputDecoration(
                                        labelText: 'Making Charge Basis',
                                      ),
                                      items: [
                                        for (final m
                                            in MakingChargeMethod.values)
                                          DropdownMenuItem(
                                            value: m,
                                            child: Text(m.label),
                                          ),
                                      ],
                                      onChanged: (v) {
                                        if (v != null) {
                                          setState(() {
                                            _makingChargeMethod = v;
                                            _dirty = true;
                                          });
                                        }
                                      },
                                    ),
                                second: TextFormField(
                                  controller: _makingChargePaiseCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: const InputDecoration(
                                    labelText: 'Default Making Charge (INR)',
                                  ),
                                  validator: (v) {
                                    if (v == null || v.trim().isEmpty) {
                                      return null;
                                    }
                                    try {
                                      if (MoneyPaise.parse(v).paise < 0) {
                                        return 'Cannot be negative.';
                                      }
                                      return null;
                                    } on FormatException catch (e) {
                                      return e.message;
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(height: 12),
                              _Pair(
                                first: DropdownButtonFormField<WastageMethod>(
                                  isExpanded: true,
                                  initialValue: _wastageMethod,
                                  decoration: const InputDecoration(
                                    labelText: 'Wastage Basis',
                                  ),
                                  items: [
                                    for (final m in WastageMethod.values)
                                      DropdownMenuItem(
                                        value: m,
                                        child: Text(m.label),
                                      ),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) {
                                      setState(() {
                                        _wastageMethod = v;
                                        _dirty = true;
                                      });
                                    }
                                  },
                                ),
                                second: TextFormField(
                                  controller: _wastagePctCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: const InputDecoration(
                                    labelText: 'Default Wastage (%)',
                                  ),
                                  validator: _validatePercentage,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Save / Reset Bar
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: (!_dirty || _saving)
                                ? null
                                : () => setState(() => _populateFrom(active)),
                            child: const Text('Reset Changes'),
                          ),
                          FilledButton.icon(
                            onPressed: _saving ? null : () => _save(active),
                            icon: _saving
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.save_outlined),
                            label: const Text('Save Settings'),
                          ),
                        ],
                      ),

                      if (businesses.length > 1) ...[
                        const SizedBox(height: 20),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Switch Local Business',
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 8),
                                RadioGroup<String>(
                                  groupValue: active.business.id,
                                  onChanged: (id) async {
                                    if (id != null &&
                                        id != active.business.id) {
                                      await ref
                                          .read(activeBusinessProvider.notifier)
                                          .switchBusiness(id);
                                    }
                                  },
                                  child: Column(
                                    children: [
                                      for (final b in businesses)
                                        RadioListTile<String>(
                                          contentPadding: EdgeInsets.zero,
                                          value: b.id,
                                          title: Text(b.name),
                                          subtitle: Text(
                                            b.city ?? 'Local workspace',
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      const CloudSyncSettingsCard(),
                      const SizedBox(height: 12),
                      const _LocalBackupRestoreCard(),
                      const SizedBox(height: 12),
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Text(
                            'Upcoming Settings: Supabase cloud sync & owner auth linking (Phase 7). '
                            'Note: Cloud sync is NOT a substitute for verified local backups.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  String? _validatePercentage(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    try {
      final p = PercentageX10000.parse(v);
      if (p.value < 0 || p.value > PercentageX10000.hundredPct) {
        return 'Enter between 0% and 100%.';
      }
      return null;
    } on FormatException catch (e) {
      return e.message;
    }
  }
}

class _LogoRow extends StatelessWidget {
  const _LogoRow({
    required this.logoPath,
    required this.onPick,
    required this.onClear,
  });

  final String? logoPath;
  final VoidCallback onPick;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final fileExists = logoPath != null && File(logoPath!).existsSync();
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          clipBehavior: Clip.antiAlias,
          child: fileExists
              ? Image.file(File(logoPath!), fit: BoxFit.cover)
              : const Icon(Icons.image_outlined, color: Color(0xFF64748B)),
        ),
        OutlinedButton.icon(
          onPressed: onPick,
          icon: const Icon(Icons.upload_file_outlined, size: 18),
          label: const Text('Choose Logo'),
        ),
        if (onClear != null)
          TextButton(onPressed: onClear, child: const Text('Remove')),
      ],
    );
  }
}

class _LocalBackupRestoreCard extends ConsumerStatefulWidget {
  const _LocalBackupRestoreCard();

  @override
  ConsumerState<_LocalBackupRestoreCard> createState() =>
      _LocalBackupRestoreCardState();
}

class _LocalBackupRestoreCardState
    extends ConsumerState<_LocalBackupRestoreCard> {
  final _service = const BackupService();
  bool _busy = false;
  bool _autoEnabled = true;
  int _frequencyDays = BackupService.defaultFrequencyDays;
  int _retentionCount = BackupService.defaultRetentionCount;
  String? _lastAutoAt;
  String? _lastAutoStatus;
  String? _statusMessage;
  List<BackupRecordInfo> _backups = const [];

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadBackupState);
  }

  Future<void> _loadBackupState() async {
    try {
      final settings = ref.read(appSettingsRepositoryProvider);
      final enabledRaw = await settings.getValue(
        AppSettingsRepository.keyAutoBackupEnabled,
      );
      final freqRaw = await settings.getValue(
        AppSettingsRepository.keyAutoBackupFrequencyDays,
      );
      final retRaw = await settings.getValue(
        AppSettingsRepository.keyBackupRetentionCount,
      );
      final lastAt = await settings.getValue(
        AppSettingsRepository.keyLastAutoBackupAt,
      );
      final lastStatus = await settings.getValue(
        AppSettingsRepository.keyLastAutoBackupStatus,
      );
      final dir = await _service.getDefaultBackupDir();
      final list = await _service.listBackups(dir);
      if (mounted) {
        setState(() {
          _autoEnabled = enabledRaw == null ? true : enabledRaw == '1';
          _frequencyDays =
              int.tryParse(freqRaw ?? '') ?? BackupService.defaultFrequencyDays;
          _retentionCount =
              int.tryParse(retRaw ?? '') ?? BackupService.defaultRetentionCount;
          _lastAutoAt = lastAt;
          _lastAutoStatus = lastStatus;
          _backups = list;
        });
      }
    } catch (_) {
      // Keep defaults cleanly in widget tests without real filesystem access.
    }
  }

  Future<void> _saveAutoPrefs({
    bool? enabled,
    int? frequencyDays,
    int? retentionCount,
  }) async {
    final settings = ref.read(appSettingsRepositoryProvider);
    final nextEnabled = enabled ?? _autoEnabled;
    final nextFreq = (frequencyDays ?? _frequencyDays).clamp(1, 365);
    final nextRet = (retentionCount ?? _retentionCount).clamp(1, 90);
    await settings.setValue(
      AppSettingsRepository.keyAutoBackupEnabled,
      nextEnabled ? '1' : '0',
    );
    await settings.setValue(
      AppSettingsRepository.keyAutoBackupFrequencyDays,
      '$nextFreq',
    );
    await settings.setValue(
      AppSettingsRepository.keyBackupRetentionCount,
      '$nextRet',
    );
    if (mounted) {
      setState(() {
        _autoEnabled = nextEnabled;
        _frequencyDays = nextFreq;
        _retentionCount = nextRet;
      });
    }
  }

  Future<void> _createBackup() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final appDb = ref.read(appDatabaseProvider);
      final dir = await _service.getDefaultBackupDir();
      final fileName = BackupService.generateFileName(kind: BackupKind.manual);
      final internalPath = '${dir.path}${Platform.pathSeparator}$fileName';
      final res = await _service.createBackup(
        db: appDb.db,
        destinationPath: internalPath,
        kind: BackupKind.manual,
      );
      if (!res.isValid) {
        if (mounted) setState(() => _statusMessage = res.message);
        return;
      }
      final bytes = await File(internalPath).readAsBytes();
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Save Verified SQLite Backup',
        fileName: fileName,
        bytes: bytes,
      );
      await _loadBackupState();
      if (mounted) {
        setState(
          () => _statusMessage = savedUri == null
              ? '${res.message}\nSaved internally at: $internalPath'
              : '${res.message}\nExported to: $savedUri',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = 'Backup failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final picked = await FilePicker.pickFiles(
        dialogTitle: 'Select Backup File to Validate & Restore',
        allowedExtensions: ['db'],
        type: FileType.custom,
      );
      if (picked.isEmpty || picked.first.path == null) return;
      final backupPath = picked.first.path!;

      final validation = await _service.validateBackupFile(backupPath);
      if (!validation.isValid) {
        if (mounted) setState(() => _statusMessage = validation.message);
        return;
      }

      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Restore Database Backup?'),
          content: Text(
            '${validation.message}\n\n'
            'A verified safety backup of your current database will be created BEFORE restoring. '
            'The app will reopen the database automatically after restore.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Create Safety Backup & Restore'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;

      final appDb = ref.read(appDatabaseProvider);
      final dir = await _service.getDefaultBackupDir();
      final safetyPath =
          '${dir.path}${Platform.pathSeparator}${BackupService.generateFileName(kind: BackupKind.safety)}';
      final restored = await _service.restoreBackup(
        activeDb: appDb.db,
        activeDbPath: appDb.path,
        backupPath: backupPath,
        safetyBackupPath: safetyPath,
      );
      if (!restored.result.isValid) {
        if (mounted) {
          setState(
            () => _statusMessage = restored.safetyBackupPath.isEmpty
                ? restored.result.message
                : '${restored.result.message}\nSafety backup preserved at:\n${restored.safetyBackupPath}',
          );
        }
        return;
      }

      // Safely reopen SQLite and refresh providers; fallback cleanly if locked.
      try {
        await appDb.reopen();
        ref.invalidate(appSettingsRepositoryProvider);
        ref.invalidate(businessRepositoryProvider);
        ref.invalidate(sequenceRepositoryProvider);
        ref.invalidate(auditRepositoryProvider);
        ref.invalidate(activeBusinessProvider);
        ref.invalidate(businessesListProvider);
        ref.invalidate(pendingOutboxCountProvider);
        ref.invalidate(businessAuditLogsProvider);
        await _loadBackupState();
        if (mounted) {
          setState(
            () => _statusMessage =
                'Restore verified & reloaded live!\nSafety backup preserved at:\n$safetyPath',
          );
        }
      } catch (reopenErr) {
        if (mounted) {
          setState(
            () => _statusMessage =
                'Backup restored and verified on disk, but live reopen failed ($reopenErr).\n'
                'Please restart the app now.\nSafety backup preserved at:\n$safetyPath',
          );
        }
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = 'Restore failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Local Backup & Restore',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            const Text(
              'Creates verified SQLite snapshots using VACUUM INTO with SHA-256 checksum, integrity & foreign-key checks. '
              'Auto-retention prunes only the oldest automatic backups — never manual exports or safety backups.',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Automatic Daily Local Backup (on app open)'),
              subtitle: Text(
                'Frequency: every $_frequencyDays day(s) • Keep last $_retentionCount successful auto backup(s)\n'
                'Last auto: ${_lastAutoAt == null ? 'Never' : _lastAutoAt!.split('T').first}'
                '${_lastAutoStatus == null ? '' : ' ($_lastAutoStatus)'}',
                style: const TextStyle(fontSize: 12),
              ),
              value: _autoEnabled,
              onChanged: _busy ? null : (v) => _saveAutoPrefs(enabled: v),
            ),
            if (_autoEnabled)
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: 170,
                    child: DropdownButtonFormField<int>(
                      isExpanded: true,
                      initialValue: const [1, 3, 7].contains(_frequencyDays)
                          ? _frequencyDays
                          : 1,
                      decoration: const InputDecoration(
                        labelText: 'Backup Frequency',
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 1,
                          child: Text('Daily (1 day)'),
                        ),
                        DropdownMenuItem(value: 3, child: Text('Every 3 days')),
                        DropdownMenuItem(
                          value: 7,
                          child: Text('Weekly (7 days)'),
                        ),
                      ],
                      onChanged: _busy
                          ? null
                          : (v) {
                              if (v != null) _saveAutoPrefs(frequencyDays: v);
                            },
                    ),
                  ),
                  SizedBox(
                    width: 190,
                    child: DropdownButtonFormField<int>(
                      isExpanded: true,
                      initialValue:
                          const [3, 7, 14, 30].contains(_retentionCount)
                          ? _retentionCount
                          : 7,
                      decoration: const InputDecoration(
                        labelText: 'Auto-Backup Retention',
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: 3, child: Text('Keep last 3')),
                        DropdownMenuItem(value: 7, child: Text('Keep last 7')),
                        DropdownMenuItem(
                          value: 14,
                          child: Text('Keep last 14'),
                        ),
                        DropdownMenuItem(
                          value: 30,
                          child: Text('Keep last 30'),
                        ),
                      ],
                      onChanged: _busy
                          ? null
                          : (v) {
                              if (v != null) _saveAutoPrefs(retentionCount: v);
                            },
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : _createBackup,
                  icon: const Icon(Icons.backup_outlined, size: 18),
                  label: const Text('Create Verified Backup'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _restoreBackup,
                  icon: const Icon(Icons.restore_outlined, size: 18),
                  label: const Text('Restore from Backup'),
                ),
              ],
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 10),
              Text(
                _statusMessage!,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
            if (_backups.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 8),
              const Text(
                'Stored Local Backups',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              for (final b in _backups.take(8))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '[${b.kind.label}] ${b.fileName} • ${(b.fileSizeBytes / 1024).toStringAsFixed(1)} KB'
                    '${b.sha256Hex != null ? ' • SHA-256 ${b.sha256Hex!.substring(0, 8)}...' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF475569),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Pair extends StatelessWidget {
  const _Pair({required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 650;
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          const SizedBox(width: 12),
          Expanded(child: second),
        ],
      );
    }
    return Column(children: [first, const SizedBox(height: 12), second]);
  }
}
