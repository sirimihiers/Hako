import 'dart:convert';

import 'package:flutter/services.dart';

enum SourceSessionSite { pixiv, x }

typedef SourceSessions = ({String pixivCookie, String xCookie});

abstract interface class SourceSessionVault {
  Future<SourceSessions?> read();
  Future<void> write(SourceSessions sessions);
}

class PlatformSourceSessionVault implements SourceSessionVault {
  const PlatformSourceSessionVault();

  static const _channel = MethodChannel('hako/source_sessions');

  @override
  Future<SourceSessions?> read() async {
    final stored = await _channel.invokeMethod<String>('read');
    if (stored == null) return null;
    final decoded = jsonDecode(stored);
    if (decoded case {'pixiv': final String pixiv, 'x': final String x}) {
      return (pixivCookie: pixiv, xCookie: x);
    }
    throw const FormatException('Invalid protected session record.');
  }

  @override
  Future<void> write(SourceSessions sessions) => _channel.invokeMethod<void>(
        'write',
        jsonEncode({'pixiv': sessions.pixivCookie, 'x': sessions.xCookie}),
      );
}
