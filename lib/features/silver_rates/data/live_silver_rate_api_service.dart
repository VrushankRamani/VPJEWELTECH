import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:rational/rational.dart';

import '../../../core/utils/precision.dart';
import '../../../shared/models/business_enums.dart';

/// Result returned from the free keyless live silver spot API adapter.
class LiveSilverRateQuote {
  const LiveSilverRateQuote({
    required this.baseRatePaisePerKg,
    required this.usdPerTroyOunce,
    required this.usdToInr,
    required this.fetchedAtIso,
    required this.fxDate,
    required this.sourceName,
  });

  final int baseRatePaisePerKg;
  final String usdPerTroyOunce;
  final String usdToInr;
  final String fetchedAtIso;
  final String fxDate;
  final String sourceName;
}

/// Fetches an indicative live international silver spot rate (XAG -> INR) using
/// two free, keyless public JSON APIs (no scraping, zero paid keys):
/// 1. `https://api.gold-api.com/price/XAG` — live silver USD per troy ounce
/// 2. `https://api.frankfurter.app/latest?from=USD&to=INR` — ECB USD/INR rate
///
/// Uses exact [Decimal] arithmetic to convert USD/troy oz -> integer
/// `paise_per_kg` (`1 troy oz = 31.1034768 g`).
///
/// Always displays a disclaimer that international spot rates differ from local
/// MCX / bullion dealer premiums and GST.
class LiveSilverRateApiService {
  const LiveSilverRateApiService();

  static const String xagEndpoint = 'https://api.gold-api.com/price/XAG';
  static const String fxEndpoint =
      'https://api.frankfurter.app/latest?from=USD&to=INR';
  static const String troyOunceInGrams = '31.1034768';
  static const String sourceLabel =
      'Live spot API (gold-api.com + Frankfurter ECB)';

  Future<LiveSilverRateQuote> fetchCurrentInrPerKg({
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final xagJson = await _getJson(client, xagEndpoint, timeout);
      final fxJson = await _getJson(client, fxEndpoint, timeout);

      final rawPrice = xagJson['price'];
      final rawRates = fxJson['rates'];
      if (rawPrice == null || rawRates is! Map || rawRates['INR'] == null) {
        throw const FormatException(
          'Unexpected response from live silver or FX API.',
        );
      }

      final xagUsd = Decimal.parse(rawPrice.toString());
      final usdInr = Decimal.parse(rawRates['INR'].toString());
      if (xagUsd <= Decimal.zero || usdInr <= Decimal.zero) {
        throw const FormatException('Received non-positive live rate quote.');
      }

      final ozGrams = Decimal.parse(troyOunceInGrams);
      final inrPerKgRational =
          (xagUsd * usdInr * Decimal.fromInt(1000)).toRational() /
          ozGrams.toRational();
      final paisePerKgRational = inrPerKgRational * Rational.fromInt(100);
      final paisePerKg = RoundingHelper.roundRationalToBigInt(
        paisePerKgRational,
        RoundingPolicy.halfUp,
      ).toInt();

      if (paisePerKg <= 0) {
        throw const FormatException('Computed INR silver rate was zero.');
      }

      final updatedAt =
          (xagJson['updatedAt'] as String?) ??
          DateTime.now().toUtc().toIso8601String();
      final fxDate =
          (fxJson['date'] as String?) ??
          DateTime.now().toUtc().toIso8601String().substring(0, 10);

      return LiveSilverRateQuote(
        baseRatePaisePerKg: paisePerKg,
        usdPerTroyOunce: xagUsd.toStringAsFixed(3),
        usdToInr: usdInr.toStringAsFixed(2),
        fetchedAtIso: updatedAt,
        fxDate: fxDate,
        sourceName: sourceLabel,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getJson(
    HttpClient client,
    String url,
    Duration timeout,
  ) async {
    final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(timeout);
    final body = await response.transform(utf8.decoder).join().timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('HTTP ${response.statusCode} from $url');
    }
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw FormatException('Expected JSON object from $url');
    }
    return decoded;
  }
}
