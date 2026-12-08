import '../utils/time_format.dart';

/// One field of a project-defined section.
///
/// Values by [type]: number = num (null while unknown), boolean = bool,
/// text / choice = String, time = int minutes after midnight (device local),
/// duration = int seconds, schedule = [ScheduleValue].
class SectionField {
  final String key;
  final String label;
  final String type; // number | boolean | text | choice | time | duration | schedule
  /// "device": set by the device, read-only here. "both": device and app.
  /// "server": kept on the server only (not on the device), editable here.
  final String access;
  final String? unit;
  final num? min;
  final num? max;
  final List<String>? options;
  final dynamic defaultValue;
  final int? decimals; // number fields: digits after the point (0-6)
  final String? help; // short help text shown under the name
  final bool? history; // server keeps past values; null = its default
  final dynamic value;
  final DateTime? lastModified;

  const SectionField({
    required this.key,
    required this.label,
    required this.type,
    required this.access,
    this.unit,
    this.min,
    this.max,
    this.options,
    this.defaultValue,
    this.decimals,
    this.help,
    this.history,
    this.value,
    this.lastModified,
  });

  bool get editable => access != 'device';
  bool get readOnly => !editable;

  /// The device holds this field (not a "server" one)
  bool get onDevice => access != 'server';

  /// Past values can be charted (default: on for "device" fields)
  bool get keepsHistory => history ?? access == 'device';

  factory SectionField.fromJson(Map<String, dynamic> json) {
    final key = '${json['key']}';
    final label = json['label'];
    return SectionField(
      key: key,
      label: label is String && label.isNotEmpty ? label : key,
      type: (json['type'] as String?) ?? 'text',
      access: (json['access'] as String?) ?? 'device',
      unit: _str(json['unit']),
      min: json['min'] is num ? json['min'] as num : null,
      max: json['max'] is num ? json['max'] as num : null,
      options: json['options'] is List ? (json['options'] as List).map((e) => '$e').toList() : null,
      defaultValue: json['default'],
      decimals: json['decimals'] is num ? (json['decimals'] as num).toInt().clamp(0, 6) : null,
      help: _str(json['help']),
      history: json['history'] is bool ? json['history'] as bool : null,
      value: json['value'],
      lastModified: parseStamp(json['lastModified']),
    );
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'label': label,
        'type': type,
        'access': access,
        if (unit != null) 'unit': unit,
        if (min != null) 'min': min,
        if (max != null) 'max': max,
        if (options != null) 'options': options,
        if (defaultValue != null) 'default': defaultValue,
        if (decimals != null) 'decimals': decimals,
        if (help != null) 'help': help,
        if (history != null) 'history': history,
        'value': value,
        'lastModified': lastModified?.millisecondsSinceEpoch,
      };

  SectionField withValue(dynamic newValue, {DateTime? stamp}) => SectionField(
        key: key,
        label: label,
        type: type,
        access: access,
        unit: unit,
        min: min,
        max: max,
        options: options,
        defaultValue: defaultValue,
        decimals: decimals,
        help: help,
        history: history,
        value: newValue,
        lastModified: stamp ?? lastModified,
      );

  bool get boolValue => value == true || (value is num && value != 0) || value == 'true';

  ScheduleValue get scheduleValue => ScheduleValue.fromJson(value);

  /// Value as text, e.g. "42 %", "On", "06:30", "5 min", "-" when unknown
  String get displayValue {
    if (value == null) return '-';
    switch (type) {
      case 'boolean':
        return boolValue ? 'On' : 'Off';
      case 'time':
        return value is num ? formatMinuteOfDay((value as num).toInt()) : '$value';
      case 'duration':
        return value is num ? formatSeconds((value as num).toInt()) : '$value';
      case 'schedule':
        final s = scheduleValue;
        return '${formatMinuteOfDay(s.t)} · ${describeDays(s.dayList)}';
      case 'number':
        final n = value is num ? value as num : num.tryParse('$value');
        if (n == null) return '$value';
        final text = formatNumber(n, decimals);
        return unit != null && unit!.isNotEmpty ? '$text $unit' : text;
      default:
        final text = '$value';
        return unit != null && unit!.isNotEmpty ? '$text $unit' : text;
    }
  }

  /// Error text for a candidate value, or null when it fits
  String? check(dynamic v) {
    switch (type) {
      case 'number':
        if (v is! num) return 'Enter a number';
        if (min != null && v < min!) return 'At least ${_n(min!)}${unit != null ? ' $unit' : ''}';
        if (max != null && v > max!) return 'At most ${_n(max!)}${unit != null ? ' $unit' : ''}';
        return null;
      case 'choice':
        if (options != null && options!.isNotEmpty && !options!.contains('$v')) return 'Pick one of the choices';
        return null;
      case 'time':
        return v is int && v >= 0 && v <= 1439 ? null : 'Pick a time';
      case 'duration':
        if (v is! int || v < 0) return 'Enter a duration';
        if (min != null && v < min!) return 'At least ${formatSeconds(min!.toInt())}';
        if (max != null && v > max!) return 'At most ${formatSeconds(max!.toInt())}';
        return null;
    }
    return null;
  }

