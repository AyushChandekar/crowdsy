import 'package:cloud_firestore/cloud_firestore.dart';

/// Safely converts a Firestore value into a [DateTime].
///
/// Handles the common cases seen across the app and its migrations:
/// - Firestore [Timestamp]
/// - [DateTime] (already parsed)
/// - ISO-8601 [String] (e.g. written by older clients or JSON serialization)
/// - epoch milliseconds/seconds as [int] or [double]
/// - Firestore-like map shapes with `seconds`/`_seconds` and optional
///   nanoseconds fields
///
/// Returns `null` when the value is missing or cannot be parsed.
DateTime? parseDateTime(dynamic value) {
  if (value == null) return null;

  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;

  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;

    // Support numeric strings stored accidentally.
    final asInt = int.tryParse(trimmed);
    if (asInt != null) return _fromEpochNumber(asInt);

    return DateTime.tryParse(trimmed);
  }

  if (value is int) return _fromEpochNumber(value);
  if (value is double) {
    return DateTime.fromMillisecondsSinceEpoch(value.toInt());
  }

  if (value is Map) {
    final seconds = value['_seconds'] ?? value['seconds'];
    final nanos = value['_nanoseconds'] ?? value['nanoseconds'] ?? 0;
    if (seconds is num) {
      final ms = seconds.toInt() * 1000 +
          (nanos is num ? nanos.toInt() ~/ 1000000 : 0);
      return DateTime.fromMillisecondsSinceEpoch(ms);
    }
  }

  return null;
}

/// Like [parseDateTime], but falls back to [DateTime.now()] when parsing fails.
DateTime parseDateTimeOrNow(dynamic value, {DateTime? fallback}) {
  return parseDateTime(value) ?? fallback ?? DateTime.now();
}

DateTime _fromEpochNumber(int value) {
  // Heuristic: 10-digit values are epoch seconds, 13-digit are milliseconds,
  // 16+ digit values are microseconds.
  final abs = value.abs();
  if (abs >= 1000000000000000) {
    return DateTime.fromMicrosecondsSinceEpoch(value);
  }
  if (abs >= 100000000000) {
    return DateTime.fromMillisecondsSinceEpoch(value);
  }
  return DateTime.fromMillisecondsSinceEpoch(value * 1000);
}
