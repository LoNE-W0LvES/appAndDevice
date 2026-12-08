import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import '../config/build_config.dart';
import '../models/device_section.dart';
import '../services/section_source.dart';
import '../theme/app_themes.dart';
import '../utils/api_exception.dart';
import '../utils/time_format.dart';
import 'round_tank.dart';
import 'ui.dart';

/// A device drawn from its project's sections: one tab per section, in order.
/// The parent owns [set] (and polls it); this widget saves through [source]
/// and reports the stored values with [onChanged].
class SectionTabs extends StatefulWidget {
  final SectionSet set;
  final SectionSource source;
  final bool canEdit;

  /// Shown above the tabs (status line, banners)
  final List<Widget> header;
  final Future<void> Function() onRefresh;
  final ValueChanged<SectionSet> onChanged;

  /// Device mode only: ask the device to take the phone's clock
  final Future<void> Function()? onSendClock;

  /// Drawn above the tabs (default: the app build's home.deviceWidgets)
  final List<DeviceWidgetConfig>? deviceWidgets;

  const SectionTabs({
    super.key,
    required this.set,
    required this.source,
    required this.canEdit,
    required this.onRefresh,
    required this.onChanged,
    this.header = const [],
    this.onSendClock,
    this.deviceWidgets,
  });

  @override
  State<SectionTabs> createState() => _SectionTabsState();
}

class _SectionTabsState extends State<SectionTabs> {
  final Set<String> _busy = {};
  final Map<String, bool> _switching = {}; // "section.field" -> value being sent
  bool _sendingClock = false;

  SectionSet get _set => widget.set;

