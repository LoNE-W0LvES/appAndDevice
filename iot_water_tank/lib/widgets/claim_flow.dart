import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../providers/device_provider.dart';
import '../services/app_code_service.dart';
import '../services/device_service.dart';
import '../utils/api_exception.dart';
import 'ui.dart';

/// Result of asking to add a scanned device to the account
enum ClaimOutcome { added, justView, failed }

bool signedIn(BuildContext context) {
  final auth = context.read<AuthProvider>();
  return auth.isAuthenticated && !auth.offlineMode;
}

/// Signed in + scanned a QR: ask "Add to my devices?" and claim it.
Future<ClaimOutcome> offerToClaim(BuildContext context, String code) async {
  // Name for the question; if the code is bad, let the view screen explain
  String name = 'This device';
  try {
    name = (await AppCodeService().getDevice(code)).name;
  } on ApiException {
    return ClaimOutcome.justView;
  }
  if (!context.mounted) return ClaimOutcome.justView;

  final add = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Add to my devices?'),
      content: Text('$name will show in your device list on any phone where you sign in.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Just view')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
      ],
    ),
  );
  if (add != true || !context.mounted) return ClaimOutcome.justView;

  try {
    final message = await DeviceService().claimByAppCode(code);
    await AppCodeService().removeCode(code); // now in the account
    if (!context.mounted) return ClaimOutcome.added;
    toast(context, message);
    await context.read<DeviceProvider>().refreshDevices();
    return ClaimOutcome.added;
  } on ApiException catch (e) {
    if (!context.mounted) return ClaimOutcome.failed;
    final canView = e.statusCode != 404;
    final view = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Couldn't add it"),
        content: Text(e.message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('OK')),
          if (canView)
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('View on this phone')),
        ],
      ),
    );
    return view == true ? ClaimOutcome.justView : ClaimOutcome.failed;
  }
}

/// After sign-in: offer to add devices that were scanned without an account.
/// Asks once per code ("Not now" is remembered).
Future<void> offerScannedDevices(BuildContext context) async {
  if (!signedIn(context)) return;
  final service = AppCodeService();
  final offered = await service.offeredCodes();
  final pending = (await service.savedCodes()).where((c) => !offered.contains(c.code)).toList();
  if (pending.isEmpty || !context.mounted) return;

  final add = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Add scanned devices?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('You scanned these on this phone. Add them to your account?'),
          const SizedBox(height: 12),
          ...pending.map((c) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text('•  ${c.name}'),
              )),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(pending.length == 1 ? 'Add' : 'Add ${pending.length}'),
        ),
      ],
    ),
  );
  if (add != true) {
    await service.markOffered(pending.map((c) => c.code));
    return;
  }

  var added = 0;
  final problems = <String>[];
  for (final c in pending) {
    try {
      await DeviceService().claimByAppCode(c.code);
      await service.removeCode(c.code);
      added++;
    } on ApiException catch (e) {
      // No connection: ask again next time. Anything else: don't keep asking.
      if (e.statusCode != null && e.statusCode != 0) await service.markOffered([c.code]);
      problems.add('${c.name}: ${e.message}');
    }
  }
  if (!context.mounted) return;
  if (added > 0) await context.read<DeviceProvider>().refreshDevices();
  if (!context.mounted) return;
  if (problems.isEmpty) {
    toast(context, added == 1 ? 'Device added' : '$added devices added');
  } else {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(added > 0 ? '$added added, ${problems.length} not added' : 'Not added'),
        content: Text(problems.join('\n\n')),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
  }
}
