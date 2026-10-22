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


/// Two-column grid of read-only values
class TelemetryGrid extends StatelessWidget {
  final List<FieldView> fields;

  const TelemetryGrid({super.key, required this.fields});

  @override
  Widget build(BuildContext context) {
    if (fields.isEmpty) return const SizedBox.shrink();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return LayoutBuilder(builder: (context, constraints) {
      final width = (constraints.maxWidth - 10) / 2;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: fields.map((f) {
          return SizedBox(
            width: width,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(f.label,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: muted)),
                    const SizedBox(height: 4),
                    Text(
                      f.displayValue,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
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

/// One control row, drawn by type. [onChanged] null = read only.
/// Put several inside a Group.
class ControlRow extends StatelessWidget {
  final FieldView field;
  final bool busy;
  final ValueChanged<dynamic>? onChanged;

  const ControlRow({super.key, required this.field, this.busy = false, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null && !busy;
    final type = field.options != null && field.options!.isNotEmpty ? 'dropdown' : field.type;

    Widget trailing;
    VoidCallback? onTap;
    switch (type) {
      case 'boolean':
        trailing = Switch(value: field.boolValue, onChanged: enabled ? (v) => onChanged!(v) : null);
        if (enabled) onTap = () => onChanged!(!field.boolValue);
        break;
      case 'dropdown':
        final options = field.options ?? const <String>[];
        final current = options.contains(field.value?.toString()) ? field.value.toString() : null;
        trailing = DropdownButton<String>(
          value: current,
          hint: Text(field.value?.toString() ?? '-'),
          underline: const SizedBox.shrink(),
          borderRadius: BorderRadius.circular(12),
          items: options.map((o) => DropdownMenuItem(value: o, child: Text(o))).toList(),
          onChanged: enabled ? (v) => v == null ? null : onChanged!(v) : null,
        );
        break;
      default:
        trailing = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(field.displayValue, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            if (enabled) ...[
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ],
          ],
        );
        if (enabled) onTap = () => _editValue(context, type);
    }

    return ListTile(
      title: Text(field.label),
      onTap: onTap,
      trailing: busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : trailing,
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
          keyboardType:
              isNumber ? const TextInputType.numberWithOptions(decimal: true, signed: true) : TextInputType.text,
          decoration: InputDecoration(suffixText: field.unit),
          onSubmitted: (v) => Navigator.pop(ctx, v),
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
