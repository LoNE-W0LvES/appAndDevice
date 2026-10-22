import 'package:flutter/material.dart';

/// One field as the UI shows it, built from whatever keys the device's
/// project defines (labels, units, types and options come from the data).
class FieldView {
  final String key;
  final String label;
  final String type; // boolean | number | dropdown | string
  final dynamic value;
  final String? unit;
  final List<String>? options;

  const FieldView({
    required this.key,
    required this.label,
    required this.type,
    required this.value,
    this.unit,
    this.options,
  });

  /// "pumpSwitch" -> "Pump Switch", "tank_height" -> "Tank Height"
  static String labelFromKey(String key) {
    final spaced = key
        .replaceAll('_', ' ')
        .replaceAllMapped(RegExp(r'(?<=[a-z0-9])([A-Z])'), (m) => ' ${m[1]}')
        .trim();
    if (spaced.isEmpty) return key;
    return spaced
        .split(RegExp(r'\s+'))
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  static String niceLabel(String key, String? label) =>
      (label == null || label.isEmpty || label == key) ? labelFromKey(key) : label;

  String get displayValue {
    String text;
    if (value is bool) {
      text = value as bool ? 'ON' : 'OFF';
    } else if (value is num) {
      final n = value as num;
      text = n == n.roundToDouble() ? n.toInt().toString() : n.toStringAsFixed(1);
    } else {
      text = value?.toString() ?? '-';
    }
    return unit != null && unit!.isNotEmpty ? '$text $unit' : text;
  }

  bool get boolValue => value is bool ? value as bool : (value is num ? value != 0 : value == 'true');
}

/// Grid of read-only telemetry values
class TelemetryGrid extends StatelessWidget {
  final List<FieldView> fields;

  const TelemetryGrid({super.key, required this.fields});

  @override
  Widget build(BuildContext context) {
    if (fields.isEmpty) return const SizedBox.shrink();
    final colorScheme = Theme.of(context).colorScheme;

    return LayoutBuilder(builder: (context, constraints) {
      final width = (constraints.maxWidth - 12) / 2;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: fields.map((f) {
          return SizedBox(
            width: width,
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withOpacity(0.7),
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      f.displayValue,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      );
    });
  }
}

/// One control, drawn by type. [onChanged] null = read only.
class ControlTile extends StatelessWidget {
  final FieldView field;
  final bool busy;
  final ValueChanged<dynamic>? onChanged;

  const ControlTile({super.key, required this.field, this.busy = false, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null && !busy;
    final type = field.options != null && field.options!.isNotEmpty ? 'dropdown' : field.type;

    Widget trailing;
    switch (type) {
      case 'boolean':
        trailing = Switch(
          value: field.boolValue,
          onChanged: enabled ? (v) => onChanged!(v) : null,
        );
        break;
      case 'dropdown':
        final options = field.options ?? const <String>[];
        final current = options.contains(field.value?.toString()) ? field.value.toString() : null;
        trailing = DropdownButton<String>(
          value: current,
          hint: Text(field.value?.toString() ?? '-'),
          items: options.map((o) => DropdownMenuItem(value: o, child: Text(o))).toList(),
          onChanged: enabled ? (v) => v == null ? null : onChanged!(v) : null,
        );
        break;
      default:
        trailing = TextButton(
          onPressed: enabled ? () => _editValue(context, type) : null,
          child: Text(field.displayValue),
        );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        title: Text(field.label),
        trailing: busy
            ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
            : trailing,
      ),
    );
  }

  Future<void> _editValue(BuildContext context, String type) async {
    final controller = TextEditingController(text: field.value?.toString() ?? '');
    final isNumber = type == 'number';
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(field.label),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: isNumber ? const TextInputType.numberWithOptions(decimal: true, signed: true) : TextInputType.text,
          decoration: InputDecoration(suffixText: field.unit),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Set')),
        ],
      ),
    );
    if (result == null) return;
    if (isNumber) {
      final n = num.tryParse(result.trim());
      if (n == null) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a number')));
        }
        return;
      }
      onChanged!(n);
    } else {
      onChanged!(result);
    }
  }
}

/// Section title
class SectionTitle extends StatelessWidget {
  final String text;
  const SectionTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Text(
        text.toUpperCase(),
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.8,
            ),
      ),
    );
  }
}
