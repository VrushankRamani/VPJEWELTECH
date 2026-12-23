import 'package:uuid/uuid.dart';

/// Generates stable client-side UUID v4 identifiers and idempotency keys.
class IdGenerator {
  IdGenerator({Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final Uuid _uuid;

  String newId() => _uuid.v4();
}
