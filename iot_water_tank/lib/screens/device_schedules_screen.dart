import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../models/device_schedule.dart';
import '../services/app_code_service.dart';
import '../services/schedule_backend.dart';
import '../theme/app_themes.dart';
import '../utils/api_exception.dart';
import '../widgets/dynamic_fields.dart';
import '../widgets/ui.dart';

/// Value of a control as text: true -> "On", 40 -> "40 %"
String scheduleValueText(FieldView? control, dynamic value) {
  if (value is bool) return value ? 'On' : 'Off';
  if (control?.type == 'boolean') {
    return (value is num ? value != 0 : value == 'true') ? 'On' : 'Off';
  }
  final unit = control?.unit;
  return unit != null && unit.isNotEmpty ? '$value $unit' : '$value';
}

/// Switch a device's controls at set times. Works online through the
/// website (QR app code) or offline on the device itself ([backend]).
/// Times are the server's (or device's) local time. Editing needs [canControl].
class DeviceSchedulesScreen extends StatefulWidget {
  final ScheduleBackend backend;
  final String deviceName;
  final List<FieldView> controls;

  /// Device settings: pump mode and level threshold are shown here if present
  final List<FieldView> settings;
  final bool canControl;

  const DeviceSchedulesScreen({
    super.key,
    required this.backend,
    required this.deviceName,
    required this.controls,
    this.settings = const [],
    required this.canControl,
  });

  @override
  State<DeviceSchedulesScreen> createState() => _DeviceSchedulesScreenState();
}

class _DeviceSchedulesScreenState extends State<DeviceSchedulesScreen> {
  ScheduleBackend get _backend => widget.backend;
  ScheduleList? _data;
  String? _error;
  String? _off; // project has schedules turned off (not an error)
  final Set<String> _busy = {};
  late List<FieldView> _settings = widget.settings;

  @override
  void initState() {
    super.initState();
    _load().then((_) => _loadSettings());
  }

  /// Device backend reads settings itself (the website ones come with the device)
  Future<void> _loadSettings() async {
    try {
      final fresh = await _backend.loadSettings();
      if (fresh != null && mounted) setState(() => _settings = fresh);
    } on ApiException catch (_) {
      // Pump mode just stays hidden
    }
  }

  /// Controls a schedule may switch here. The device runs only the pump.
  List<FieldView> get _controls {
    final allowed = _backend.allowedFields;
    if (allowed == null) return widget.controls;
    final list = widget.controls.where((c) => allowed.contains(c.key)).toList();
    if (list.isEmpty && allowed.contains(LocalScheduleBackend.deviceField)) {
      return const [FieldView(key: LocalScheduleBackend.deviceField, label: 'Pump', type: 'boolean', value: false)];
    }
    return list;
  }

  Future<void> _sendTime() async {
    setState(() => _busy.add('time'));
    final backend = _backend;
    if (backend is LocalScheduleBackend) {
      final note = await backend.sendTime();
      if (mounted && note != null) toast(context, note, error: true);
    }
    await _load();
    if (mounted) setState(() => _busy.remove('time'));
  }

  FieldView? _setting(String key) {
    for (final s in _settings) {
      if (s.key == key) return s;
    }
    return null;
  }

