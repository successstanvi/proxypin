import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:proxypin/network/bin/listener.dart';
import 'package:proxypin/network/channel/channel.dart';
import 'package:proxypin/network/channel/channel_context.dart';
import 'package:proxypin/network/http/http.dart';
import 'package:proxypin/network/http/websocket.dart';
import 'package:proxypin/network/util/logger.dart';
import 'package:proxypin/ui/configuration.dart';

class RidDetection {
  final String rid;
  final DateTime time;
  final String host;

  const RidDetection({required this.rid, required this.time, required this.host});

  factory RidDetection.fromJson(Map<String, Object?> json) => RidDetection(
        rid: json['rid']! as String,
        time: DateTime.fromMillisecondsSinceEpoch(json['time']! as int),
        host: json['host']! as String,
      );

  Map<String, Object?> toJson() => {'rid': rid, 'time': time.millisecondsSinceEpoch, 'host': host};
}

class WebSocketRidDetector {
  static const int _maxMessageBytes = 256 * 1024;
  static const int _maxFragmentedMessages = 64;
  final LinkedHashMap<String, BytesBuilder> _fragments = LinkedHashMap();

  static String? extractRid(String text) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      final param = decoded['param'];
      if (param is! Map) return null;
      final value = param['rid'];
      if (value is int && value >= 0) return value.toString();
      if (value is String) {
        final rid = value.trim();
        return RegExp(r'^[0-9]+$').hasMatch(rid) ? rid : null;
      }
      if (value is num && value.isFinite && value >= 0 && value == value.truncateToDouble()) {
        return value.toInt().toString();
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  String? addFrame(String connectionKey, WebSocketFrame frame) {
    if (frame.opcode == 0x01) {
      _fragments.remove(connectionKey);
      if (frame.fin) return _decode(frame.payloadData);
      if (frame.payloadData.length > _maxMessageBytes) return null;
      _storeFragment(connectionKey, frame.payloadData);
      return null;
    }

    if (frame.opcode == 0x00) {
      final fragments = _fragments[connectionKey];
      if (fragments == null) return null;
      if (fragments.length + frame.payloadData.length > _maxMessageBytes) {
        _fragments.remove(connectionKey);
        return null;
      }
      fragments.add(frame.payloadData);
      if (!frame.fin) return null;
      _fragments.remove(connectionKey);
      return _decode(fragments.takeBytes());
    }

    if (frame.opcode == 0x02) _fragments.remove(connectionKey);
    return null;
  }

  void clear() => _fragments.clear();

  void _storeFragment(String key, Uint8List payload) {
    while (_fragments.length >= _maxFragmentedMessages) {
      _fragments.remove(_fragments.keys.first);
    }
    _fragments[key] = BytesBuilder(copy: false)..add(payload);
  }

  String? _decode(List<int> bytes) {
    try {
      return extractRid(utf8.decode(bytes));
    } on FormatException {
      return null;
    }
  }
}

class RidDetectionRegistry {
  static const int _maxRids = 2048;
  final LinkedHashSet<String> _rids = LinkedHashSet();

  RidDetectionRegistry([Iterable<String> initialRids = const []]) {
    for (final rid in initialRids) {
      mark(rid);
    }
  }

  bool mark(String rid) {
    if (!_rids.add(rid)) return false;
    if (_rids.length > _maxRids) _rids.remove(_rids.first);
    return true;
  }

  void clear() => _rids.clear();
}

class CrazyAlpacaRidGrabber extends EventListener {
  final AppConfiguration configuration;
  final Future<void> Function(String) _copyToClipboard;
  final WebSocketRidDetector _detector = WebSocketRidDetector();
  final ValueNotifier<int> revision = ValueNotifier(0);
  final RidDetectionRegistry _seenRids;

  CrazyAlpacaRidGrabber(this.configuration, {Future<void> Function(String)? copyToClipboard})
      : _copyToClipboard = copyToClipboard ?? _copy,
        _seenRids = RidDetectionRegistry(
            configuration.ridHistory.map((entry) => entry['rid']).whereType<String>());

