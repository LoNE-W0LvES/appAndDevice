import 'package:dio/dio.dart';
import '../models/wifi_network.dart';
import '../utils/api_exception.dart';
import 'local_access_service.dart';

/// WiFi setup through the device's setup hotspot (http://192.168.4.1).
///
/// The phone must first join the device hotspot ("<prefix>-<chip id>").
/// Its password is the device's 12-character setup password (on the OLED
/// Network screen, the QR sticker, or the website).
///
/// New firmware (IoTMQTT): GET /status (open), then GET /pair for a token,
/// then GET /scanWifi (202 while scanning) and POST /save {ssid, password}.
/// Old firmware: /<deviceId>/status, /<deviceId>/scanWifi, /<deviceId>/save.
///
/// Only the WiFi name and password are sent. Never the server login.
class WiFiSetupService {
  static const String apHost = '192.168.4.1';
  static const Duration _scanTimeout = Duration(seconds: 40);

  final LocalAccessService _local = LocalAccessService();
  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 8),
    validateStatus: (status) => status != null && status < 500,
  ));

  /// True when the device answered the new /status format
  bool _newFirmware = false;

  /// Device ID reported by the device (may be empty before USB setup)
  String _deviceId = '';

  /// Check the device on its hotspot. [expectedDeviceId] is the device the
  /// user picked in the app (null when unknown).
  Future<DeviceStatusResponse> checkDeviceStatus(String? expectedDeviceId) async {
    try {
      var response = await _dio.get('http://$apHost/status');
      if (response.statusCode == 404 && expectedDeviceId != null) {
        response = await _dio.get('http://$apHost/$expectedDeviceId/status');
      }
      if (response.statusCode != 200 || response.data is! Map) {
        throw ApiException(message: 'Device did not answer. Are you connected to its setup hotspot?');
      }

      final status = DeviceStatusResponse.fromJson(Map<String, dynamic>.from(response.data as Map));
      _newFirmware = status.isNewFirmware;
      _deviceId = status.deviceId.isNotEmpty ? status.deviceId : (expectedDeviceId ?? '');

      if (expectedDeviceId != null && status.deviceId.isNotEmpty && status.deviceId != expectedDeviceId) {
        throw ApiException(
          message: 'This hotspot belongs to another device (${status.name ?? status.deviceId}). '
              'Join the hotspot of the device you are setting up.',
        );
      }

      // New firmware: get the local token while the pairing window is open
      if (_newFirmware) {
        await _local.pair(apHost, deviceId: _deviceId);
      }
      return status;
    } on DioException catch (e) {
      throw _handleDioException(e);
    }
  }

  /// Scan for WiFi networks (new firmware answers 202 while scanning)
  Future<WiFiScanResponse> scanWiFiNetworks() async {
    final deadline = DateTime.now().add(_scanTimeout);
    try {
      while (true) {
        final response = await _local.request(
          apHost,
          _deviceId,
          'GET',
          'scanWifi',
          bare: _newFirmware,
          receiveTimeout: _scanTimeout,
        );
        if (response.statusCode == 200 && response.data is Map) {
          return WiFiScanResponse.fromJson(Map<String, dynamic>.from(response.data as Map));
        }
        if (response.statusCode != 202) {
          throw ApiException(message: 'WiFi scan failed (${response.statusCode})', statusCode: response.statusCode);
        }
        if (DateTime.now().isAfter(deadline)) {
          throw ApiException(message: 'WiFi scan is taking too long. Try again.');
        }
        await Future.delayed(const Duration(seconds: 2));
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    }
  }

  /// Save WiFi to the device. It restarts and joins the network.
  Future<WiFiSetupResponse> saveWiFiCredentials({
    required String ssid,
    required String password,
  }) async {
    try {
      final response = await _local.request(
        apHost,
        _deviceId,
        'POST',
        'save',
        bare: _newFirmware,
        data: {'ssid': ssid, 'password': password},
      );
      if (response.statusCode == 200) {
        final data = response.data;
        if (data is Map) {
          final parsed = WiFiSetupResponse.fromJson(Map<String, dynamic>.from(data));
          // Some firmware answers {ok:true} or {} instead of {success:true}
          if (parsed.success || !data.containsKey('success')) {
            return const WiFiSetupResponse(success: true, message: 'Saved. The device is restarting.');
          }
          return parsed;
        }
        return const WiFiSetupResponse(success: true, message: 'Saved. The device is restarting.');
      }
      final data = response.data;
      throw ApiException(
        message: data is Map ? (data['message'] ?? data['error'] ?? 'Save failed').toString() : 'Save failed',
        statusCode: response.statusCode,
      );
    } on DioException catch (e) {
      // The device may restart before answering: treat a dropped connection as saved
      if (e.type == DioExceptionType.receiveTimeout || e.type == DioExceptionType.connectionError) {
        return const WiFiSetupResponse(success: true, message: 'Sent. The device is restarting.');
      }
      throw _handleDioException(e);
    }
  }

  ApiException _handleDioException(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return ApiException(
          message: 'Connection timeout. Check that the phone is connected to the device setup hotspot.',
          statusCode: 408,
        );
      case DioExceptionType.connectionError:
        return ApiException(
          message: 'Cannot reach the device. Connect the phone to the device setup hotspot '
              '(its name starts with the device type, e.g. "watertank-…").',
          statusCode: 0,
        );
      default:
        return ApiException(message: 'Could not talk to the device', statusCode: 0);
    }
  }

  void dispose() {
    _dio.close();
  }
}
