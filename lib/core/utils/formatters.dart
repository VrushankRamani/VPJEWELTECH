import 'package:intl/intl.dart';

import 'precision.dart';

/// Consistent `en_IN` display formatters for money, weights, touch, and dates.
class AppFormatters {
  AppFormatters._();

  static final NumberFormat _inrFormat = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 2,
  );

  static final DateFormat _dateFormat = DateFormat('dd MMM yyyy');
  static final DateFormat _dateTimeFormat = DateFormat('dd MMM yyyy, hh:mm a');

  static String money(Money amount) {
    return _inrFormat.format(amount.toRupeesDecimal().toDouble());
  }

  static String weightGrams(Weight weight, {int decimals = 3}) {
    final value = weight.toGramsDecimal().toStringAsFixed(decimals);
    return '$value g';
  }

  static String weightKg(Weight weight, {int decimals = 3}) {
    final value = weight.toKilogramsDecimal().toStringAsFixed(decimals);
    return '$value kg';
  }

  static String percentFromBps(int bps) {
    final pct = PercentageBps.fromBps(bps).toPercentDecimal();
    return '${pct.toString()}%';
  }

  static String date(DateTime dateTime) =>
      _dateFormat.format(dateTime.toLocal());

  static String dateTime(DateTime dateTime) =>
      _dateTimeFormat.format(dateTime.toLocal());

  static String formatIsoDateTime(String? iso) {
    if (iso == null || iso.isEmpty) return 'Never';
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return iso;
    return dateTime(parsed);
  }
}
