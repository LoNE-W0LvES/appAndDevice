import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../models/device.dart';
import '../models/device_config_parameter.dart';
import '../providers/device_provider.dart';
import '../services/offline_device_service.dart';
import '../utils/api_exception.dart';
import '../widgets/dynamic_fields.dart';
import '../widgets/ui.dart';

/// Edit the device's configuration. Only changed fields are sent:
/// to the device directly when it is on this network, else to the server,
/// which pushes the change to the device.
class DeviceConfigEditScreen extends StatefulWidget {
  final Device device;

  const DeviceConfigEditScreen({super.key, required this.device});

  @override
  State<DeviceConfigEditScreen> createState() => _DeviceConfigEditScreenState();
}

class _DeviceConfigEditScreenState extends State<DeviceConfigEditScreen> {
  final _formKey = GlobalKey<FormState>();
  final _offlineDeviceService = OfflineDeviceService();

  late final Map<String, DeviceConfigParameter> _original = Map.from(widget.device.deviceConfig);
  late final Map<String, DeviceConfigParameter> _edited = Map.from(widget.device.deviceConfig);
  final Set<String> _changed = {};
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _offlineDeviceService.initialize();
  }

  void _update(String key, dynamic value) {
    setState(() {
      _edited[key] = _edited[key]!.withNewValue(value);
      if (value != _original[key]?.value) {
        _changed.add(key);
      } else {
        _changed.remove(key);
      }
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _changed.isEmpty) return;
    setState(() => _isSaving = true);

    try {
      final changed = {for (final key in _changed) key: _edited[key]!.value};
      final target = await _offlineDeviceService.updateConfig(widget.device, changed);
      if (!mounted) return;
      context.read<DeviceProvider>().setSelectedDevice(widget.device.copyWith(deviceConfig: _edited));
      toast(
        context,
        '${_changed.length} setting${_changed.length == 1 ? '' : 's'} saved '
        '${target == UpdateTarget.local ? 'on the device' : 'on the server'}',
      );
      Navigator.pop(context);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      toast(context, e.message, error: true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      toast(context, 'Something went wrong. Please try again.', error: true);
    }
  }

  Future<bool> _confirmDiscard() async {
    if (_changed.isEmpty) return true;
    return confirm(
      context,
      title: 'Discard changes?',
      message: 'You have ${_changed.length} unsaved change${_changed.length == 1 ? '' : 's'}.',
      action: 'Discard',
      danger: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = widget.device.controlData['config_update']?.boolValue ?? false;
    final fields = _edited.entries
        .where((e) => !e.value.hidden && !e.value.system && !AppConfig.isSystemControl(e.key))
        .toList();

    return PopScope(
      canPop: _changed.isEmpty || _isSaving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Configuration')),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              Text(widget.device.name, style: Theme.of(context).textTheme.bodySmall),
              if (pending) ...[
                const SizedBox(height: 12),
                const Notice('A configuration update is waiting. The device will apply it soon.',
                    tone: NoticeTone.warn),
              ],
              const SizedBox(height: 8),
              if (fields.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 48),
                  child: EmptyState(icon: Icons.tune, title: 'Nothing to configure'),
                )
              else
                ...fields.map((e) => _field(e.key, e.value)),
            ],
          ),
        ),
        bottomNavigationBar: _changed.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: FilledButton(
                    onPressed: _isSaving ? null : _save,
                    child: _isSaving
                        ? const Spinner()
                        : Text('Save ${_changed.length} change${_changed.length == 1 ? '' : 's'}'),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _field(String key, DeviceConfigParameter param) {
    final scheme = Theme.of(context).colorScheme;
    final changed = _changed.contains(key);

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  FieldView.niceLabel(key, param.label),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              if (changed) Text('Changed', style: TextStyle(fontSize: 12, color: scheme.primary)),
            ],
          ),
          const SizedBox(height: 8),
          _input(key, param),
          if (param.lastModified != null) ...[
            const SizedBox(height: 6),
            Text('Last changed ${_ago(param.lastModified!)}', style: Theme.of(context).textTheme.bodySmall),
          ],
        ],
      ),
    );
  }

  Widget _input(String key, DeviceConfigParameter param) {
    switch (param.type) {
      case 'boolean':
        return Card(
          child: SwitchListTile(
            value: param.boolValue,
            onChanged: (v) => _update(key, v),
            title: Text(param.boolValue ? 'On' : 'Off'),
          ),
        );

      case 'number':
        return TextFormField(
          initialValue: _numberText(param.numberValue),
          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          validator: (v) {
            if (v == null || v.trim().isEmpty) return 'Enter a value';
            if (double.tryParse(v.trim()) == null) return 'Enter a number';
            return null;
          },
          onChanged: (v) {
            final n = double.tryParse(v.trim());
            if (n != null) _update(key, n);
          },
        );

      case 'dropdown':
        final options = param.options ?? const <String>[];
        if (options.isEmpty) {
          return Text('No options available', style: TextStyle(color: Theme.of(context).colorScheme.error));
        }
        final current = options.contains(param.stringValue) ? param.stringValue : null;
        if (options.length <= 4) {
          return SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              segments: options.map((o) => ButtonSegment(value: o, label: Text(o))).toList(),
              selected: current == null ? <String>{} : {current},
              emptySelectionAllowed: true,
              showSelectedIcon: false,
              onSelectionChanged: (s) {
                if (s.isNotEmpty) _update(key, s.first);
              },
            ),
          );
        }
        return DropdownButtonFormField<String>(
          initialValue: current,
          items: options.map((o) => DropdownMenuItem(value: o, child: Text(o))).toList(),
          onChanged: (v) {
            if (v != null) _update(key, v);
          },
        );

      case 'string':
      default:
        return TextFormField(
          initialValue: param.stringValue,
          validator: (v) => (v == null || v.isEmpty) ? 'Enter a value' : null,
          onChanged: (v) => _update(key, v),
        );
    }
  }

  String _numberText(double n) => n == n.roundToDouble() ? n.toInt().toString() : n.toString();

  String _ago(int timestamp) {
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
    final diff = DateTime.now().difference(date);
    if (diff.inSeconds < 60) return '${diff.inSeconds}s ago';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return 'on ${date.day}/${date.month}/${date.year}';
  }
}
