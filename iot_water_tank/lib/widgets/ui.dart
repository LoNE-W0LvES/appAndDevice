import 'package:flutter/material.dart';
import '../models/device.dart';
import '../theme/app_themes.dart';

/// Small shared building blocks so every screen looks the same.

/// A titled group of rows inside one bordered card, rows split by dividers.
class Group extends StatelessWidget {
  final String? title;
  final List<Widget> children;

  const Group({super.key, this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(const Divider(indent: 16));
      rows.add(children[i]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) SectionLabel(title!),
        Card(clipBehavior: Clip.antiAlias, child: Column(children: rows)),
      ],
    );
  }
}

/// Small muted label above a group
class SectionLabel extends StatelessWidget {
  final String text;
  const SectionLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

enum NoticeTone { info, warn, error }

/// Inline message box (errors, pending states, hints)
class Notice extends StatelessWidget {
  final String text;
  final NoticeTone tone;
  final Widget? action;

  const Notice(this.text, {super.key, this.tone = NoticeTone.info, this.action});

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      NoticeTone.info => Theme.of(context).colorScheme.primary,
      NoticeTone.warn => AppThemes.warn,
      NoticeTone.error => AppThemes.bad,
    };
    final icon = switch (tone) {
      NoticeTone.info => Icons.info_outline,
      NoticeTone.warn => Icons.schedule,
      NoticeTone.error => Icons.error_outline,
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppThemes.radius),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 14, height: 1.35))),
          if (action != null) action!,
        ],
      ),
    );
  }
}

/// Coloured status dot
class StatusDot extends StatelessWidget {
  final Color color;
  final double size;
  const StatusDot(this.color, {super.key, this.size = 8});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// Status colour for a device: online, seen in the last 10 min, offline, never
Color deviceStatusColor(Device device) {
  switch (device.getStatusColor()) {
    case 'green':
      return AppThemes.good;
    case 'yellow':
      return AppThemes.warn;
    case 'red':
      return AppThemes.bad;
    default:
      return AppThemes.idle;
  }
}

/// Centered icon, title, message and optional button
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: muted),
            const SizedBox(height: 16),
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(message!, style: TextStyle(color: muted), textAlign: TextAlign.center),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}

/// Centered spinner with an optional line of text
class Loading extends StatelessWidget {
  final String? message;
  const Loading({super.key, this.message});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
          if (message != null) ...[
            const SizedBox(height: 16),
            Text(message!, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
        ],
      ),
    );
  }
}

/// Small spinner for buttons and rows
class Spinner extends StatelessWidget {
  final double size;
  final Color? color;
  const Spinner({super.key, this.size = 18, this.color});

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: size, height: size, child: CircularProgressIndicator(strokeWidth: 2, color: color));
}

/// Show a short message at the bottom of the screen
void toast(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: error ? AppThemes.bad : null,
    ));
}

/// Yes/no dialog. [danger] paints the confirm button red.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool danger = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: danger ? FilledButton.styleFrom(backgroundColor: AppThemes.bad, foregroundColor: Colors.white) : null,
          child: Text(action),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Password field with a show/hide toggle
class PasswordField extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final FormFieldValidator<String>? validator;

  const PasswordField({
    super.key,
    required this.controller,
    this.label = 'Password',
    this.textInputAction,
    this.onSubmitted,
    this.onChanged,
    this.validator,
  });

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: widget.controller,
      obscureText: _hidden,
      textInputAction: widget.textInputAction,
      onFieldSubmitted: widget.onSubmitted,
      onChanged: widget.onChanged,
      validator: widget.validator,
      decoration: InputDecoration(
        labelText: widget.label,
        suffixIcon: IconButton(
          icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
          tooltip: _hidden ? 'Show' : 'Hide',
          onPressed: () => setState(() => _hidden = !_hidden),
        ),
      ),
    );
  }
}
