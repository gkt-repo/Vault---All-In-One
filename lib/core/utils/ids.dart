import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// Generates a unique string id for a new database row.
String newId() => _uuid.v4();
