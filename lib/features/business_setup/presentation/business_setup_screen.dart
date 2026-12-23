import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/core_providers.dart';
import '../../../shared/models/business_models.dart';
import '../../silver_rates/presentation/quick_rate_dialog.dart';

/// First-run local business setup and "Add Another Business" screen.
///
/// Registers a local owner profile, business record, default settings, and
/// this device's unique `device_code` for collision-free offline numbering.
class BusinessSetupScreen extends ConsumerStatefulWidget {
  const BusinessSetupScreen({super.key, this.isAddingAdditional = false});

  final bool isAddingAdditional;

  @override
  ConsumerState<BusinessSetupScreen> createState() =>
      _BusinessSetupScreenState();
}

class _BusinessSetupScreenState extends ConsumerState<BusinessSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _businessNameCtrl = TextEditingController();
  final _ownerNameCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();
  final _invoicePrefixCtrl = TextEditingController(text: 'INV');
  late final TextEditingController _deviceCodeCtrl;
  late final TextEditingController _deviceNameCtrl;

  bool _gstEnabled = false;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final isAndroid = !kIsWeb && Platform.isAndroid;
    _deviceCodeCtrl = TextEditingController(text: isAndroid ? 'A1' : 'W1');
    _deviceNameCtrl = TextEditingController(
      text: isAndroid ? 'Android Device' : 'Windows Desktop',
    );
  }

  @override
  void dispose() {
    _businessNameCtrl.dispose();
    _ownerNameCtrl.dispose();
    _cityCtrl.dispose();
    _phoneCtrl.dispose();
    _gstinCtrl.dispose();
    _invoicePrefixCtrl.dispose();
    _deviceCodeCtrl.dispose();
    _deviceNameCtrl.dispose();
    super.dispose();
  }

  DevicePlatform _currentPlatform() {
    if (!kIsWeb && Platform.isWindows) return DevicePlatform.windows;
    if (!kIsWeb && Platform.isAndroid) return DevicePlatform.android;
    return DevicePlatform.other;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await ref
          .read(activeBusinessProvider.notifier)
          .createBusiness(
            CreateBusinessInput(
              businessName: _businessNameCtrl.text,
              ownerName: _ownerNameCtrl.text,
              deviceCode: _deviceCodeCtrl.text,
              deviceName: _deviceNameCtrl.text,
              platform: _currentPlatform(),
              city: _cityCtrl.text,
              phone: _phoneCtrl.text,
              gstin: _gstinCtrl.text,
              invoicePrefix: _invoicePrefixCtrl.text,
              gstEnabled: _gstEnabled,
            ),
          );
      if (mounted) {
        // First-time rate prerequisite prompt (can be skipped if offline).
        await showQuickUpdateRateDialog(context, ref);
        if (mounted) {
          context.go('/dashboard');
        }
      }
    } catch (e) {
      setState(() {
        _error = e.toString().replaceFirst('Invalid argument(s): ', '');
      });
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.isAddingAdditional
        ? 'Add Local Business'
        : 'Local Business Setup';

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        leading: widget.isAddingAdditional
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => context.pop(),
              )
            : null,
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Silver Wholesale Manufacturing',
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Offline-first local setup. All data is saved in SQLite on this device. Optional cloud sync is available in Settings.',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: const Color(0xFF475569)),
                        ),
                        const SizedBox(height: 20),
                        if (_error != null) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFFFECACA),
                              ),
                            ),
                            child: Text(
                              _error!,
                              style: const TextStyle(color: Color(0xFF991B1B)),
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                        TextFormField(
                          controller: _businessNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Business Name *',
                            hintText: 'e.g. Shree Silver Manufacturers',
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Enter business name'
                              : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _ownerNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Owner Name *',
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Enter owner name'
                              : null,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _cityCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'City',
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: _phoneCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Phone',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        const Divider(),
                        const SizedBox(height: 12),
                        Text(
                          'Offline Invoice Numbering & Device Code',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Assign a unique code to each offline device (e.g., W1 for office PC, A1 for Android phone) so invoice numbers never collide.',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _deviceCodeCtrl,
                                textCapitalization:
                                    TextCapitalization.characters,
                                decoration: const InputDecoration(
                                  labelText: 'Device Code *',
                                  hintText: 'W1 / A1',
                                ),
                                validator: (v) {
                                  final code = (v ?? '').trim().toUpperCase();
                                  if (!RegExp(
                                    r'^[A-Z0-9_-]{1,12}$',
                                  ).hasMatch(code)) {
                                    return 'Use 1–12 A-Z, 0-9, _ or -';
                                  }
                                  return null;
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: _invoicePrefixCtrl,
                                textCapitalization:
                                    TextCapitalization.characters,
                                decoration: const InputDecoration(
                                  labelText: 'Invoice Prefix *',
                                  hintText: 'INV',
                                ),
                                validator: (v) =>
                                    (v == null || v.trim().isEmpty)
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _deviceNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Device Name *',
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Enter device name'
                              : null,
                        ),
                        const SizedBox(height: 12),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Enable GST Invoice Mode'),
                          subtitle: const Text(
                            'Configurable later in Settings — confirm GST rates & HSN with a qualified CA',
                          ),
                          value: _gstEnabled,
                          onChanged: (v) => setState(() => _gstEnabled = v),
                        ),
                        if (_gstEnabled) ...[
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _gstinCtrl,
                            textCapitalization: TextCapitalization.characters,
                            decoration: const InputDecoration(
                              labelText: 'GSTIN (optional)',
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed: _submitting ? null : _submit,
                          icon: _submitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.check),
                          label: Text(
                            widget.isAddingAdditional
                                ? 'Create Business'
                                : 'Save & Enter Workspace',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
