import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/device_schedule.dart' show formatHourMinute, formatMinutes;
import '../models/run_history.dart';
import '../services/app_code_service.dart';
import '../theme/app_themes.dart';
import '../utils/api_exception.dart';
import '../widgets/dynamic_fields.dart';
import '../widgets/ui.dart';

/// When a control (e.g. the pump) was on, and an estimated electricity cost.
/// Built by the server from stored readings (no-account QR mode).
class RunHistoryScreen extends StatefulWidget {
  final String appCode;

  /// Labels for field keys, taken from the device's controls/readings
  final Map<String, String> labels;

  const RunHistoryScreen({super.key, required this.appCode, this.labels = const {}});

  @override
  State<RunHistoryScreen> createState() => _RunHistoryScreenState();
}

class _RunHistoryScreenState extends State<RunHistoryScreen> {
  final AppCodeService _service = AppCodeService();
  RunHistory? _data;
  String? _error;
  String? _off; // project has run history turned off (not an error)
  bool _loading = false;
  int _days = 1;
  String? _field;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await _service.getRuns(widget.appCode, days: _days, field: _field);
      if (!mounted) return;
      setState(() {
        _data = data;
        _field = data.field ?? _field;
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
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _label(String key) => widget.labels[key] ?? FieldView.labelFromKey(key);

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Run history'),
        bottom: _loading && data != null
            ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
            : null,
      ),
      body: _off != null
          ? EmptyState(icon: Icons.history, title: 'Run history is turned off', message: _off)
          : data == null
              ? (_error == null
                  ? const Loading()
                  : EmptyState(
                      icon: Icons.history,
                      title: 'Cannot load run history',
                      message: _error,
                      action: FilledButton(onPressed: _load, child: const Text('Try again')),
                    ))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      _filters(data),
                      if (_error != null) ...[const SizedBox(height: 12), Notice(_error!, tone: NoticeTone.warn)],
                      const SectionLabel('Total'),
                      TelemetryGrid(fields: [
                        FieldView(key: 'runs', label: 'Runs', type: 'string', value: '${data.totalRuns}'),
                        FieldView(
                            key: 'time', label: 'Time on', type: 'string', value: formatMinutes(data.totalMinutes)),
                        if (data.hasEnergy) ...[
                          FieldView(
                              key: 'kwh', label: 'Energy', type: 'string', value: RunHistory.kwhText(data.totalKwh)),
                          FieldView(
                              key: 'cost', label: 'Cost (est.)', type: 'string', value: data.money(data.totalCost)),
                        ],
                      ]),
                      const SizedBox(height: 12),
                      data.hasEnergy
                          ? Notice('Cost is an estimate: time on × '
                              '${data.watts != null ? '${_num(data.watts!)} W' : 'set power'} × '
                              '${data.pricePerKwh != null ? '${_num(data.pricePerKwh!)} ${data.currency}/kWh' : 'set price'}. '
                              'The device does not measure power.')
                          : const Notice('To see kWh and cost, set power and price on the website '
                              '(device page → Run history).'),
                      ..._runs(context, data),
                    ],
                  ),
                ),
    );
  }

  Widget _filters(RunHistory data) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 1, label: Text('24 h')),
            ButtonSegment(value: 7, label: Text('7 days')),
            ButtonSegment(value: 30, label: Text('30 days')),
          ],
          selected: {_days},
          showSelectedIcon: false,
          onSelectionChanged: (s) {
            setState(() => _days = s.first);
            _load();
          },
        ),
        if (data.fields.length > 1) ...[
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              title: const Text('Control'),
              trailing: DropdownButton<String>(
                value: data.fields.contains(_field) ? _field : null,
                underline: const SizedBox.shrink(),
                borderRadius: BorderRadius.circular(12),
                items: data.fields.map((f) => DropdownMenuItem(value: f, child: Text(_label(f)))).toList(),
                onChanged: (f) {
                  if (f == null || f == _field) return;
                  setState(() => _field = f);
                  _load();
                },
              ),
            ),
          ),
        ] else if (data.field != null) ...[
          const SizedBox(height: 8),
          Text('Showing when ${_label(data.field!)} was on',
              style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      ],
    );
  }

  /// Runs grouped by day (phone's local time), newest first
  List<Widget> _runs(BuildContext context, RunHistory data) {
    if (data.runs.isEmpty) {
      return [
        const SizedBox(height: 32),
        EmptyState(
          icon: Icons.history,
          title: 'No runs in this period',
          message: data.samples == 0 ? 'No readings were stored for this device in this period.' : null,
        ),
      ];
    }
    final groups = <DateTime, List<DeviceRun>>{};
    for (final run in data.runs) {
      final t = run.start.toLocal();
      groups.putIfAbsent(DateTime(t.year, t.month, t.day), () => []).add(run);
    }
    return [
      for (final entry in groups.entries) ...[
        SectionLabel(_dayTitle(entry.key)),
        Group(children: entry.value.map((r) => _runTile(context, data, r)).toList()),
      ],
    ];
  }

  Widget _runTile(BuildContext context, RunHistory data, DeviceRun run) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final start = run.start.toLocal();
    final end = run.end?.toLocal();
    final time = '${formatHourMinute(start.hour, start.minute)}–'
        '${end != null ? formatHourMinute(end.hour, end.minute) : 'now'}';
    final details = [
      formatMinutes(run.minutes),
      if (run.kwh != null) RunHistory.kwhText(run.kwh),
      if (run.cost != null) data.money(run.cost),
    ].join(' · ');

    String? note;
    Color? noteColor;
    if (run.running) {
      note = 'Running now';
      noteColor = AppThemes.good;
    } else if (run.wentOffline) {
      note = 'Device went offline while on';
      noteColor = AppThemes.warn;
    }

    return ListTile(
      title: Text(time, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(details, style: TextStyle(color: muted)),
          if (note != null) Text(note, style: TextStyle(fontSize: 13, color: noteColor)),
        ],
      ),
    );
  }

  String _dayTitle(DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return DateFormat('EEE d MMM').format(day);
  }

  static String _num(num n) => n == n.roundToDouble() ? n.toInt().toString() : n.toString();
}