  Future<void> _save(DeviceSection section, SectionField field, dynamic value) async {
    final problem = field.check(value);
    if (problem != null) {
      toast(context, problem, error: true);
      return;
    }
    final id = '${section.key}.${field.key}';
    setState(() => _busy.add(id));
    try {
      final stored = await widget.source.save(section.key, {field.key: value});
      if (!mounted) return;
      widget.onChanged(_set.withValues(section.key, stored, stamp: DateTime.now()));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _sendClock() async {
    setState(() => _sendingClock = true);
    try {
      await widget.onSendClock?.call();
    } finally {
      if (mounted) setState(() => _sendingClock = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Device widgets (round tank)
  // ---------------------------------------------------------------------------

  /// Switch the bound pump field: shown at once, reverted on failure
  Future<void> _togglePump(String section, SectionField f) async {
    final id = '$section.${f.key}';
    if (_busy.contains(id)) return;
    final next = !f.boolValue;
    setState(() {
      _switching[id] = next;
      _busy.add(id);
    });
    try {
      final stored = await widget.source.save(section, {f.key: next});
      if (!mounted) return;
      widget.onChanged(_set.withValues(section, stored, stamp: DateTime.now()));
    } catch (_) {
      if (mounted) toast(context, "Couldn't switch the pump. Try again.", error: true);
    } finally {
      if (mounted) {
        setState(() {
          _switching.remove(id);
          _busy.remove(id);
        });
      }
    }
  }

  num? _num(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);

  List<Widget> _deviceWidgets(BuildContext context) {
    final out = <Widget>[];
    final width = MediaQuery.of(context).size.width;
    for (final w in widget.deviceWidgets ?? BuildConfig.current.deviceWidgets) {
      final levelRef = _set.resolve(w.level);
      if (levelRef == null || levelRef.$2.type != 'number') continue; // unknown field: skip
      final level = levelRef.$2;
      final min = level.min ?? 0;
      final max = level.max != null && level.max! > min ? level.max! : (min < 100 ? 100 : min + 100);
      num limit(String? ref, num? fixed, double share) {
        final f = ref == null ? null : _set.resolve(ref)?.$2;
        return _num(f?.value) ?? fixed ?? min + (max - min) * share;
      }

      var sw = w.switchField == null ? null : _set.resolve(w.switchField!);
      if (sw != null && sw.$2.type != 'boolean') sw = null;
      final id = sw == null ? null : '${sw.$1}.${sw.$2.key}';
      final canSwitch = sw != null && _canChange(sw.$2);
      String? note;
      if (sw != null && !canSwitch) {
        note = !widget.canEdit
            ? 'View only'
            : sw.$2.readOnly
                ? 'The pump is set by the device'
                : 'Change it online';
      }

      out.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: RoundTank(
            level: _num(level.value),
            valueText: level.displayValue,
            unit: level.unit,
            min: min,
            max: max,
            lower: limit(w.lower, w.lowerValue, 0.2),
            upper: limit(w.upper, w.upperValue, 0.8),
            pumpOn: sw == null ? null : (_switching[id] ?? sw.$2.boolValue),
            busy: id != null && _busy.contains(id),
            label: level.label,
            onTap: canSwitch ? () => _togglePump(sw!.$1, sw.$2) : null,
            note: note,
            onColor: w.onColor,
            lowColor: w.lowColor ?? RoundTank.defaultLow,
            highColor: w.highColor ?? RoundTank.defaultHigh,
            size: math.min(240, width - 64),
          ),
        ),
      ));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final sections = _set.sections;
    if (sections.length == 1) {
      return _tab(context, sections.single, withHeader: true);
    }
    final tanks = _deviceWidgets(context);
    if (tanks.isNotEmpty) {
      // Status, tanks and tab bar scroll away together with the tab content
      return DefaultTabController(
        length: sections.length,
        child: NestedScrollView(
          headerSliverBuilder: (context, _) => [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...widget.header, ...tanks]),
              ),
            ),
            SliverToBoxAdapter(
              child: TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [for (final s in sections) Tab(text: s.label)],
              ),
            ),
          ],
          body: TabBarView(children: [for (final s in sections) _tab(context, s)]),
        ),
      );
    }
    return DefaultTabController(
      length: sections.length,
      child: Column(
        children: [
          if (widget.header.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.header),
            ),
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final s in sections) Tab(text: s.label)],
          ),
          Expanded(
            child: TabBarView(children: [for (final s in sections) _tab(context, s)]),
          ),
        ],
      ),
    );
  }

  Widget _tab(BuildContext context, DeviceSection section, {bool withHeader = false}) {
    final schedules = section.fields.where((f) => f.type == 'schedule').toList();
    final others = section.fields.where((f) => f.type != 'schedule').toList();

    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (withHeader) ...[...widget.header, ..._deviceWidgets(context)],
          ..._notices(),
          if (others.isNotEmpty) Group(children: [for (final f in others) _fieldTile(context, section, f)]),
          if (schedules.isNotEmpty)
            Group(
              title: 'Schedules',
              children: [for (final f in schedules) _scheduleTile(context, section, f)],
            ),
          if (section.fields.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 48),
              child: EmptyState(icon: Icons.inbox_outlined, title: 'Nothing here yet'),
            ),
        ],
      ),
    );
  }

  List<Widget> _notices() {
    final list = <Widget>[];
    void add(Widget w) => list.add(Padding(padding: const EdgeInsets.only(bottom: 12), child: w));
    if (_set.fromDevice) {
      if (_set.schedulesPaused || _set.clockValid == false) {
        add(Notice(
          _set.schedulesPaused
              ? 'Schedules are paused: the device does not know the time.'
              : 'The device does not know the time yet.',
          tone: NoticeTone.error,
          action: widget.onSendClock == null
              ? null
              : _sendingClock
                  ? const Padding(padding: EdgeInsets.all(8), child: Spinner())
                  : TextButton(onPressed: _sendClock, child: const Text('Set time')),
        ));
      }
      if (_set.schemaStale) {
        add(const Notice(
          'This device\'s layout changed since it was last opened online. Open it once with internet to update.',
          tone: NoticeTone.warn,
        ));
      }
    }
    if (!widget.canEdit) {
      add(const Notice('View only: you can see the values but not change them.'));
    }
    return list;
  }

  // ---------------------------------------------------------------------------
  // Fields
  // ---------------------------------------------------------------------------

  Widget _fieldTile(BuildContext context, DeviceSection section, SectionField f) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final busy = _busy.contains('${section.key}.${f.key}');
    final editable = _canChange(f) && !busy;
    final age = f.lastModified != null ? formatAge(f.lastModified!) : null;
    final chartable = f.keepsHistory && (f.type == 'number' || f.type == 'boolean') && !widget.source.isLocal;
    final small = TextStyle(fontSize: 12, color: muted);
    // Name, then help text and other notes under it
    Widget? sub(List<String?> lines) {
      final text = lines.whereType<String>().join('\n');
      return text.isEmpty ? null : Text(text, style: small);
    }
    final chart = chartable
        ? IconButton(
            icon: Icon(Icons.show_chart, size: 20, color: muted),
            tooltip: 'History',
            visualDensity: VisualDensity.compact,
            onPressed: () => _openHistory(section, f),
          )
        : null;

    if (!editable && !busy) {
      final note = widget.source.isLocal && !f.onDevice ? 'Change it online' : null;
      return ListTile(
        title: Text(f.label),
        subtitle: sub([f.help, age != null ? 'Updated $age' : null, note]),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(f.displayValue, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          if (chartable) ...[const SizedBox(width: 4), Icon(Icons.show_chart, size: 18, color: muted)],
        ]),
        onTap: chartable ? () => _openHistory(section, f) : null,
      );
    }

    const spinner = Padding(padding: EdgeInsets.all(4), child: Spinner());
    switch (f.type) {
      case 'boolean':
        return ListTile(
          title: Text(f.label),
          subtitle: sub([f.help]),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (chart != null) chart,
            busy ? spinner : Switch(value: f.boolValue, onChanged: editable ? (v) => _save(section, f, v) : null),
          ]),
          onTap: editable ? () => _save(section, f, !f.boolValue) : null,
        );
      case 'choice':
        final options = f.options ?? const <String>[];
        return ListTile(
          title: Text(f.label),
          subtitle: sub([f.help]),
          trailing: busy
              ? spinner
              : DropdownButton<String>(
                  value: options.contains('${f.value}') ? '${f.value}' : null,
                  hint: Text(f.value == null ? '-' : '${f.value}'),
                  underline: const SizedBox.shrink(),
                  borderRadius: BorderRadius.circular(12),
                  items: options.map((o) => DropdownMenuItem(value: o, child: Text(o))).toList(),
                  onChanged: editable ? (v) => v == null ? null : _save(section, f, v) : null,
                ),
        );
      default:
        return ListTile(
          title: Text(f.label),
          subtitle: sub([f.help, _rangeText(f)]),
          trailing: busy
              ? spinner
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  if (chart != null) chart,
                  Text(f.displayValue, style: TextStyle(color: muted)),
                  if (editable) ...[const SizedBox(width: 4), Icon(Icons.chevron_right, size: 20, color: muted)],
                ]),
          onTap: editable ? () => _edit(section, f) : null,
        );
    }
  }

  /// Editable here: "both" and "server" fields, with rights. Talking to the
  /// device directly, "server" fields cannot be saved (it does not hold them).
  bool _canChange(SectionField f) => f.editable && widget.canEdit && (f.onDevice || !widget.source.isLocal);

  String? _rangeText(SectionField f) {
    if (f.type == 'duration' || f.type == 'time') return null;
    if (f.min == null && f.max == null) return null;
    String n(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
    final unit = f.unit != null ? ' ${f.unit}' : '';
    if (f.min != null && f.max != null) return '${n(f.min!)}–${n(f.max!)}$unit';
    return f.min != null ? 'At least ${n(f.min!)}$unit' : 'At most ${n(f.max!)}$unit';
  }

  Future<void> _edit(DeviceSection section, SectionField f) async {
    switch (f.type) {
      case 'time':
        final current = f.value is num ? (f.value as num).toInt() : 360;
        final picked = await showTimePicker(
          context: context,
          initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
          helpText: f.label,
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
            child: child!,
          ),
        );
        if (picked != null) await _save(section, f, picked.hour * 60 + picked.minute);
        return;
      case 'duration':
        final seconds = await showDialog<int>(
          context: context,
          builder: (_) => _DurationDialog(field: f),
        );
        if (seconds != null) await _save(section, f, seconds);
        return;
      default:
        final result = await showDialog<dynamic>(
          context: context,
          builder: (_) => _ValueDialog(field: f),
        );
        if (result != null) await _save(section, f, result);
    }
  }

  // ---------------------------------------------------------------------------
  // Schedules
  // ---------------------------------------------------------------------------

  Widget _scheduleTile(BuildContext context, DeviceSection section, SectionField f) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final s = f.scheduleValue;
    final busy = _busy.contains('${section.key}.${f.key}');
    final editable = _canChange(f) && !busy;
    return Opacity(
      opacity: s.en ? 1 : 0.55,
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        onTap: editable ? () => _editSchedule(section, f) : null,
        title: Row(children: [
          Text(formatMinuteOfDay(s.t), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
          const SizedBox(width: 10),
          Expanded(
            child: Text('${describeDays(s.dayList)} · ${f.label}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: muted)),
          ),
        ]),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(f.help == null ? scheduleActionText(s) : '${scheduleActionText(s)}\n${f.help}'),
        ),
        trailing: busy
            ? const Padding(padding: EdgeInsets.all(12), child: Spinner())
            : Switch(
                value: s.en,
                onChanged: editable ? (v) => _save(section, f, s.copyWith(en: v).toJson()) : null,
              ),
      ),
    );
  }

  Future<void> _editSchedule(DeviceSection section, SectionField f) async {
    final result = await Navigator.push<ScheduleValue>(
      context,
      MaterialPageRoute(
        builder: (_) => ScheduleEditScreen(
          field: f,
          zone: _set.utcOffsetMin != DateTime.now().timeZoneOffset.inMinutes ? zoneName(_set.utcOffsetMin) : null,
        ),
      ),
    );
    if (result != null) await _save(section, f, result.toJson());
  }

  // ---------------------------------------------------------------------------
  // History (server only)
  // ---------------------------------------------------------------------------

  void _openHistory(DeviceSection section, SectionField f) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _HistorySheet(source: widget.source, section: section.key, field: f),
    );
  }
}

