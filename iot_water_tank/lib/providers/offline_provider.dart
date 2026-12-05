import 'dart:async';
import 'package:flutter/material.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../services/offline_device_service.dart';

/// Connectivity state and the offline device service
class OfflineProvider extends ChangeNotifier {
  final OfflineDeviceService _offlineService = OfflineDeviceService();
  final Connectivity _connectivity = Connectivity();

  bool _isOnline = true;
  StreamSubscription<ConnectivityResult>? _connectivitySubscription;

  bool get isOnline => _isOnline;

  Future<void> initialize() async {
    await _offlineService.initialize();
    await _checkConnectivity();

    // Listen for connectivity changes
    _connectivitySubscription = _connectivity.onConnectivityChanged.listen((result) {
      _handleConnectivityChange(result);
    });
  }

  @override
  void dispose() {
    _connectivitySubscription?.cancel();
    super.dispose();
  }

  Future<void> _checkConnectivity() async {
    final result = await _connectivity.checkConnectivity();
    _isOnline = result == ConnectivityResult.wifi ||
                result == ConnectivityResult.mobile;
    notifyListeners();
  }

  void _handleConnectivityChange(ConnectivityResult result) {
    _isOnline = result == ConnectivityResult.wifi ||
                result == ConnectivityResult.mobile;

    notifyListeners();
  }

  /// Clear all offline data
  Future<void> clearOfflineData() async {
    await _offlineService.clearAllCache();
    notifyListeners();
  }

  OfflineDeviceService get service => _offlineService;
}
