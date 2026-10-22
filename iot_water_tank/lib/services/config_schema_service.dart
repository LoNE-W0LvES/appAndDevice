import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/device_config_parameter.dart';
import '../config/app_config.dart';

/// Service for persisting device config schemas locally
///
/// The server may send minimal config (just values), but the UI needs
/// full schema (key, label, type, options, etc.).
///
/// This service:
/// 1. Stores full config schema when received from server
/// 2. Merges value-only updates with stored schema
/// 3. Returns complete config for UI display
class ConfigSchemaService {
  static final ConfigSchemaService _instance = ConfigSchemaService._internal();
  factory ConfigSchemaService() => _instance;
  ConfigSchemaService._internal();

  // In-memory cache
  final Map<String, Map<String, DeviceConfigParameter>> _schemaCache = {};

  /// Save full config schema for a device
  Future<void> saveSchema(String deviceId, Map<String, DeviceConfigParameter> config) async {
    // Only save if config has full schema (not just values)
    final hasFullSchema = config.values.any((param) =>
        param.label != null && param.label!.isNotEmpty);

    if (!hasFullSchema) return;

    // Save to memory cache
    _schemaCache[deviceId] = config;

    // Save to persistent storage
    final prefs = await SharedPreferences.getInstance();
    final key = 'config_schema_$deviceId';

    final schemaJson = config.map((k, v) => MapEntry(k, v.toJson()));
    await prefs.setString(key, jsonEncode(schemaJson));

    AppConfig.configLog('Saved config schema for $deviceId');
  }

  /// Load config schema from storage
  Future<Map<String, DeviceConfigParameter>?> loadSchema(String deviceId) async {
    // Check memory cache first
    if (_schemaCache.containsKey(deviceId)) {
      return _schemaCache[deviceId];
    }

    // Load from persistent storage
    final prefs = await SharedPreferences.getInstance();
    final key = 'config_schema_$deviceId';
    final jsonString = prefs.getString(key);

    if (jsonString == null) return null;

    try {
      final json = jsonDecode(jsonString) as Map<String, dynamic>;
      final schema = <String, DeviceConfigParameter>{};

      json.forEach((k, v) {
        if (v is Map<String, dynamic>) {
          schema[k] = DeviceConfigParameter.fromJson(k, v);
        }
      });

      // Cache in memory
      _schemaCache[deviceId] = schema;
      return schema;
    } catch (e) {
      AppConfig.errorLog('Error loading config schema', error: e);
      return null;
    }
  }

  /// Merge value-only config with stored schema
  ///
  /// If server sends: { "upperThreshold": { "value": 85 } }
  /// And we have schema: { "upperThreshold": { "key": "upperThreshold", "label": "Upper Threshold", "type": "number", "value": 0 } }
  /// Result: { "upperThreshold": { "key": "upperThreshold", "label": "Upper Threshold", "type": "number", "value": 85 } }
  Future<Map<String, DeviceConfigParameter>> mergeWithSchema(
    String deviceId,
    Map<String, DeviceConfigParameter> valueOnlyConfig,
  ) async {
    final schema = await loadSchema(deviceId);

    if (schema == null) {
      // No schema stored, return value-only config as-is
      return valueOnlyConfig;
    }

    final merged = <String, DeviceConfigParameter>{};

    // Start with schema
    schema.forEach((key, schemaParam) {
      merged[key] = schemaParam;
    });

    // Update values from valueOnlyConfig
    valueOnlyConfig.forEach((key, valueParam) {
      if (merged.containsKey(key)) {
        // Update value in existing schema
        final existing = merged[key]!;
        merged[key] = DeviceConfigParameter(
          key: existing.key,
          label: existing.label,
          type: existing.type,
          value: valueParam.value, // Use new value
          options: existing.options,
          description: existing.description,
          isSystem: existing.isSystem,
          isHidden: existing.isHidden,
          lastModified: valueParam.lastModified ?? existing.lastModified,
        );
      } else {
        // New key not in schema, add as-is
        merged[key] = valueParam;
      }
    });

    return merged;
  }

  /// Check if config has full schema (not just values)
  bool hasFullSchema(Map<String, DeviceConfigParameter> config) {
    return config.values.any((param) =>
        param.label != null && param.label!.isNotEmpty);
  }

  /// Clear schema for a device
  Future<void> clearSchema(String deviceId) async {
    _schemaCache.remove(deviceId);

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('config_schema_$deviceId');
  }

  /// Clear all cached schemas
  Future<void> clearAll() async {
    _schemaCache.clear();

    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getKeys().where((k) => k.startsWith('config_schema_'));
    for (final key in keys) {
      await prefs.remove(key);
    }
  }
}