  Future<void> _setSetting(FieldView field, dynamic value) async {
    final busyKey = 'cfg:${field.key}';
    setState(() => _busy.add(busyKey));
    try {
      final fresh = await _backend.setSetting(field.key, value);
      if (mounted) setState(() => _settings = fresh);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(busyKey));
    }
  }

  /// Pump mode (level / schedule / both) and the level for "both".
  /// Hidden on firmware without these settings.
  List<Widget> _modeSection() {
    final mode = _setting(AppConfig.pumpModeKey);
    if (mode == null) return const [];
    final level = _setting(AppConfig.scheduleLevelKey);
    final longRun = _setting(AppConfig.scheduleLongRunKey);
    const names = {
      'level': 'Water level only',
      'schedule': 'Schedules only',
      'both': 'Schedules, if level is low',
    };
    final current = '${mode.value}';
    final options = (mode.options != null && mode.options!.isNotEmpty) ? mode.options! : names.keys.toList();
    final editable = widget.canControl && !_busy.contains('cfg:${mode.key}');
    final help = switch (current) {
      'level' => 'The pump starts by water level, as before.',
      'schedule' => 'Only scheduled times start the pump.',
      'both' => 'At a scheduled time the pump starts only if the level is below '
          '${level != null ? level.displayValue : 'the set level'}.',
      _ => null,
    };
    return [
      Group(title: 'Pump mode', children: [
        ListTile(
          title: const Text('Start the pump by'),
          subtitle: help != null ? Text(help) : null,
          trailing: _busy.contains('cfg:${mode.key}')
              ? const Spinner()
              : DropdownButton<String>(
                  value: options.contains(current) ? current : null,
                  hint: Text(current),
                  underline: const SizedBox.shrink(),
                  borderRadius: BorderRadius.circular(12),
                  items: options.map((o) => DropdownMenuItem(value: o, child: Text(names[o] ?? o))).toList(),
                  onChanged: editable ? (v) => v == null || v == current ? null : _setSetting(mode, v) : null,
                ),
        ),
        if (current == 'both' && level != null)
          ControlRow(
            field: level,
            busy: _busy.contains('cfg:${level.key}'),
            onChanged: widget.canControl ? (v) => _setSetting(level, v) : null,
          ),
        if (current != 'level' && longRun != null)
          ControlRow(
            field: FieldView(
              key: longRun.key,
              label: 'Let scheduled runs go past 45 min',
              type: 'boolean',
              value: longRun.value,
            ),
            busy: _busy.contains('cfg:${longRun.key}'),
            onChanged: widget.canControl ? (v) => _setSetting(longRun, v) : null,
          ),
      ]),
      const SizedBox(height: 8),
    ];
  }

  Future<void> _load() async {
    try {
      final data = await _backend.load();
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
        _off = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (AppCodeService.isFeatureOff(e)) {
        setState(() => _off = e.message);
      } else {
        setState(() => _error = e.message);
      }
    }
  }

  FieldView? _control(String key) {
    for (final c in [...widget.controls, ..._controls]) {
      if (c.key == key) return c;
    }
    return null;
  }

  Future<void> _setEnabled(DeviceSchedule s, bool enabled) async {
    setState(() => _busy.add(s.id));
    try {
      await _backend.update(s, {'enabled': enabled});
      await _load();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(s.id));
    }
  }

  Future<void> _delete(DeviceSchedule s) async {
    final ok = await confirm(
      context,
      title: 'Delete schedule?',
      message: '${s.timeText} · ${s.daysText}\n${_actionText(s)}',
      action: 'Delete',
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy.add(s.id));
    try {
      await _backend.delete(s);
      await _load();
      if (mounted) toast(context, 'Schedule deleted');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(s.id));
    }
  }

  Future<void> _openForm([DeviceSchedule? existing]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ScheduleFormScreen(
          backend: _backend,
          controls: _controls,
          existing: existing,
          zoneName: _data?.zoneName,
          showZone: _data?.phoneZoneDiffers ?? false,
        ),
      ),
    );
    if (saved == true) await _load();
  }

  /// "Pump -> On for 30 min"
  String _actionText(DeviceSchedule s) {
    final control = _control(s.field);
    final name = control?.label ?? FieldView.labelFromKey(s.field);
    final turnsOn =
        control?.type == 'boolean' && (s.value == true || s.value == 'true' || (s.value is num && s.value != 0));
    final duration = s.durationMin != null ? ' for ${formatMinutes(s.durationMin!)}' : (turnsOn ? ' · until full' : '');
    return '$name → ${scheduleValueText(control, s.value)}$duration';
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final canEdit = widget.canControl && _controls.isNotEmpty;
    final full = data?.max != null && data!.schedules.length >= data.max!;
    return Scaffold(
      appBar: AppBar(title: Text(_backend.isLocal ? 'Schedules (on device)' : 'Schedules')),
      floatingActionButton: canEdit && data != null && !full
          ? FloatingActionButton.extended(
              onPressed: () => _openForm(),
              icon: const Icon(Icons.add),
              label: const Text('Add schedule'),
            )
          : null,
      body: _off != null
          ? EmptyState(icon: Icons.schedule, title: 'Schedules are turned off', message: _off)
          : data == null
              ? (_error == null
                  ? const Loading()
                  : EmptyState(
                      icon: Icons.schedule,
                      title: 'Cannot load schedules',
                      message: _error,
                      action: FilledButton(onPressed: _load, child: const Text('Try again')),
                    ))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    children: [
                      if (_error != null) ...[Notice(_error!, tone: NoticeTone.warn), const SizedBox(height: 12)],
                      if (!widget.canControl)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: Notice('This code is view only. You can see the schedules but not change them.'),
                        ),
                      ..._deviceNotices(data),
                      if (!_backend.isLocal && data.phoneZoneDiffers)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Notice('Times are the server\'s time (${data.zoneName}), not your phone\'s.'
                              '${data.serverTime != null ? ' It is ${_clock(data, data.serverTime!)} there now.' : ''}'),
                        ),
                      ..._modeSection(),
                      if (data.schedules.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 48),
                          child: EmptyState(
                            icon: Icons.schedule,
                            title: 'No schedules yet',
                            message: canEdit
                                ? 'Switch a control on or off at set times, for example the pump at 06:00 on weekdays.'
                                : null,
                          ),
                        )
                      else
                        Group(children: data.schedules.map((s) => _tile(context, data, s, canEdit)).toList()),
                      if (data.max != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                          child: Text(
                            '${data.schedules.length} of ${data.max} schedules${full ? ' (full)' : ''}',
                            style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                        ),
                      const SizedBox(height: 16),
                      _HowItWorks(local: _backend.isLocal, runsOnDevice: data.runsOnDevice),
                    ],
                  ),
                ),
    );
  }

  /// Offline (device) mode: clock state. Online: which schedules run on the device.
  List<Widget> _deviceNotices(ScheduleList data) {
    final widgets = <Widget>[];
    void add(Widget w) => widgets.add(Padding(padding: const EdgeInsets.only(bottom: 12), child: w));
    if (_backend.isLocal) {
      if (data.paused || data.timeValid == false) {
        add(Notice(
          'Schedules are paused: the device does not know the time.',
          tone: NoticeTone.error,
          action: _busy.contains('time')
              ? const Padding(padding: EdgeInsets.all(8), child: Spinner())
              : TextButton(onPressed: _sendTime, child: const Text('Set time')),
        ));
      } else {
        add(Notice('Connected to the device directly. Changes sync to the website when it is online.'
            '${data.deviceLocalTime != null ? ' Device time: ${data.deviceLocalTime}.' : ''}'));
      }
    } else if (data.runsOnDevice) {
      add(const Notice('Pump on/off schedules are kept on the device and run even without internet.'));
    }
    return widgets;
  }

  String _clock(ScheduleList data, DateTime t) {
    final at = data.inServerZone(t);
    return formatHourMinute(at.hour, at.minute);
  }

  Widget _tile(BuildContext context, ScheduleList data, DeviceSchedule s, bool canEdit) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final busy = _busy.contains(s.id);
    final lines = <Widget>[
      Text(_actionText(s), style: const TextStyle(fontSize: 14)),
      if (s.runsOn != null && !_backend.isLocal)
        Text(
          s.runsOn == 'device'
              ? 'Runs on the device · works offline'
              : 'Runs from the server · skipped if device offline',
          style: TextStyle(fontSize: 13, color: muted),
        ),
      if (s.enabled && s.nextRunAt != null)
        Text('Next: ${data.describe(s.nextRunAt!)}', style: TextStyle(fontSize: 13, color: muted)),
      if (s.revertAt != null)
        Text('Switches back: ${data.describe(s.revertAt!)}', style: TextStyle(fontSize: 13, color: muted)),
      if (s.lastResult != null)
        Text(
          'Last: ${s.lastResult}${s.lastRunAt != null ? ' (${data.describe(s.lastRunAt!)})' : ''}',
          style: TextStyle(fontSize: 13, color: _resultColor(s.lastResult!, muted)),
        ),
    ];

    return Opacity(
      opacity: s.enabled ? 1 : 0.55,
      child: ListTile(
        onTap: canEdit && !busy ? () => _openForm(s) : null,
        contentPadding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
        title: Row(
          children: [
            Text(s.timeText, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                [s.daysText, if (s.label != null) s.label!].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: muted),
              ),
            ),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: lines),
        ),
        trailing: busy
            ? const Padding(padding: EdgeInsets.all(12), child: Spinner())
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(value: s.enabled, onChanged: canEdit ? (v) => _setEnabled(s, v) : null),
                  if (canEdit)
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'Delete',
                      onPressed: () => _delete(s),
                    ),
                ],
              ),
      ),
    );
  }

  Color _resultColor(String result, Color fallback) {
    final r = result.toLowerCase();
    if (r.startsWith('done') || r.startsWith('ok')) return AppThemes.good;
    if (r.startsWith('skipped')) return AppThemes.warn;
    if (r.startsWith('fail') || r.startsWith('error')) return AppThemes.bad;
    return fallback;
  }
}

