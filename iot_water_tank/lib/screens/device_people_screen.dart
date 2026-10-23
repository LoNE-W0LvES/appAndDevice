import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/device.dart';
import '../providers/device_provider.dart';
import '../services/device_service.dart';
import '../theme/app_themes.dart';
import '../utils/api_exception.dart';
import '../widgets/ui.dart';

/// Who has this device: the owner and the people it is shared with.
/// Anyone with access can remove a member (or leave); the owner stays.
class DevicePeopleScreen extends StatefulWidget {
  final Device device;

  const DevicePeopleScreen({super.key, required this.device});

  @override
  State<DevicePeopleScreen> createState() => _DevicePeopleScreenState();
}

class _DevicePeopleScreenState extends State<DevicePeopleScreen> {
  final _service = DeviceService();
  DeviceMembers? _people;
  String? _error;
  String? _busyId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final people = await _service.getMembers(widget.device.id);
      if (mounted) {
        setState(() {
          _people = people;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _remove(DevicePerson person) async {
    final ok = await confirm(
      context,
      title: person.you ? 'Leave ${widget.device.name}?' : 'Remove ${person.name}?',
      message: person.you
          ? 'It will be removed from your devices. Scan its QR code to add it again.'
          : '${person.name} will lose access to ${widget.device.name}.',
      action: person.you ? 'Leave' : 'Remove',
      danger: true,
    );
    if (!ok || !mounted) return;

    setState(() => _busyId = person.id);
    try {
      final people = await _service.removeMember(widget.device.id, person.id);
      if (!mounted) return;
      final devices = context.read<DeviceProvider>();
      if (person.you) {
        toast(context, 'Removed from your devices');
        await devices.refreshDevices();
        if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
        return;
      }
      setState(() {
        _people = people;
        _busyId = null;
      });
      toast(context, '${person.name} removed');
      devices.refreshDevices(silent: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busyId = null);
      toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final people = _people;
    return Scaffold(
      appBar: AppBar(title: const Text('People')),
      body: () {
        if (_error != null && people == null) {
          return EmptyState(
            icon: Icons.error_outline,
            title: 'Could not load people',
            message: _error,
            action: FilledButton(onPressed: _load, child: const Text('Try again')),
          );
        }
        if (people == null) return const Loading();
        return RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              Text(
                'Anyone who scans the device QR code while signed in is added here. '
                'Everyone can use and set up the device. Only the owner cannot be removed.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (people.owner != null) Group(title: 'Owner', children: [_tile(people.owner!, owner: true)]),
              Group(
                title: people.members.isEmpty ? 'Shared with' : 'Shared with (${people.members.length})',
                children: people.members.isEmpty
                    ? [const ListTile(title: Text('Nobody yet'))]
                    : people.members.map((p) => _tile(p)).toList(),
              ),
            ],
          ),
        );
      }(),
    );
  }

  Widget _tile(DevicePerson person, {bool owner = false}) {
    final initial = person.name.isNotEmpty ? person.name[0].toUpperCase() : '?';
    return ListTile(
      leading: CircleAvatar(radius: 16, child: Text(initial, style: const TextStyle(fontSize: 14))),
      title: Text(person.you ? '${person.name} (you)' : person.name),
      subtitle: person.email != null && person.email != person.name ? Text(person.email!) : null,
      trailing: owner
          ? null
          : _busyId == person.id
              ? const Spinner(color: AppThemes.bad)
              : TextButton(
                  onPressed: _busyId == null ? () => _remove(person) : null,
                  style: TextButton.styleFrom(foregroundColor: AppThemes.bad),
                  child: Text(person.you ? 'Leave' : 'Remove'),
                ),
    );
  }
}
