/// Clock abstraction so domain logic and database writes can be tested
/// deterministically with UTC timestamps.
class AppClock {
  const AppClock();

  DateTime nowUtc() => DateTime.now().toUtc();

  String nowIsoUtc() => nowUtc().toIso8601String();
}