class _HowItWorks extends StatelessWidget {
  final bool local;
  final bool runsOnDevice;
  const _HowItWorks({this.local = false, this.runsOnDevice = false});

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 13, height: 1.4, color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        'How schedules work\n'
        '${local || runsOnDevice ? '• Pump schedules run on the device itself, with or without internet. The device needs the time: the app sends it when connected nearby.\n' : ''}'
        '${local ? '' : '• Other schedules are sent by the server at the set time. If the device is offline then, they are skipped.\n'}'
        '• "Switch back" only happens if nobody changed the control in the meantime.\n'
        '• The device\'s own safety rules (tank full, dry run) still apply.\n'
        '• "Last" shows what happened the last time it ran.',
        style: style,
      ),
    );
  }
}

/// Add or edit one schedule. Pops true when saved.
class ScheduleFormScreen extends StatefulWidget {
  final ScheduleBackend backend;
  final List<FieldView> controls;
  final DeviceSchedule? existing;
  final String? zoneName;
  final bool showZone;

  const ScheduleFormScreen({
    super.key,
    required this.backend,
    required this.controls,
    this.existing,
    this.zoneName,
    this.showZone = false,
  });

  @override
  State<ScheduleFormScreen> createState() => _ScheduleFormScreenState();
}

class _ScheduleFormScreenState extends State<ScheduleFormScreen> {
  late FieldView _control;
  dynamic _value;
  late TimeOfDay _time;
  late Set<int> _days;
  final _valueText = TextEditingController();
  final _duration = TextEditingController();
  bool _fixed = false; // stop after fixed minutes, else "until full" / leave it
  final _label = TextEditingController();
  bool _saving = false;
  String? _error;

