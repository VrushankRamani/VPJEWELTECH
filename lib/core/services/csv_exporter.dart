/// Pure Dart RFC 4180 CSV encoder.
///
/// Properly quotes fields containing commas, double quotes, CR, or LF and
/// doubles internal quotes so spreadsheet apps parse wholesale names/notes
/// accurately without column shifting.
class CsvExporter {
  const CsvExporter._();

  static String escapeField(String value) {
    final needsQuoting =
        value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r');
    if (!needsQuoting) return value;
    return '"${value.replaceAll('"', '""')}"';
  }

  static String encode({
    required List<String> headers,
    required List<List<String>> rows,
  }) {
    final buffer = StringBuffer();
    buffer.writeln(headers.map(escapeField).join(','));
    for (final row in rows) {
      buffer.writeln(row.map(escapeField).join(','));
    }
    return buffer.toString();
  }
}
