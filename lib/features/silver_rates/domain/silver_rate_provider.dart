/// Result returned by an external market-rate provider.
final class ExternalRateQuote {
  const ExternalRateQuote({
    required this.ratePaisePerKg,
    required this.purityBenchmark,
    required this.sourceName,
    required this.fetchedAt,
    this.attribution,
  });

  final int ratePaisePerKg;
  final String purityBenchmark;
  final String sourceName;
  final DateTime fetchedAt;
  final String? attribution;
}

/// Interface for future authorized, licensed market-rate providers.
///
/// Phase 3 deliberately does NOT scrape websites or call unverified/paid APIs.
abstract interface class SilverRateProvider {
  String get providerName;
  bool get isAvailable;

  Future<ExternalRateQuote?> fetchLatestRate();
}

/// Default offline-first provider used until the business owner approves and
/// configures a licensed free API source (`OQ-BIZ-01`).
final class ManualOnlyRateProvider implements SilverRateProvider {
  const ManualOnlyRateProvider();

  @override
  String get providerName => 'Manual Entry Only';

  @override
  bool get isAvailable => false;

  @override
  Future<ExternalRateQuote?> fetchLatestRate() async => null;
}
