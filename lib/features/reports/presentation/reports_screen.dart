import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../application/reports_providers.dart';
import '../data/sqlite_reports_service.dart';

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  ReportType _selectedType = ReportType.sales;
  DateTime? _fromDate;
  DateTime? _toDate;

  Future<void> _exportCsv(ReportTableData data) async {
    try {
      final bytes = Uint8List.fromList(utf8.encode(data.toCsv()));
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Export ${data.title} as CSV',
        fileName: '${data.title.replaceAll(' ', '_')}.csv',
        bytes: bytes,
      );
      if (savedUri == null) return;
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('CSV saved to $savedUri')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('CSV export failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = ref.watch(activeBusinessProvider).value;
    final reportAsync = ref.watch(
      reportDataProvider((
        type: _selectedType,
        fromDate: _fromDate,
        toDate: _toDate,
        customerId: null,
      )),
    );
    final isWide = MediaQuery.sizeOf(context).width >= 900;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 260,
                child: DropdownButtonFormField<ReportType>(
                  isExpanded: true,
                  initialValue: _selectedType,
                  decoration: const InputDecoration(labelText: 'Select Report'),
                  items: [
                    for (final t in ReportType.values)
                      DropdownMenuItem(value: t, child: Text(t.label)),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedType = v);
                  },
                ),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2035),
                  );
                  if (picked != null) {
                    setState(() {
                      _fromDate = picked.start;
                      _toDate = picked.end;
                    });
                  }
                },
                icon: const Icon(Icons.date_range_outlined, size: 18),
                label: Text(
                  _fromDate == null
                      ? 'All Dates'
                      : '${_fromDate!.toIso8601String().substring(0, 10)} → ${_toDate!.toIso8601String().substring(0, 10)}',
                ),
              ),
              if (_fromDate != null)
                TextButton(
                  onPressed: () => setState(() {
                    _fromDate = null;
                    _toDate = null;
                  }),
                  child: const Text('Clear'),
                ),
              if (reportAsync.hasValue) ...[
                OutlinedButton.icon(
                  onPressed: () => _exportCsv(reportAsync.value!),
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: const Text('CSV'),
                ),
                FilledButton.icon(
                  onPressed: () => reportAsync.value!.printPdf(
                    businessName: active?.business.name ?? 'VP Silver',
                  ),
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                  label: const Text('PDF'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: reportAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  ErrorStateView(message: 'Failed to generate report: $e'),
              data: (data) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        data.summaryNote,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          color: AppTheme.navy,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: data.rows.isEmpty
                        ? const Center(
                            child: Text(
                              'No records found for this report filter.',
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          )
                        : isWide
                        ? Card(
                            clipBehavior: Clip.antiAlias,
                            child: SingleChildScrollView(
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: DataTable(
                                  columns: [
                                    for (final c in data.columns)
                                      DataColumn(label: Text(c)),
                                  ],
                                  rows: [
                                    for (final r in data.rows)
                                      DataRow(
                                        cells: [
                                          for (final cell in r)
                                            DataCell(Text(cell)),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: data.rows.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, i) {
                              final r = data.rows[i];
                              return Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      for (
                                        var c = 0;
                                        c < data.columns.length;
                                        c++
                                      )
                                        Text(
                                          '${data.columns[c]}: ${r[c]}',
                                          style: TextStyle(
                                            fontWeight: c == 0
                                                ? FontWeight.w700
                                                : FontWeight.normal,
                                            fontSize: c == 0 ? 13.5 : 12.5,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
