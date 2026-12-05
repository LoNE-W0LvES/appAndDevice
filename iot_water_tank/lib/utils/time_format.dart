// Small text helpers for times, days and durations.

String formatHourMinute(int hour, int minute) =>
    '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

/// Minutes after midnight -> "06:30"
String formatMinuteOfDay(int minutes) {
  final m = minutes.clamp(0, 1439);
  return formatHourMinute(m ~/ 60, m % 60);
}

/// Day names indexed like the API: 0 = Sunday
const List<String> dayShortNames = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/// Days listed Monday first, as people read a week
const List<int> mondayFirst = [1, 2, 3, 4, 5, 6, 0];

/// [0..6] -> "Every day", [1..5] -> "Weekdays", [0,6] -> "Weekends", else "Mon, Wed, Fri"
String describeDays(Iterable<int> days) {
  final set = days.where((d) => d >= 0 && d <= 6).toSet();
  if (set.isEmpty) return 'No days';
  if (set.length == 7) return 'Every day';
  if (set.length == 5 && !set.contains(0) && !set.contains(6)) return 'Weekdays';
  if (set.length == 2 && set.contains(0) && set.contains(6)) return 'Weekends';
  return mondayFirst.where(set.contains).map((d) => dayShortNames[d]).join(', ');
}

/// 30 -> "30 min", 90 -> "1 h 30 min", 120 -> "2 h"
String formatMinutes(num minutes) {
  final total = minutes.round();
  if (total < 60) return '$total min';
  final h = total ~/ 60;
  final m = total % 60;
  return m == 0 ? '$h h' : '$h h $m min';
}

/// Seconds -> "45 s", "5 min", "5 min 30 s", "2 h 5 min"
String formatSeconds(int seconds) {
  if (seconds < 60) return '$seconds s';
  final s = seconds % 60;
  final minutes = seconds ~/ 60;
  if (minutes < 60) return s == 0 ? '$minutes min' : '$minutes min $s s';
  return formatMinutes(minutes) + (s == 0 ? '' : ' $s s');
}

/// How long ago: "just now", "5 min ago", "3 h ago", "2 days ago"
String formatAge(DateTime time, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(time);
  if (d.inSeconds < 45) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes < 1 ? 1 : d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  final days = d.inDays;
  return days == 1 ? '1 day ago' : '$days days ago';
}