/// "Value 1 · until the device stops it", "Value 25.5 · for 30 min".
/// What the value means is up to the firmware.
String scheduleActionText(ScheduleValue s) {
  final end = s.dur > 0 ? 'for ${formatMinutes(s.dur)}' : 'until the device stops it';
  return 'Value ${_numText(s.val)} · $end';
}

String _numText(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

/// "UTC+6", "UTC+5:30"
String zoneName(int offsetMin) {
  final sign = offsetMin < 0 ? '-' : '+';
  final abs = offsetMin.abs();
  final m = abs % 60;
  return 'UTC$sign${abs ~/ 60}${m == 0 ? '' : ':${m.toString().padLeft(2, '0')}'}';
}

// -----------------------------------------------------------------------------
// Dialogs
// -----------------------------------------------------------------------------

/// Number or text entry with range checks; pops the parsed value
class _ValueDialog extends StatefulWidget {
  final SectionField field;
  const _ValueDialog({required this.field});

  @override
  State<_ValueDialog> createState() => _ValueDialogState();
}

class _ValueDialogState extends State<_ValueDialog> {
  late final TextEditingController _text = TextEditingController(text: widget.field.value?.toString() ?? '');
  String? _error;

  bool get _number => widget.field.type == 'number';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final raw = _text.text.trim();
    final dynamic value = _number ? num.tryParse(raw) : raw;
    final problem = _number && value == null ? 'Enter a number' : widget.field.check(value);
    if (problem != null) return setState(() => _error = problem);
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.field.label),
      content: TextField(
        controller: _text,
        autofocus: true,
        keyboardType: _number ? const TextInputType.numberWithOptions(decimal: true, signed: true) : TextInputType.text,
        decoration: InputDecoration(suffixText: widget.field.unit, errorText: _error),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Set')),
      ],
    );
  }
}

