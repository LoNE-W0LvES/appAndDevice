/// Simplified Timestamp Service
/// Device uses NTP for time sync, so app just uses phone's system time
/// Phone time is also synced via cellular/WiFi NTP
class TimestampService {
  /// Get current timestamp - just use phone's system time
  /// Device handles its own NTP sync
  Future<int> getCurrentTimestamp(String deviceId, {String? localIp}) async {
    return DateTime.now().millisecondsSinceEpoch;
  }
}
