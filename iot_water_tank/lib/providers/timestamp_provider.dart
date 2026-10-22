import 'package:flutter/foundation.dart';
import '../services/timestamp_service.dart';

/// Simplified Timestamp Provider
/// Device uses NTP for time sync, so this just provides phone's system time
class TimestampProvider with ChangeNotifier {
  final TimestampService _timestampService = TimestampService();

  /// Get current timestamp - just use phone time
  Future<int> getCurrentTimestamp(String deviceId, {String? localIp}) async {
    return await _timestampService.getCurrentTimestamp(deviceId, localIp: localIp);
  }

  /// Sync is no longer needed - device handles NTP sync
  /// This method exists for backward compatibility but does nothing
  Future<bool> syncDevice(String deviceId, {String? localIp}) async {
    return true; // Always "succeed" since no sync needed
  }

  /// Sync not needed - always returns false
  bool needsSync() => false;
}
