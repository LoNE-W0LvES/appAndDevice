/// One period a control was on, built by the server from stored readings.
class DeviceRun {
  final DateTime start;
  final DateTime? end; // null = still running
  final num minutes;
  final String? endedBy; // "off" | "offline" | null
  final num? kwh;
  final num? cost;

  const DeviceRun({required this.start, this.end, required this.minutes, this.endedBy, this.kwh, this.cost});

  bool get running => end == null;
  bool get wentOffline => endedBy == 'offline';

  static DeviceRun? fromJson(Map<String, dynamic> json) {
    final start = json['start'] is String ? DateTime.tryParse(json['start'] as String) : null;
    if (start == null) return null;
    return DeviceRun(
      start: start,
      end: json['end'] is String ? DateTime.tryParse(json['end'] as String) : null,
      minutes: json['minutes'] is num ? json['minutes'] as num : 0,
      endedBy: json['endedBy'] as String?,
      kwh: json['kwh'] is num ? json['kwh'] as num : null,
      cost: json['cost'] is num ? json['cost'] as num : null,
    );
  }
}

/// GET /api/app/device/runs?days=1|7|30[&field=...]
class RunHistory {
  final List<String> fields;
  final String? field;
  final int days;
  final num? watts;
  final num? pricePerKwh;
  final String currency;
  final List<DeviceRun> runs; // newest first
  final int totalRuns;
  final num totalMinutes;
  final num? totalKwh;
  final num? totalCost;
  final int samples;

  const RunHistory({
    required this.fields,
    this.field,
    required this.days,
    this.watts,
    this.pricePerKwh,
    required this.currency,
    required this.runs,
    required this.totalRuns,
    required this.totalMinutes,
    this.totalKwh,
    this.totalCost,
    required this.samples,
  });

  factory RunHistory.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> obj(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
    num? number(dynamic v) => v is num ? v : null;
    final energy = obj(json['energy']);
    final totals = obj(json['totals']);
    final runs = json['runs'] is List
        ? (json['runs'] as List)
            .whereType<Map>()
            .map((m) => DeviceRun.fromJson(Map<String, dynamic>.from(m)))
            .whereType<DeviceRun>()
            .toList()
        : <DeviceRun>[];
    return RunHistory(
      fields: json['fields'] is List ? (json['fields'] as List).map((e) => '$e').toList() : const [],
      field: json['field'] as String?,
      days: number(json['days'])?.toInt() ?? 1,
      watts: number(energy['watts']),
      pricePerKwh: number(energy['pricePerKwh']),
      currency: (energy['currency'] as String?) ?? '',
      runs: runs,
      totalRuns: number(totals['runs'])?.toInt() ?? runs.length,
      totalMinutes: number(totals['minutes']) ?? 0,
      totalKwh: number(totals['kwh']),
      totalCost: number(totals['cost']),
      samples: number(json['samples'])?.toInt() ?? 0,
    );
  }

  /// kWh and cost are only given once power and price are set on the website
  bool get hasEnergy => totalKwh != null || totalCost != null;

  String money(num? value) {
    if (value == null) return '-';
    return currency.isEmpty ? value.toStringAsFixed(2) : '${value.toStringAsFixed(2)} $currency';
  }

  static String kwhText(num? value) {
    if (value == null) return '-';
    return '${value < 1 ? value.toStringAsFixed(3) : value.toStringAsFixed(2)} kWh';
  }
}
