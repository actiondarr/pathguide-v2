import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'route_package.dart';

enum _Check { pending, ready, blocked }

/// All shipped recording entries are native iOS. Host fixtures may inject the
/// same check or exercise the recorder without an iOS Keychain.
mixin RecordingStorageCheck<T extends StatefulWidget> on State<T> {
  Future<void> Function()? get injectedStorageCheck;
  Future<void> checkDeviceRecordingStorage();
  void recordingStorageReady();
  String storageText(String zh, String en);
  String? recordingStorageReason(Object error) => null;
  String? _specificReason;

  bool get _needsCheck => Platform.isIOS || injectedStorageCheck != null;
  _Check _check = _Check.pending;
  RouteProblem? _problem;
  bool _checking = false;
  bool get canRecord => !_needsCheck || _check == _Check.ready;

  void beginStorageCheck() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_runCheck());
    });
  }

  Future<void> _runCheck() async {
    if (_checking || !mounted) return;
    _checking = true;
    if (_needsCheck) {
      setState(() => _check = _Check.pending);
      try {
        await (injectedStorageCheck ?? checkDeviceRecordingStorage)();
      } catch (e) {
        if (mounted) {
          setState(() {
            _specificReason = recordingStorageReason(e);
            _problem = e is RouteStoreFailure ? e.problem : RouteProblem.io;
            _check = _Check.blocked;
          });
        }
        _checking = false;
        return;
      }
      if (!mounted) return;
      setState(() => _check = _Check.ready);
    }
    _checking = false;
    recordingStorageReady();
  }

  Widget storageCheckBody() {
    final blocked = _check == _Check.blocked;
    final message = !blocked
        ? storageText(
            '正在檢查能否儲存，未開始錄製。',
            'Checking storage. Recording has not started.',
          )
        : _specificReason ??
              switch (_problem) {
                RouteProblem.capacity => storageText(
                  '路線儲存空間不足，未開始錄製。騰出空間後再檢查。',
                  'Route storage is full. Recording has not started. Free space and check again.',
                ),
                RouteProblem.keyUnavailable => storageText(
                  '未能開啟受保護的路線儲存，未開始錄製。解鎖手機後重試；仍然失敗請檢查測試版本。',
                  'Protected route storage is unavailable. Recording has not started. Unlock the phone and retry. If it still fails, check the test build.',
                ),
                _ => storageText(
                  '暫時未能儲存路線，未開始錄製。原有路線不變，請再檢查。',
                  'Route storage is unavailable. Recording has not started. Existing routes are unchanged. Check again.',
                ),
              };
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Semantics(liveRegion: true, child: Text(message)),
        if (blocked)
          FilledButton(
            onPressed: _runCheck,
            child: Text(storageText('重新檢查儲存', 'Check storage again')),
          ),
      ],
    );
  }
}
