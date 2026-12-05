import 'package:flutter/material.dart';
import '../config/build_config.dart';
import '../services/update_service.dart';
import '../utils/open_link.dart';

/// Wraps the app: checks for a newer build once at start (online only).
/// Below the minimum version: a blocking "Update required" page.
/// Newer build available: a banner on top that can be dismissed.
class UpdateGate extends StatefulWidget {
  final Widget child;
  final Future<UpdateInfo?> Function() check;

  const UpdateGate({super.key, required this.child, this.check = UpdateService.check});

  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> {
  UpdateInfo? _info;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    widget.check().then((info) {
      if (mounted && info != null) setState(() => _info = info);
    });
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final code = BuildConfig.current.versionCode;
    if (info == null) return widget.child;
    if (info.requiredFor(code)) return _Required(info: info);
    if (_dismissed || !info.newerThan(code)) return widget.child;

    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Material(
          color: scheme.primaryContainer,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
              child: Row(children: [
                Icon(Icons.system_update_outlined, size: 20, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    info.latestVersionName != null
                        ? 'Version ${info.latestVersionName} is available.'
                        : 'A new version is available.',
                  ),
                ),
                if (info.downloadUrl != null)
                  TextButton(onPressed: () => openLink(context, info.downloadUrl!), child: const Text('Update')),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  tooltip: 'Not now',
                  onPressed: () => setState(() => _dismissed = true),
                ),
              ]),
            ),
          ),
        ),
        Expanded(
          // The app below no longer needs the status bar inset
          child: MediaQuery.removePadding(context: context, removeTop: true, child: widget.child),
        ),
      ],
    );
  }
}

class _Required extends StatelessWidget {
  final UpdateInfo info;
  const _Required({required this.info});

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Icon(Icons.system_update_outlined, size: 48, color: Theme.of(context).colorScheme.primary),
                const SizedBox(height: 16),
                Text('Update required',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Text(
                  'This version of ${BuildConfig.current.name} is no longer supported. Install the new version to continue.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted),
                ),
                if (info.releaseNotes != null) ...[
                  const SizedBox(height: 16),
                  Text(info.releaseNotes!, style: TextStyle(color: muted, fontSize: 13)),
                ],
                const SizedBox(height: 24),
                if (info.downloadUrl != null)
                  FilledButton.icon(
                    onPressed: () => openLink(context, info.downloadUrl!),
                    icon: const Icon(Icons.download),
                    label: const Text('Download update'),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
