import 'package:dio/dio.dart';
import '../config/build_config.dart';

/// What the website says about newer builds of this app
class UpdateInfo {
  final int latestVersionCode;
  final String? latestVersionName;
  final int minVersionCode;
  final String? releaseNotes;
  final String? downloadUrl;

  const UpdateInfo({
    required this.latestVersionCode,
    this.latestVersionName,
    this.minVersionCode = 0,
    this.releaseNotes,
    this.downloadUrl,
  });

  factory UpdateInfo.fromJson(Map json) {
    int n(dynamic v) => v is num ? v.toInt() : 0;
    String? s(dynamic v) => v is String && v.isNotEmpty ? v : null;
    return UpdateInfo(
      latestVersionCode: n(json['latestVersionCode']),
      latestVersionName: s(json['latestVersionName']),
      minVersionCode: n(json['minVersionCode']),
      releaseNotes: s(json['releaseNotes']),
      downloadUrl: s(json['downloadUrl']),
    );
  }

  /// This build is below the minimum: it must be updated
  bool requiredFor(int versionCode) => versionCode < minVersionCode;

  /// A newer build exists
  bool newerThan(int versionCode) => versionCode < latestVersionCode;
}

/// GET updates.checkUrl once per start. No auth. Offline or any error:
/// null, silently.
class UpdateService {
  static Future<UpdateInfo?> check({Dio? dio}) async {
    final url = BuildConfig.current.updateCheckUrl;
    if (url == null || !url.startsWith('https://')) return null;
    final client = dio ??
        Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
          headers: {'Accept': 'application/json'},
        ));
    try {
      final r = await client.get(url);
      return r.data is Map ? UpdateInfo.fromJson(r.data as Map) : null;
    } catch (_) {
      return null;
    }
  }
}