  bool get _isBool => _control.type == 'boolean';
  bool get _isDropdown => _control.options != null && _control.options!.isNotEmpty;
  bool get _isNumber => !_isDropdown && _control.type == 'number';

  @override
  void initState() {
    super.initState();
    final s = widget.existing;
    _control = widget.controls.firstWhere((c) => c.key == s?.field, orElse: () => widget.controls.first);
    _time = s != null ? TimeOfDay(hour: s.hour, minute: s.minute) : const TimeOfDay(hour: 6, minute: 0);
    _days = s != null ? s.days.toSet() : {0, 1, 2, 3, 4, 5, 6};
    _label.text = s?.label ?? '';
    _duration.text = s?.durationMin?.toString() ?? '30';
    _fixed = s?.durationMin != null;
    _resetValue(s?.value);
  }

  @override
  void dispose() {
    _valueText.dispose();
    _duration.dispose();
    _label.dispose();
    super.dispose();
  }

  /// Pick a starting value that fits the chosen control
  void _resetValue(dynamic initial) {
    if (_isBool) {
      // New schedule defaults to "On"
      _value = initial == null || initial == true || initial == 'true' || (initial is num && initial != 0);
    } else if (_isDropdown) {
      final options = _control.options!;
      _value = options.contains('$initial') ? '$initial' : options.first;
    } else {
      _value = initial ?? _control.value;
      _valueText.text = _value?.toString() ?? '';
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _time,
      helpText: widget.backend.isLocal
          ? 'Device time'
          : widget.zoneName != null
              ? 'Server time (${widget.zoneName})'
              : null,
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _time = picked);
  }