  static String _n(num n) => n == n.roundToDouble() ? n.toInt().toString() : n.toString();
  static String? _str(dynamic v) => v is String && v.isNotEmpty ? v : null;
}

/// A schedule field's value: {en, t, days (bitmask, bit0 = Sunday), dur, val}
class ScheduleValue {
  final bool en;
  final int t; // minutes after midnight, device local time
  final int days; // bit0 = Sunday .. bit6 = Saturday
  final int dur; // minutes; 0 = until the device stops it
  final num val; // a plain number; what it means is up to the firmware

  const ScheduleValue({this.en = false, this.t = 360, this.days = 127, this.dur = 0, this.val = 1});

  factory ScheduleValue.fromJson(dynamic json) {
    if (json is! Map) return const ScheduleValue();
    int i(dynamic v, int fallback) => v is num ? v.toInt() : fallback;
    return ScheduleValue(
      en: json['en'] == true,
      t: i(json['t'], 360).clamp(0, 1439),
      days: i(json['days'], 127) & 127,
      dur: i(json['dur'], 0).clamp(0, 1440),
      val: json['val'] is num ? json['val'] as num : 1,
    );
  }

  Map<String, dynamic> toJson() => {'en': en, 't': t, 'days': days, 'dur': dur, 'val': val};

  List<int> get dayList => [for (var d = 0; d < 7; d++) if (days & (1 << d) != 0) d];

  static int maskOf(Iterable<int> days) => days.fold(0, (m, d) => m | (1 << d));

  ScheduleValue copyWith({bool? en, int? t, int? days, int? dur, num? val}) => ScheduleValue(
        en: en ?? this.en,
        t: t ?? this.t,
        days: days ?? this.days,
        dur: dur ?? this.dur,
        val: val ?? this.val,
      );
}

class DeviceSection {
  final String key;
  final String label;
  final List<SectionField> fields;

  const DeviceSection({required this.key, required this.label, required this.fields});

