import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../config/app_config.dart';
import '../utils/api_exception.dart';
import 'api_client.dart';

/// Talks to a device's local REST API (http://<device>/<deviceId>/<route>)
/// and manages the per-device local token.
///
/// The local API needs "Authorization: Bearer <localToken>" except for
/// GET /, /status, /pair and OPTIONS. Older firmware ignores the header.
///
/// Where the token comes from, in order:
///   1. Secure storage on this phone (cached per deviceId)
///   2. Signed in: GET /api/devices/{id}/local-access -> {localToken, apPassword}
///      QR mode: GET /api/app/device returns localToken when canControl
///   3. Offline: GET http://<device>/pair -> {token} while the pairing window
///      is open (2 min after the setup-button hold, or in setup AP mode)
///
/// Never send the user's server password or cookies to a device.
class LocalAccessService {
  static final LocalAccessService _instance = LocalAccessService._internal();
  factory LocalAccessService() => _instance;
  LocalAccessService._internal();

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  final ApiClient _apiClient = ApiClient();

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 4),
    receiveTimeout: const Duration(seconds: 10),
    sendTimeout: const Duration(seconds: 10),
    validateStatus: (status) => status != null && status < 500,
  ));

  final Map<String, String> _tokens = {};
  final Map<String, String> _mongoIds = {};

  static String _tokenKey(String deviceId) => 'local_token_$deviceId';
  static String _apPassKey(String deviceId) => 'ap_password_$deviceId';

  /// Remember the server id of a device so its token can be fetched
  void registerDevice(String deviceId, String mongoId) {
    if (deviceId.isNotEmpty && mongoId.isNotEmpty && mongoId != deviceId) {
      _mongoIds[deviceId] = mongoId;
    }
  }

  /// Store a token received elsewhere (QR mode)
  Future<void> saveToken(String deviceId, String token) async {
    _tokens[deviceId] = token;
    await _storage.write(key: _tokenKey(deviceId), value: token);
  }

  /// Saved setup-hotspot password for a device, if known
  Future<String?> getApPassword(String deviceId) async {
    return _storage.read(key: _apPassKey(deviceId));
  }

  Future<String?> _cachedToken(String deviceId) async {
    final mem = _tokens[deviceId];
    if (mem != null) return mem;
    final stored = await _storage.read(key: _tokenKey(deviceId));
    if (stored != null) _tokens[deviceId] = stored;
    return stored;
  }

  /// Get the token and hotspot password from the server (signed in).
  /// Call before the phone joins the device hotspot (no internet there).
  Future<bool> fetchFromServer(String deviceId) async {
    return await _fromServer(deviceId) != null;
  }

  Future<String?> _fromServer(String deviceId) async {
    final mongoId = _mongoIds[deviceId];
    if (mongoId != null) {
      try {
        final response = await _apiClient.get(AppConfig.localAccessEndpoint(mongoId));
        final data = response.data;
        if (data is Map && data['localToken'] is String) {
          await saveToken(deviceId, data['localToken'] as String);
          if (data['apPassword'] is String) {
            await _storage.write(key: _apPassKey(deviceId), value: data['apPassword'] as String);
          }
          return data['localToken'] as String;
        }
      } catch (_) {
        // No network, not signed in, 403, or 409 (device has no key yet)
      }
    }
    return null;
  }

  /// Fetch a fresh token: server first, then the device's /pair window
  Future<String?> _refreshToken(String deviceId, String host) async {
    final fromServer = await _fromServer(deviceId);
    if (fromServer != null) return fromServer;

    try {
      final response = await _dio.get('http://$host/pair');
      final data = response.data;
      if (response.statusCode == 200 && data is Map && data['token'] is String) {
        await saveToken(deviceId, data['token'] as String);
        return data['token'] as String;
      }
    } catch (_) {
      // Pairing window closed or device unreachable
    }
    return null;
  }

  /// Make a local request to http://<host>/<deviceId>/<route>.
  /// [bare] = call /<route> instead (setup AP mode, or a device without an
  /// ID yet). The token is looked up by [deviceId], or by host when the
  /// device has no ID. Retries once with a fresh token on 401.
  Future<Response> request(
    String host,
    String? deviceId,
    String method,
    String route, {
    dynamic data,
    Duration? receiveTimeout,
    bool bare = false,
  }) async {
    final hasId = deviceId != null && deviceId.isNotEmpty;
    final path = (bare || !hasId) ? '/$route' : '/$deviceId/$route';
    final url = 'http://$host$path';
    final tokenId = hasId ? deviceId : 'host_$host';

    Future<Response> send(String? token) {
      return _dio.request(
        url,
        data: data,
        options: Options(
          method: method,
          receiveTimeout: receiveTimeout,
          headers: {
            if (token != null) 'Authorization': 'Bearer $token',
            if (data != null) 'Content-Type': 'application/json',
          },
        ),
      );
    }

    AppConfig.offlineLog('[LOCAL] >> $method $path');
    String? token = await _cachedToken(tokenId);
    var response = await send(token);

    if (response.statusCode == 401) {
      token = await _refreshToken(tokenId, host);
      if (token != null) response = await send(token);
    }
    AppConfig.offlineLog('[LOCAL] << ${response.statusCode} $path');

    if (response.statusCode == 401) {
      throw ApiException(
        message: 'This device needs pairing. Sign in, or hold the setup button on the device (OK for 3 s on the Network screen, or the pump button for 5 s) and try again.',
        statusCode: 401,
      );
    }
    if (response.statusCode == 429) {
      throw ApiException(message: 'Device is blocking requests for a minute. Try again shortly.', statusCode: 429);
    }
    return response;
  }

  final Map<String, DateTime> _timeSentAt = {};

  /// Send the phone's clock to the device (it has no battery clock; without
  /// a valid time it pauses schedules). Done whenever the app reaches the
  /// device locally, at most every 10 minutes unless [force].
  /// The device ignores it if it synced from the internet in the last 6 h.
  /// Returns the device's answer ({success, clockSet, note?, source}) or null.
  Future<Map<String, dynamic>?> syncTime(String host, String? deviceId, {bool force = false}) async {
    final key = deviceId ?? 'host_$host';
    final last = _timeSentAt[key];
    if (!force && last != null && DateTime.now().difference(last) < const Duration(minutes: 10)) return null;
    _timeSentAt[key] = DateTime.now();
    try {
      final now = DateTime.now();
      final r = await request(host, deviceId, 'POST', 'time', data: {
        'epochMs': now.millisecondsSinceEpoch,
        'utcOffsetMin': now.timeZoneOffset.inMinutes,
      });
      if (r.data is Map) return Map<String, dynamic>.from(r.data as Map);
    } catch (e) {
      // Older firmware has no /time; never block the caller
      AppConfig.offlineLog('[LOCAL] time sync failed: $e');
    }
    return null;
  }

  /// Get a token from the device's pairing window (setup flow).
  /// Returns false when pairing is closed.
  Future<bool> pair(String host, {String? deviceId}) async {
    final tokenId = (deviceId != null && deviceId.isNotEmpty) ? deviceId : 'host_$host';
    try {
      final response = await _dio.get('http://$host/pair');
      final data = response.data;
      if (response.statusCode == 200 && data is Map && data['token'] is String) {
        await saveToken(tokenId, data['token'] as String);
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Delete all saved tokens and hotspot passwords (on sign out)
  Future<void> clearAll() async {
    _tokens.clear();
    final all = await _storage.readAll();
    for (final key in all.keys) {
      if (key.startsWith('local_token_') || key.startsWith('ap_password_')) {
        await _storage.delete(key: key);
      }
    }
  }
}