  Future<void> _save() async {
    setState(() => _error = null);
    dynamic value = _value;
    if (!_isBool && !_isDropdown) {
      final text = _valueText.text.trim();
      if (_isNumber) {
        value = num.tryParse(text);
        if (value == null) return setState(() => _error = 'Enter a number for ${_control.label}.');
      } else {
        if (text.isEmpty) return setState(() => _error = 'Enter a value for ${_control.label}.');
        value = text;
      }
    }
    if (_days.isEmpty) return setState(() => _error = 'Pick at least one day.');

    int duration = 0;
    if (_isBool && _fixed) {
      final d = int.tryParse(_duration.text.trim());
      if (d == null || d < 1 || d > 1440) {
        return setState(() => _error = 'Fixed time: enter 1 to 1440 minutes (24 h).');
      }
      duration = d;
    }

    final body = <String, dynamic>{
      'field': _control.key,
      'value': value,
      'hour': _time.hour,
      'minute': _time.minute,
      'days': (_days.toList()..sort()),
      if (_isBool) 'durationMin': duration,
      // Empty label only sent on edit, to clear an old one
      if (_label.text.trim().isNotEmpty || widget.existing != null) 'label': _label.text.trim(),
    };

    setState(() => _saving = true);
    try {
      if (widget.existing == null) {
        await widget.backend.create(body);
      } else {
        await widget.backend.update(widget.existing!, body);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(title: Text(widget.existing == null ? 'Add schedule' : 'Edit schedule')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          Group(title: 'What', children: [
            ListTile(
              title: const Text('Control'),
              trailing: DropdownButton<String>(
                value: _control.key,
                underline: const SizedBox.shrink(),
                borderRadius: BorderRadius.circular(12),
                items: widget.controls.map((c) => DropdownMenuItem(value: c.key, child: Text(c.label))).toList(),
                onChanged: (key) {
                  if (key == null) return;
                  setState(() {
                    _control = widget.controls.firstWhere((c) => c.key == key);
                    _resetValue(null);
                  });
                },
              ),
            ),
            _valueRow(),
          ]),
          Group(title: 'When', children: [
            ListTile(
              title: const Text('Time'),
              subtitle: widget.showZone && widget.zoneName != null ? Text('Server time (${widget.zoneName})') : null,
              trailing: Text(formatHourMinute(_time.hour, _time.minute),
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
              onTap: _pickTime,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Days · ${describeDays(_days.toList())}', style: TextStyle(fontSize: 13, color: muted)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [1, 2, 3, 4, 5, 6, 0]
                        .map((d) => FilterChip(
                              label: Text(dayShortNames[d]),
                              selected: _days.contains(d),
                              showCheckmark: false,
                              onSelected: (on) => setState(() => on ? _days.add(d) : _days.remove(d)),
                            ))
                        .toList(),
                  ),
                  const SizedBox(height: 4),
                  Wrap(spacing: 4, children: [
                    TextButton(
                        onPressed: () => setState(() => _days = {0, 1, 2, 3, 4, 5, 6}), child: const Text('Every day')),
                    TextButton(onPressed: () => setState(() => _days = {1, 2, 3, 4, 5}), child: const Text('Weekdays')),
                    TextButton(onPressed: () => setState(() => _days = {0, 6}), child: const Text('Weekends')),
                  ]),
                ],
              ),
            ),
          ]),
          if (_isBool) _stopGroup(muted),
          Group(title: 'Optional', children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: TextField(
                controller: _label,
                maxLength: widget.backend.maxLabel,
                decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Morning fill'),
              ),
            ),
          ]),
          if (_error != null) ...[const SizedBox(height: 16), Notice(_error!, tone: NoticeTone.error)],
          const SizedBox(height: 16),
          Text(
            'Skipped if the device is offline at that time. The device\'s safety rules (tank full, dry run) still apply.',
            style: TextStyle(fontSize: 13, color: muted),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving ? const Spinner(color: Colors.white) : const Text('Save'),
          ),
        ],
      ),
    );
  }

  /// How a switched control stops: on -> "until full" or fixed minutes;
  /// off -> stay off or back on after fixed minutes. Sent as durationMin (0 = no switch back).
  Widget _stopGroup(Color muted) {
    final on = _value == true;
    return Group(title: on ? 'Stop' : 'Then', children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(on ? 'Until full' : 'Stay off')),
                ButtonSegment(value: true, label: Text(on ? 'Fixed minutes' : 'Back on after')),
              ],
              selected: {_fixed},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => _fixed = v.first),
            ),
            const SizedBox(height: 10),
            if (_fixed)
              TextField(
                controller: _duration,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: on ? 'Turn off after' : 'Turn back on after',
                  suffixText: 'min',
                  helperText: 'Only if nobody changed it in the meantime.',
                ),
              )
            else
              Text(
                on
                    ? 'Runs until the device stops it (tank full or its safety rules).'
                    : 'Stays off until someone or another schedule turns it on.',
                style: TextStyle(fontSize: 13, color: muted),
              ),
          ],
        ),
      ),
    ]);
  }

  Widget _valueRow() {
    if (_isBool) {
      return SwitchListTile(
        title: const Text('Set to'),
        subtitle: Text(_value == true ? 'On' : 'Off'),
        value: _value == true,
        onChanged: (v) => setState(() => _value = v),
      );
    }
    if (_isDropdown) {
      return ListTile(
        title: const Text('Set to'),
        trailing: DropdownButton<String>(
          value: _value as String,
          underline: const SizedBox.shrink(),
          borderRadius: BorderRadius.circular(12),
          items: _control.options!.map((o) => DropdownMenuItem(value: o, child: Text(o))).toList(),
          onChanged: (v) => setState(() => _value = v),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: TextField(
        controller: _valueText,
        keyboardType:
            _isNumber ? const TextInputType.numberWithOptions(decimal: true, signed: true) : TextInputType.text,
        decoration: InputDecoration(labelText: 'Set to', suffixText: _control.unit),
      ),
    );
  }
}