  factory DeviceSection.fromJson(Map<String, dynamic> json) {
    final key = '${json['key']}';
    final label = json['label'];
    return DeviceSection(
      key: key,
      label: label is String && label.isNotEmpty ? label : key,
      fields: json['fields'] is List
          ? (json['fields'] as List)
              .whereType<Map>()
              .where((m) => m['key'] != null)
              .map((m) => SectionField.fromJson(Map<String, dynamic>.from(m)))
              .toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {'key': key, 'label': label, 'fields': fields.map((f) => f.toJson()).toList()};

  DeviceSection withFields(List<SectionField> list) => DeviceSection(key: key, label: label, fields: list);
}

/// All sections of a device plus what the screens need around them.
class SectionSet {
  final List<DeviceSection> sections;
  final int utcOffsetMin;

  /// Schema hashes from the server ({project, device}); used to spot a
  /// device whose sections changed since they were cached.
  final String? projectSchema;
  final String? deviceSchema;

  /// Read from the device directly (GET /s) rather than the server
  final bool fromDevice;

  /// Device only: its clock is valid (schedules pause without one)
  final bool? clockValid;

  /// Device only: its sections differ from the cached ones (open online once)
  final bool schemaStale;

  const SectionSet({
    required this.sections,
    this.utcOffsetMin = 360,
    this.projectSchema,
    this.deviceSchema,
    this.fromDevice = false,
    this.clockValid,
    this.schemaStale = false,
  });

  /// Some schedule is switched on but the device has no clock
  bool get schedulesPaused =>
      clockValid == false &&
      sections.any((s) => s.fields.any((f) => f.type == 'schedule' && f.scheduleValue.en));

  bool get isEmpty => sections.isEmpty;

  /// From a server device response; empty when the project has no sections
  factory SectionSet.fromJson(Map<String, dynamic> json) {
    final schema = json['schema'];
    final offset = json['utcOffsetMin'];
    return SectionSet(
      sections: json['sections'] is List
          ? (json['sections'] as List)
              .whereType<Map>()
              .where((m) => m['key'] != null)
              .map((m) => DeviceSection.fromJson(Map<String, dynamic>.from(m)))
              .toList()
          : const [],
      utcOffsetMin: offset is num ? offset.toInt() : 360,
      projectSchema: schema is Map ? schema['project'] as String? : null,
      deviceSchema: schema is Map ? schema['device'] as String? : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'sections': sections.map((s) => s.toJson()).toList(),
        'utcOffsetMin': utcOffsetMin,
        'schema': {'project': projectSchema, 'device': deviceSchema},
      };

  /// First field with that key, sections in order
  SectionField? fieldByKey(String key) {
    for (final s in sections) {
      for (final f in s.fields) {
        if (f.key == key) return f;
      }
    }
    return null;
  }

  /// "section.field" -> (section key, field); a bare key finds the first
  /// field with it. Null when not found.
  (String, SectionField)? resolve(String ref) {
    final dot = ref.indexOf('.');
    for (final s in sections) {
      if (dot > 0 && s.key != ref.substring(0, dot)) continue;
      final key = dot > 0 ? ref.substring(dot + 1) : ref;
      for (final f in s.fields) {
        if (f.key == key) return (s.key, f);
      }
    }
    return null;
  }

  /// True when [hash] (from the device) is none of the hashes we know
  bool schemaDiffers(String? hash) {
    if (hash == null || hash.isEmpty) return false;
    final known = [projectSchema, deviceSchema].whereType<String>().where((h) => h.isNotEmpty);
    return known.isNotEmpty && !known.contains(hash);
  }

  /// Copy with values (and stamps) from the device's GET /s answer:
  /// {"_schema": hash, "<section>": {"<field>": {value, lastModified?}}, "sys": {...}}
  SectionSet mergeLocal(Map<String, dynamic> local) {
    final sys = local['sys'];
    final offset = sys is Map && sys['utcOffsetKnown'] != false && sys['utcOffsetMin'] is num
        ? (sys['utcOffsetMin'] as num).toInt()
        : utcOffsetMin;
    return SectionSet(
      utcOffsetMin: offset,
      projectSchema: projectSchema,
      deviceSchema: deviceSchema,
      fromDevice: true,
      clockValid: sys is Map ? sys['clockValid'] == true : null,
      schemaStale: schemaDiffers(local['_schema'] as String?),
      sections: sections.map((s) {
        final values = local[s.key];
        if (values is! Map) return s;
        return s.withFields(s.fields.map((f) {
          final v = values[f.key];
          if (v is! Map || !v.containsKey('value')) return f;
          return f.withValue(v['value'], stamp: parseStamp(v['lastModified']) ?? f.lastModified);
        }).toList());
      }).toList(),
    );
  }

  /// Copy with new values for one section (after a save)
  SectionSet withValues(String sectionKey, Map<String, dynamic> values, {DateTime? stamp}) {
    return SectionSet(
      utcOffsetMin: utcOffsetMin,
      projectSchema: projectSchema,
      deviceSchema: deviceSchema,
      fromDevice: fromDevice,
      clockValid: clockValid,
      schemaStale: schemaStale,
      sections: sections.map((s) {
        if (s.key != sectionKey) return s;
        return s.withFields(
            s.fields.map((f) => values.containsKey(f.key) ? f.withValue(values[f.key], stamp: stamp) : f).toList());
      }).toList(),
    );
  }
}

/// GET .../history -> {field, total, points: [{t (epoch ms), v}]}
class FieldHistory {
  final String field;
  final int total; // readings stored before thinning (max 600 returned)
  final List<HistoryPoint> points;

  const FieldHistory({required this.field, required this.total, required this.points});

  factory FieldHistory.fromJson(Map<String, dynamic> json) {
    final points = <HistoryPoint>[];
    if (json['points'] is List) {
      for (final p in (json['points'] as List).whereType<Map>()) {
        final t = p['t'];
        final v = p['v'];
        final n = v is bool ? (v ? 1 : 0) : (v is num ? v : null);
        if (t is num && n != null) {
          points.add(HistoryPoint(DateTime.fromMillisecondsSinceEpoch(t.toInt()), n.toDouble()));
        }
      }
    }
    points.sort((a, b) => a.time.compareTo(b.time));
    return FieldHistory(
      field: '${json['field'] ?? ''}',
      total: json['total'] is num ? (json['total'] as num).toInt() : points.length,
      points: points,
    );
  }
}

class HistoryPoint {
  final DateTime time;
  final double value;
  const HistoryPoint(this.time, this.value);
}

/// lastModified as epoch ms, ISO text or null
DateTime? parseStamp(dynamic v) {
  if (v is num && v > 0) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
  if (v is String) return DateTime.tryParse(v);
  return null;
}

/// Number as shown: [decimals] fixed digits when given; otherwise whole
/// numbers as they are, others with up to 2 decimals ("2.5", "3.14")
String formatNumber(num n, [int? decimals]) {
  if (decimals != null) return n.toStringAsFixed(decimals);
  if (n == n.roundToDouble()) return n.toInt().toString();
  return n.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
}
