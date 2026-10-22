import 'package:equatable/equatable.dart';

/// Represents a single telemetry data field.
/// Server and device both send {value, lastModified, label?, unit?, type?}.
class TelemetryData extends Equatable {
  final String key;
  final String type; // 'number', 'string', 'boolean'
  final dynamic value;
  final String? label;
  final String? unit;
  final DateTime? timestamp;

  const TelemetryData({
    required this.key,
    required this.type,
    required this.value,
    this.label,
    this.unit,
    this.timestamp,
  });

  /// Create from JSON
  factory TelemetryData.fromJson(String key, Map<String, dynamic> json) {
    final value = json['value'];
    return TelemetryData(
      key: key,
      type: json['type'] as String? ?? _inferTypeFromValue(value),
      value: value,
      label: json['label'] as String?,
      unit: json['unit'] as String?,
      timestamp: parseTime(json['lastModified'] ?? json['timestamp'] ?? json['updatedAt']),
    );
  }

  /// Parse a time that may be ms, seconds, a numeric string or an ISO string
  static DateTime? parseTime(dynamic v) {
    if (v == null) return null;
    if (v is num) {
      final n = v.toInt();
      if (n <= 0) return null;
      // Seconds vs milliseconds
      final ms = n < 100000000000 ? n * 1000 : n;
      if (ms > 8640000000000000) return null;
      return DateTime.fromMillisecondsSinceEpoch(ms);
    }
    if (v is String) {
      final n = int.tryParse(v);
      if (n != null) return parseTime(n);
      return DateTime.tryParse(v);
    }
    return null;
  }

  static String _inferTypeFromValue(dynamic value) {
    if (value is bool) return 'boolean';
    if (value is num) return 'number';
    return 'string';
  }

  /// Convert to JSON
  Map<String, dynamic> toJson() {
    return {
      'type': type,
      'value': value,
      if (label != null) 'label': label,
      if (unit != null) 'unit': unit,
      if (timestamp != null) 'lastModified': timestamp!.millisecondsSinceEpoch,
    };
  }

  /// Get value as number (with fallback)
  double get numberValue {
    if (value is num) return (value as num).toDouble();
    if (value is String) return double.tryParse(value as String) ?? 0.0;
    return 0.0;
  }

  /// Get value as string
  String get stringValue => value?.toString() ?? '';

  /// Get value as boolean
  bool get boolValue => value is bool ? value as bool : (value is num ? value != 0 : false);

  /// Formatted value, with unit when known
  String get displayValue {
    String text;
    if (value is bool) {
      text = boolValue ? 'ON' : 'OFF';
    } else if (value is num) {
      final n = value as num;
      text = n == n.roundToDouble() ? n.toInt().toString() : n.toStringAsFixed(1);
    } else {
      text = stringValue;
    }
    return unit != null && unit!.isNotEmpty ? '$text $unit' : text;
  }

  @override
  List<Object?> get props => [key, type, value, label, unit, timestamp];

  @override
  String toString() => 'TelemetryData(key: $key, type: $type, value: $value)';
}
