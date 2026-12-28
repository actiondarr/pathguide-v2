import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// An opaque code, not a map, user ID or navigation witness. A fragment
/// keeps the secret out of ordinary HTTPS requests to a fallback webpage.
/// No host is assumed: both signed iOS configuration and the Dart build
/// must explicitly name the same domain before producing universal links.
class MallInviteLinkCodec {
  const MallInviteLinkCodec(this.host);
  static const configured = MallInviteLinkCodec(
    String.fromEnvironment('MALL_SHARE_LINK_HOST'),
  );
  final String host;
  bool get configuredHost =>
      RegExp(r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$')
          .hasMatch(host);

  static bool validCode(String code) {
    if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(code)) return false;
    try {
      final bytes = base64Url.decode('$code=');
      return bytes.length == 32 && base64UrlEncode(bytes) == '$code=';
    } on FormatException {
      return false;
    }
  }

  Uri link(String code) {
    if (!configuredHost) throw StateError('No configured invitation domain');
    if (!validCode(code)) throw const FormatException('Invalid invitation');
    return Uri(scheme: 'https', host: host, path: '/m', fragment: code);
  }

  String parse(String text, {bool allowCode = true}) {
    final value = text.trim();
    if (allowCode && validCode(value)) return value;
    if (!configuredHost || value.length > 400) {
      throw const FormatException('Invalid invitation');
    }
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != host ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.path != '/m' ||
        uri.hasQuery ||
        !uri.hasFragment ||
        !validCode(uri.fragment) ||
        link(uri.fragment).toString() != value) {
      throw const FormatException('Invalid invitation');
    }
    return uri.fragment;
  }
}

/// Receives only a validated app-domain HTTPS link. Modal/navigation work is
/// never automatically displaced by an invitation.
class MallInviteDelivery {
  const MallInviteDelivery._(this.code);
  final String code;
}

class MallInviteInbox extends ChangeNotifier {
  MallInviteInbox({this.codec = MallInviteLinkCodec.configured});
  final MallInviteLinkCodec codec;
  String? _pending;
  MallInviteDelivery? _processing;
  bool _disposed = false;
  bool get hasPending => _pending != null;
  bool receive(String raw) {
    if (_disposed) return false;
    final String code;
    try {
      code = codec.parse(raw, allowCode: false);
    } on FormatException {
      return false;
    }
    if (_pending == code || _processing?.code == code) return true;
    _pending = code;
    notifyListeners();
    return true;
  }

  MallInviteDelivery? take({required bool safeToInterrupt}) {
    if (_disposed || !safeToInterrupt || _processing != null) return null;
    final code = _pending;
    if (code == null) return null;
    _pending = null;
    final delivery = MallInviteDelivery._(code);
    _processing = delivery;
    return delivery;
  }

  /// Use the delivery object rather than just the code: an old completion
  /// must not release a later attempt at exactly the same invitation.
  void complete(MallInviteDelivery delivery) {
    if (_disposed || !identical(_processing, delivery)) return;
    _processing = null;
    if (_pending != null) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _pending = null;
    _processing = null;
    super.dispose();
  }

  static const platform = MethodChannel('hk.pathguide/mall_invite');
  Future<void> attach() async {
    if (!codec.configuredHost) return;
    platform.setMethodCallHandler((call) async {
      if (call.method == 'pendingInvitation') await _drain();
    });
    await _drain();
  }

  Future<void> _drain() async {
    try {
      final raw = await platform.invokeMethod<String>('takeLink');
      if (raw != null) receive(raw);
    } catch (_) {
      /* No configured OS link handler; paste still works. */
    }
  }
}