/// Minutes + seconds entry; pops total seconds
class _DurationDialog extends StatefulWidget {
  final SectionField field;
  const _DurationDialog({required this.field});

  @override
  State<_DurationDialog> createState() => _DurationDialogState();
}

class _DurationDialogState extends State<_DurationDialog> {
  late final int _start = widget.field.value is num ? (widget.field.value as num).toInt() : 0;
  late final TextEditingController _min = TextEditingController(text: '${_start ~/ 60}');
  late final TextEditingController _sec = TextEditingController(text: '${_start % 60}');
  String? _error;

  @override
  void dispose() {
    _min.dispose();
    _sec.dispose();
    super.dispose();
  }

  void _submit() {
    final m = int.tryParse(_min.text.trim().isEmpty ? '0' : _min.text.trim());
    final s = int.tryParse(_sec.text.trim().isEmpty ? '0' : _sec.text.trim());
    if (m == null || s == null || m < 0 || s < 0 || s > 59) {
      return setState(() => _error = 'Minutes, and seconds 0–59');
    }
    final total = m * 60 + s;
    final problem = widget.field.check(total);
    if (problem != null) return setState(() => _error = problem);
    Navigator.pop(context, total);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.field.label),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Expanded(
            child: TextField(
              controller: _min,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Minutes'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _sec,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Seconds'),
              onSubmitted: (_) => _submit(),
            ),
          ),
        ]),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: const TextStyle(color: AppThemes.bad, fontSize: 13)),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Set')),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Schedule editor
// -----------------------------------------------------------------------------

/// Edit one schedule field. Pops the new [ScheduleValue] on save.
class ScheduleEditScreen extends StatefulWidget {
  final SectionField field;
  final String? zone; // shown when the phone's zone differs from the device's

  const ScheduleEditScreen({super.key, required this.field, this.zone});

