import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:proxypin/network/components/crazy_alpaca_rid_grabber.dart';
import 'package:proxypin/network/http/websocket.dart';

WebSocketFrame frame(String text, {bool fin = true, int opcode = 1}) {
  final bytes = Uint8List.fromList(text.codeUnits);
  return WebSocketFrame(
    fin: fin,
    opcode: opcode,
    mask: false,
    payloadLength: bytes.length,
    maskingKey: 0,
    payloadData: bytes,
  );
}

void main() {
  test('extracts numeric and string RIDs and ignores invalid messages', () {
    expect(WebSocketRidDetector.extractRid('{"param":{"rid":12358952}}'), '12358952');
    expect(WebSocketRidDetector.extractRid('{"param":{"rid":123.0}}'), '123');
    expect(WebSocketRidDetector.extractRid('{"param":{"rid":"12358952"}}'), '12358952');
    expect(WebSocketRidDetector.extractRid('{"param":{"uid":123}}'), isNull);
    expect(WebSocketRidDetector.extractRid('{malformed'), isNull);
    expect(WebSocketRidDetector.extractRid('{"param":{"rid":true}}'), isNull);
  });

  test('assembles fragmented text and keeps multiple connections separate', () {
    final detector = WebSocketRidDetector();
    expect(detector.addFrame('one:true', frame('{"param":{"rid":', fin: false)), isNull);
    expect(detector.addFrame('two:false', frame('{"param":{"rid":"222"}}')), '222');
    expect(detector.addFrame('one:true', frame('111}}', fin: true, opcode: 0)), '111');
  });

  test('extracts different RIDs from multiple messages and connections', () {
    final detector = WebSocketRidDetector();
    expect(detector.addFrame('connection-one:true', frame('{"param":{"rid":123}}')), '123');
    expect(detector.addFrame('connection-two:false', frame('{"param":{"rid":456}}')), '456');
    expect(detector.addFrame('connection-one:true', frame('{"param":{"rid":789}}')), '789');
  });

  test('RID registry suppresses repeated copies across messages and connections', () {
    final registry = RidDetectionRegistry();
    expect(registry.mark('123'), isTrue);
    expect(registry.mark('123'), isFalse);
    expect(registry.mark('456'), isTrue);
    expect(registry.mark('123'), isFalse);
    registry.clear();
    expect(registry.mark('123'), isTrue);
  });
}
