import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../widgets/ui.dart';

/// Open a web link in the phone's browser; a toast when that fails
Future<void> openLink(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  var ok = false;
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }
  if (!ok && context.mounted) toast(context, 'Could not open the link', error: true);
}