  @override
  State<ScheduleEditScreen> createState() => _ScheduleEditScreenState();
}

class _ScheduleEditScreenState extends State<ScheduleEditScreen> {
  late ScheduleValue _s = widget.field.scheduleValue;
  late final Set<int> _days = _s.dayList.toSet();
  late bool _fixed = _s.dur > 0;
  late final TextEditingController _dur = TextEditingController(text: _s.dur > 0 ? '${_s.dur}' : '30');
  late final TextEditingController _val = TextEditingController(text: _numText(_s.val));
  String? _error;

  @override
  void dispose() {
    _dur.dispose();
    _val.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _s.t ~/ 60, minute: _s.t % 60),
      helpText: widget.zone != null ? 'Device time (${widget.zone})' : null,
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _s = _s.copyWith(t: picked.hour * 60 + picked.minute));
  }

  void _save() {
    setState(() => _error = null);
    if (_days.isEmpty) return setState(() => _error = 'Pick at least one day.');
    final v = num.tryParse(_val.text.trim());
    if (v == null) return setState(() => _error = 'Value: enter a number.');
    var value = _s.copyWith(days: ScheduleValue.maskOf(_days), val: v, dur: 0);
    if (_fixed) {
      final d = int.tryParse(_dur.text.trim());
      if (d == null || d < 1 || d > 1440) return setState(() => _error = 'Duration: 1 to 1440 minutes.');
      value = value.copyWith(dur: d);
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(title: Text(widget.field.label)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          Group(title: 'What', children: [
            SwitchListTile(
              title: const Text('Schedule on'),
              value: _s.en,
              onChanged: (v) => setState(() => _s = _s.copyWith(en: v)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: TextField(
                controller: _val,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: const InputDecoration(
                  labelText: 'Value',
                  helperText: 'Sent to the device at the set time. What it does is up to the device.',
                  helperMaxLines: 2,
                ),
              ),
            ),
          ]),
          Group(title: 'When', children: [
            ListTile(
              title: const Text('Time'),
              subtitle: widget.zone != null ? Text('Device time (${widget.zone})') : null,
              trailing: Text(formatMinuteOfDay(_s.t), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
              onTap: _pickTime,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Days · ${describeDays(_days)}', style: TextStyle(fontSize: 13, color: muted)),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final d in mondayFirst)
                    FilterChip(
                      label: Text(dayShortNames[d]),
                      selected: _days.contains(d),
                      showCheckmark: false,
                      onSelected: (sel) => setState(() => sel ? _days.add(d) : _days.remove(d)),
                    ),
                ]),
                const SizedBox(height: 4),
                Wrap(spacing: 4, children: [
                  TextButton(
                      onPressed: () => setState(() => _days
                        ..clear()
                        ..addAll([0, 1, 2, 3, 4, 5, 6])),
                      child: const Text('Every day')),
                  TextButton(
                      onPressed: () => setState(() => _days
                        ..clear()
                        ..addAll([1, 2, 3, 4, 5])),
                      child: const Text('Weekdays')),
                  TextButton(
                      onPressed: () => setState(() => _days
                        ..clear()
                        ..addAll([0, 6])),
                      child: const Text('Weekends')),
                ]),
              ]),
            ),
          ]),
          Group(title: 'How long', children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('No set time')),
                    ButtonSegment(value: true, label: Text('Fixed minutes')),
                  ],
                  selected: {_fixed},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(() => _fixed = v.first),
                ),
                const SizedBox(height: 10),
                if (_fixed)
                  TextField(
                    controller: _dur,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Duration', suffixText: 'min'),
                  )
                else
                  Text('Lasts until the device stops it.', style: TextStyle(fontSize: 13, color: muted)),
              ]),
            ),
          ]),
          if (_error != null) ...[const SizedBox(height: 16), Notice(_error!, tone: NoticeTone.error)],
          const SizedBox(height: 16),
          Text(
            'Schedules run on the device, with or without internet. The device needs to know the time: '
            'the app sends it whenever it connects nearby.',
            style: TextStyle(fontSize: 13, color: muted),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// History chart (last 24 h of a "device" field)
// -----------------------------------------------------------------------------

class _HistorySheet extends StatefulWidget {
  final SectionSource source;
  final String section;
  final SectionField field;

  const _HistorySheet({required this.source, required this.section, required this.field});

  @override
  State<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<_HistorySheet> {
  FieldHistory? _data;
  String? _error;
  int _hours = 24;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _data = null;
      _error = null;
    });
    try {
      final data = await widget.source.history(widget.section, widget.field.key, hours: _hours);
      if (mounted) setState(() => _data = data);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final f = widget.field;
    final data = _data;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(f.label, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('Now ${f.displayValue}${f.lastModified != null ? ' · ${formatAge(f.lastModified!)}' : ''}',
                style: TextStyle(color: muted)),
            const SizedBox(height: 12),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 6, label: Text('6 h')),
                ButtonSegment(value: 24, label: Text('24 h')),
                ButtonSegment(value: 168, label: Text('7 days')),
              ],
              selected: {_hours},
              showSelectedIcon: false,
              onSelectionChanged: (v) {
                _hours = v.first;
                _load();
              },
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 200,
              child: _error != null
                  ? Center(child: Text(_error!, textAlign: TextAlign.center))
                  : data == null
                      ? const Center(child: Spinner())
                      : data.points.isEmpty
                          ? Center(child: Text('No readings in this period', style: TextStyle(color: muted)))
                          : HistoryChart(
                              points: data.points,
                              step: f.type == 'boolean',
                              unit: f.unit,
                              color: Theme.of(context).colorScheme.primary,
                              textColor: muted,
                            ),
            ),
            if (data != null && data.points.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '${data.total} readings${data.total > data.points.length ? ', ${data.points.length} shown' : ''}',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Simple line (or on/off step) chart with min/max and start/end labels
class HistoryChart extends StatelessWidget {
  final List<HistoryPoint> points;
  final bool step;
  final String? unit;
  final Color color;
  final Color textColor;

  const HistoryChart({
    super.key,
    required this.points,
    this.step = false,
    this.unit,
    required this.color,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.infinite,
      painter: _ChartPainter(points: points, step: step, unit: unit, color: color, textColor: textColor),
    );
  }
}

class _ChartPainter extends CustomPainter {
  final List<HistoryPoint> points;
  final bool step;
  final String? unit;
  final Color color;
  final Color textColor;

  _ChartPainter({required this.points, required this.step, this.unit, required this.color, required this.textColor});

  TextPainter _label(String text) => TextPainter(
        text: TextSpan(text: text, style: TextStyle(fontSize: 11, color: textColor)),
        textDirection: TextDirection.ltr,
      )..layout();

  String _n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    var lo = step ? 0.0 : points.map((p) => p.value).reduce(math.min);
    var hi = step ? 1.0 : points.map((p) => p.value).reduce(math.max);
    if (hi == lo) {
      hi += 1;
      lo -= 1;
    }
    final t0 = points.first.time.millisecondsSinceEpoch.toDouble();
    final t1 = math.max(points.last.time.millisecondsSinceEpoch.toDouble(), t0 + 1);

    final top = step ? _label('On') : _label('${_n(hi)}${unit != null ? ' $unit' : ''}');
    final bottom = step ? _label('Off') : _label('${_n(lo)}${unit != null ? ' $unit' : ''}');
    final left = math.max(top.width, bottom.width) + 8;
    const bottomPad = 18.0;
    final chart = Rect.fromLTWH(left, 6, size.width - left, size.height - bottomPad - 6);

    final grid = Paint()
      ..color = textColor.withValues(alpha: 0.2)
      ..strokeWidth = 1;
    canvas.drawLine(chart.topLeft, chart.topRight, grid);
    canvas.drawLine(chart.bottomLeft, chart.bottomRight, grid);
    top.paint(canvas, Offset(0, chart.top - top.height / 2));
    bottom.paint(canvas, Offset(0, chart.bottom - bottom.height / 2));

    Offset at(HistoryPoint p) => Offset(
          chart.left + (p.time.millisecondsSinceEpoch - t0) / (t1 - t0) * chart.width,
          chart.bottom - (p.value - lo) / (hi - lo) * chart.height,
        );

    final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
    for (var i = 1; i < points.length; i++) {
      final o = at(points[i]);
      if (step) path.lineTo(o.dx, at(points[i - 1]).dy);
      path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );

    final sameDay = points.first.time.day == points.last.time.day;
    final fmt = sameDay ? DateFormat.Hm() : DateFormat('d MMM HH:mm');
    final start = _label(fmt.format(points.first.time.toLocal()));
    final end = _label(fmt.format(points.last.time.toLocal()));
    start.paint(canvas, Offset(chart.left, chart.bottom + 4));
    end.paint(canvas, Offset(chart.right - end.width, chart.bottom + 4));
  }

  @override
  bool shouldRepaint(covariant _ChartPainter old) => old.points != points || old.color != color;
}
