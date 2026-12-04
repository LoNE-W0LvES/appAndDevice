import 'package:intl/intl.dart';

/// A timed control change kept on the server.
/// hour/minute/days are the SERVER's local time (see [ScheduleList.utcOffsetMin]).
class DeviceSchedule {
  final String id;
  final String field;
  final dynamic value;
  final int hour;
  final int minute;
  final List<int> days; // 0 = Sunday .. 6 = Saturday
  final int? durationMin; // switch back after N minutes (on/off controls only)
  final String? label;
  final bool enabled;
  final DateTime? nextRunAt;
  final DateTime? revertAt;
  final DateTime? lastRunAt;
  final String? lastResult;
  final String? runsOn; // "device" (works offline) | "server" | null (unknown)

  const DeviceSchedule({
    required this.id,
    required this.field,
    required this.value,
    required this.hour,
    required this.minute,
    required this.days,
    this.durationMin,
    this.label,
    required this.enabled,
    this.nextRunAt,
    this.revertAt,
    this.lastRunAt,
    this.lastResult,
    this.runsOn,
  });

  factory DeviceSchedule.fromJson(Map<String, dynamic> json) {
    int toInt(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    DateTime? time(dynamic v) => v is String ? DateTime.tryParse(v) : null;
    final duration = json['durationMin'];
    final label = json['label'];
    return DeviceSchedule(
      id: '${json['id']}',
      field: '${json['field']}',
      value: json['value'],
      hour: toInt(json['hour']),
      minute: toInt(json['minute']),
      days: json['days'] is List ? ((json['days'] as List).map(toInt).toSet().toList()..sort()) : const [],
      durationMin: duration is num && duration > 0 ? duration.toInt() : null,
      label: label is String && label.trim().isNotEmpty ? label.trim() : null,
      enabled: json['enabled'] != false,
      nextRunAt: time(json['nextRunAt']),
      revertAt: time(json['revertAt']),
      lastRunAt: time(json['lastRunAt']),
      lastResult: json['lastResult'] as String?,
      runsOn: json['runsOn'] as String?,
    );
  }

  /// Full item as the device's local API takes it
  Map<String, dynamic> toItem() => {
        'id': id,
        'field': field,
        'value': value,
        'hour': hour,
        'minute': minute,
        'days': days,
        'durationMin': durationMin ?? 0,
        'enabled': enabled,
        'label': label ?? '',
      };

  /// Minutes after midnight, for sorting
  int get timeOfDay => hour * 60 + minute;

  String get timeText => formatHourMinute(hour, minute);

  String get daysText => describeDays(days);
}

/// GET /api/app/device/schedules
class ScheduleList {
  final List<DeviceSchedule> schedules;
  final DateTime? serverTime;
  final int utcOffsetMin;

  /// Server: the device runs pump on/off schedules itself
  final bool runsOnDevice;

  /// Device local API only: clock state and limits
  final bool? timeValid;
  final bool paused;
  final String? deviceLocalTime; // "HH:MM"
  final int? max;

  const ScheduleList({
    required this.schedules,
    this.serverTime,
    required this.utcOffsetMin,
    this.runsOnDevice = false,
    this.timeValid,
    this.paused = false,
    this.deviceLocalTime,
    this.max,
  });

  factory ScheduleList.fromJson(Map<String, dynamic> json) {
    final list = json['schedules'] is List
        ? (json['schedules'] as List)
            .whereType<Map>()
            .map((m) => DeviceSchedule.fromJson(Map<String, dynamic>.from(m)))
            .toList()
        : <DeviceSchedule>[];
    list.sort((a, b) => a.timeOfDay.compareTo(b.timeOfDay));
    final offset = json['utcOffsetMin'];
    return ScheduleList(
      schedules: list,
      serverTime: json['serverTime'] is String ? DateTime.tryParse(json['serverTime'] as String) : null,
      utcOffsetMin: offset is num ? offset.toInt() : 360,
      runsOnDevice: json['runsOnDevice'] == true,
      timeValid: json['timeValid'] is bool ? json['timeValid'] as bool : null,
      paused: json['paused'] == true,
      deviceLocalTime: json['localTime'] as String?,
      max: json['max'] is num ? (json['max'] as num).toInt() : null,
    );
  }

  /// True when the phone's clock is in a different zone than the server
  bool get phoneZoneDiffers => DateTime.now().timeZoneOffset.inMinutes != utcOffsetMin;

  /// "UTC+6", "UTC+5:30"
  String get zoneName {
    final sign = utcOffsetMin < 0 ? '-' : '+';
    final abs = utcOffsetMin.abs();
    final m = abs % 60;
    return 'UTC$sign${abs ~/ 60}${m == 0 ? '' : ':${m.toString().padLeft(2, '0')}'}';
  }

  /// A moment shown as wall-clock time in the server's zone
  DateTime inServerZone(DateTime t) => t.toUtc().add(Duration(minutes: utcOffsetMin));

  /// "Today 06:00", "Tomorrow 06:00", "Thu 06:00", "12 Dec 06:00" in server time
  String describe(DateTime t) {
    final at = inServerZone(t);
    final now = inServerZone(serverTime ?? DateTime.now());
    final dayDiff = DateTime.utc(at.year, at.month, at.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    final clock = formatHourMinute(at.hour, at.minute);
    if (dayDiff == 0) return 'Today $clock';
    if (dayDiff == 1) return 'Tomorrow $clock';
    if (dayDiff == -1) return 'Yesterday $clock';
    if (dayDiff > 1 && dayDiff < 7) return '${DateFormat.E().format(at)} $clock';
    return '${DateFormat('d MMM').format(at)} $clock';
  }
}

String formatHourMinute(int hour, int minute) =>
    '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

/// Day names indexed like the API: 0 = Sunday
const List<String> dayShortNames = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/// [0..6] -> "Every day", [1..5] -> "Weekdays", [0,6] -> "Weekends", else "Mon, Wed, Fri"
String describeDays(List<int> days) {
  final set = days.where((d) => d >= 0 && d <= 6).toSet();
  if (set.isEmpty) return 'No days';
  if (set.length == 7) return 'Every day';
  if (set.length == 5 && !set.contains(0) && !set.contains(6)) return 'Weekdays';
  if (set.length == 2 && set.contains(0) && set.contains(6)) return 'Weekends';
  // List Monday first, Sunday last
  final ordered = [1, 2, 3, 4, 5, 6, 0].where(set.contains);
  return ordered.map((d) => dayShortNames[d]).join(', ');
}

/// 30 -> "30 min", 90 -> "1 h 30 min", 120 -> "2 h"
String formatMinutes(num minutes) {
  final total = minutes.round();
  if (total < 60) return '$total min';
  final h = total ~/ 60;
  final m = total % 60;
  return m == 0 ? '$h h' : '$h h $m min';
}
