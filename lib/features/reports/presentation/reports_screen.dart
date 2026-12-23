import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/csv_exporter.dart';
import '../../../core/services/pdf_service.dart';
import '../../business_setup/application/business_providers.dart';
import '../application/reports_providers.dart';
import '../data/sqlite_reports_repository.dart';

/// Phase 8 Reports & Exports screen (`/reports`).
///
/// Serves all 9 wholesale reports scoped strictly to `active_business_id`,
/// with lazy rendering, configurable date ranges, RFC 4180 CSV export, and
/// Helvetica/Rs. PDF preview/save/share.
class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  String _isoDate(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  Future<void> _exportPdf(
    BuildContext context,
    WidgetRef ref,
    ReportTableData report, {
    required bool printPreview,
    required bool share,
  }) async {
    final business = ref.read(activeBusinessProvider);
    const pdfService = PdfService();
    final bytes = await pdfService.buildReportPdf(
      title: report.title,
      businessName: business?.name ?? 'Silver Wholesale',
      dateRangeLabel: report.dateRangeLabel,
      headers: report.headers,
      rows: report.rows,
      summary: report.summary,
      footnote: report.footnote,
    );
    final fileName = '${report.type.name}_${_isoDate(DateTime.now())}.pdf';

    try {
      if (printPreview) {
        await pdfService.printPdf(bytes, name: fileName);
      } else if (share) {
        await pdfService.sharePdf(
          bytes,
          fileName: fileName,
          subject: report.title,
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Opened native share sheet (choose WhatsApp or another app).',
              ),
            ),
          );
        }
      } else {
        final savedUri = await FilePicker.saveFile(
          fileName: fileName,
          bytes: bytes,
          mimeType: 'application/pdf',
          dialogTitle: 'Save Report PDF',
        );
        String location;
        if (savedUri != null) {
          location = savedUri.toString();
        } else {
          location = await pdfService.savePdfToDocuments(
            bytes,
            fileName: fileName,
          );
        }
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('PDF saved: $location')));
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('PDF export failed: $e')));
      }
    }
  }

  Future<void> _exportCsv(BuildContext context, ReportTableData report) async {
    final csv = CsvExporter.encode(headers: report.headers, rows: report.rows);
    final bytes = Uint8List.fromList(utf8.encode(csv));
    final fileName = '${report.type.name}_${_isoDate(DateTime.now())}.csv';
    try {
      final savedUri = await FilePicker.saveFile(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'text/csv',
        dialogTitle: 'Export Report CSV',
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              savedUri == null
                  ? 'CSV export cancelled.'
                  : 'CSV saved: $savedUri',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('CSV export failed: $e')));
      }
    }
  }

  Future<void> _pickCustomRange(BuildContext context, WidgetRef ref) async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked == null) return;
    ref
        .read(reportDateFilterProvider.notifier)
        .setRange(
          fromDate: _isoDate(picked.start),
          toDate: _isoDate(picked.end),
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selectedType = ref.watch(selectedReportTypeProvider);
    final groupByMonth = ref.watch(reportGroupByMonthProvider);
    final reportAsync = ref.watch(activeReportDataProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 280,
                child: DropdownButtonFormField<ReportType>(
                  initialValue: selectedType,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Select Report',
                    isDense: true,
                  ),
                  items: [
                    for (final type in ReportType.values)
                      DropdownMenuItem(
                        value: type,
                        child: Text(
                          type.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      ref.read(selectedReportTypeProvider.notifier).select(v);
                    }
                  },
                ),
              ),
              if (selectedType == ReportType.salesByPeriod)
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('By Day')),
                    ButtonSegment(value: true, label: Text('By Month')),
                  ],
                  selected: {groupByMonth},
                  onSelectionChanged: (s) => ref
                      .read(reportGroupByMonthProvider.notifier)
                      .setValue(s.first),
                ),
              OutlinedButton.icon(
                onPressed: () => ref
                    .read(reportDateFilterProvider.notifier)
                    .setRange(fromDate: null, toDate: null),
                icon: const Icon(Icons.all_inclusive, size: 16),
                label: const Text('All Dates'),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  final now = DateTime.now();
                  ref
                      .read(reportDateFilterProvider.notifier)
                      .setRange(
                        fromDate: _isoDate(
                          now.subtract(const Duration(days: 30)),
                        ),
                        toDate: _isoDate(now),
                      );
                },
                icon: const Icon(Icons.date_range, size: 16),
                label: const Text('Last 30d'),
              ),
              OutlinedButton.icon(
                onPressed: () => _pickCustomRange(context, ref),
                icon: const Icon(Icons.calendar_month, size: 16),
                label: const Text('Custom Range'),
              ),
            ],
          ),
        ),
        Expanded(
          child: reportAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Failed to load report: $e')),
            data: (report) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 6,
                  ),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${report.title} (${report.dateRangeLabel})',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () => _exportPdf(
                          context,
                          ref,
                          report,
                          printPreview: true,
                          share: false,
                        ),
                        icon: const Icon(Icons.print_outlined, size: 16),
                        label: const Text('Preview / Print'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _exportPdf(
                          context,
                          ref,
                          report,
                          printPreview: false,
                          share: false,
                        ),
                        icon: const Icon(
                          Icons.picture_as_pdf_outlined,
                          size: 16,
                        ),
                        label: const Text('Save PDF'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _exportPdf(
                          context,
                          ref,
                          report,
                          printPreview: false,
                          share: true,
                        ),
                        icon: const Icon(Icons.share_outlined, size: 16),
                        label: const Text('Share PDF'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _exportCsv(context, report),
                        icon: const Icon(Icons.table_view_outlined, size: 16),
                        label: const Text('Export CSV'),
                      ),
                    ],
                  ),
                ),
                if (report.summary.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 4,
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        for (final item in report.summary)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primaryContainer.withValues(
                                alpha: 0.45,
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${item.key}: ${item.value}',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                Expanded(
                  child: report.rows.isEmpty
                      ? const Center(
                          child: SingleChildScrollView(
                            padding: EdgeInsets.all(20),
                            child: Text(
                              'No records match the selected report and period.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            if (constraints.maxWidth >= 820) {
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  4,
                                  20,
                                  12,
                                ),
                                child: Card(
                                  clipBehavior: Clip.antiAlias,
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: SingleChildScrollView(
                                      child: DataTable(
                                        headingRowColor: WidgetStatePropertyAll(
                                          scheme.primary.withValues(
                                            alpha: 0.08,
                                          ),
                                        ),
                                        columns: [
                                          for (final h in report.headers)
                                            DataColumn(
                                              label: Text(
                                                h,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                        ],
                                        rows: [
                                          for (final row in report.rows)
                                            DataRow(
                                              cells: [
                                                for (
                                                  var c = 0;
                                                  c < report.headers.length;
                                                  c++
                                                )
                                                  DataCell(
                                                    Text(
                                                      c < row.length
                                                          ? row[c]
                                                          : '',
                                                    ),
                                                  ),
                                              ],
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }
                            return ListView.builder(
                              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                              itemCount: report.rows.length,
                              itemBuilder: (context, idx) {
                                final row = report.rows[idx];
                                return Card(
                                  margin: const EdgeInsets.symmetric(
                                    vertical: 5,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Wrap(
                                      spacing: 16,
                                      runSpacing: 6,
                                      children: [
                                        for (
                                          var c = 0;
                                          c < report.headers.length;
                                          c++
                                        )
                                          RichText(
                                            text: TextSpan(
                                              style: theme.textTheme.bodySmall,
                                              children: [
                                                TextSpan(
                                                  text:
                                                      '${report.headers[c]}: ',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                    color:
                                                        scheme.onSurfaceVariant,
                                                  ),
                                                ),
                                                TextSpan(
                                                  text: c < row.length
                                                      ? row[c]
                                                      : '',
                                                  style: TextStyle(
                                                    color: scheme.onSurface,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                ),
                if (report.footnote != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    color: scheme.surfaceContainerHighest.withValues(
                      alpha: 0.6,
                    ),
                    child: Text(
                      report.footnote!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