  List<RidDetection> get history => configuration.ridHistory.map(RidDetection.fromJson).toList();

  RidDetection? get latest => configuration.ridHistory.isEmpty
      ? null
      : RidDetection.fromJson(configuration.ridHistory.first);

  @override
  void onRequest(Channel channel, HttpRequest request) {}

  @override
  void onResponse(ChannelContext channelContext, HttpResponse response) {}

  @override
  void onMessage(Channel channel, HttpMessage message, WebSocketFrame frame) {
    if (!configuration.ridAutoDetect || !message.isWebSocket) return;
    final requestUrl = message.requestUrl;
    final uri = requestUrl == null ? null : Uri.tryParse(requestUrl);
    final filter = _parseFilter(configuration.ridHostFilter);
    if (uri == null || filter == null || !_matches(uri, filter)) return;

    final requestId = message is HttpResponse ? message.request?.requestId ?? message.requestId : message.requestId;
    final connectionKey = '$requestId:${frame.isFromClient}';
    final rid = _detector.addFrame(connectionKey, frame);
    if (rid == null || !_seenRids.mark(rid)) return;

    final detection = RidDetection(rid: rid, time: DateTime.now(), host: uri.host);
    configuration.ridHistory.insert(0, detection.toJson());
    if (configuration.ridHistory.length > 50) {
      configuration.ridHistory.removeRange(50, configuration.ridHistory.length);
    }
    revision.value++;
    _persist();
    if (configuration.ridAutoCopy) unawaited(_copySafely(rid));
  }

  void clearHistory() {
    configuration.ridHistory.clear();
    _seenRids.clear();
    _detector.clear();
    revision.value++;
    _persist();
  }

  void dispose() => revision.dispose();

  void setAutoDetect(bool enabled) {
    configuration.ridAutoDetect = enabled;
    if (!enabled) _detector.clear();
    revision.value++;
    _persist();
  }

  void setAutoCopy(bool enabled) {
    configuration.ridAutoCopy = enabled;
    revision.value++;
    _persist();
  }

  void _persist() {
    unawaited(configuration.flushConfig().catchError((Object error, StackTrace stackTrace) {
      logger.e('RID grabber configuration save failed', error: error, stackTrace: stackTrace);
    }));
  }

  void setHostFilter(String value) {
    final trimmed = value.trim();
    final parsed = _parseFilter(trimmed);
    if (parsed == null || parsed.host.isEmpty) {
      configuration.ridHostFilter = '';
      configuration.ridAutoDetect = false;
    } else {
      final cleanUri = parsed.replace(userInfo: '', query: '', fragment: '');
      configuration.ridHostFilter = trimmed.contains('://')
          ? cleanUri.toString()
          : '${cleanUri.authority}${cleanUri.path == '/' ? '' : cleanUri.path}';
    }
    _detector.clear();
    revision.value++;
    _persist();
  }

  Future<void> copyRid(String rid) => _copyToClipboard(rid);

  static Future<void> _copy(String rid) async {
    await Clipboard.setData(ClipboardData(text: rid));
  }

  Future<void> _copySafely(String rid) async {
    try {
      await _copyToClipboard(rid);
    } catch (error, stackTrace) {
      logger.e('RID clipboard copy failed', error: error, stackTrace: stackTrace);
    }
  }

  static Uri? _parseFilter(String input) {
    final value = input.trim();
    if (value.isEmpty) return null;
    return Uri.tryParse(value.contains('://') ? value : 'https://$value');
  }

  static bool _matches(Uri request, Uri filter) {
    if (request.host.isEmpty || filter.host.isEmpty || request.host.toLowerCase() != filter.host.toLowerCase()) {
      return false;
    }
    if (filter.hasPort && request.port != filter.port) return false;
    if (filter.hasScheme && filter.path != '/' && request.path != filter.path) return false;
    return true;
  }
}
