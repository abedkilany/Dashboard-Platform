import 'dart:convert';

import 'package:test/test.dart';

import '../../lib/src/transport/host_frame_codec.dart';

void main() {
  group('SQL Server host frame codec', () {
    test('decodes fragmented and coalesced frames', () {
      final decoder = HostFrameDecoder();
      final first = HostFrameCodec.encode({'protocolVersion': 1, 'requestId': 'one', 'ok': true, 'payload': <String, Object?>{}});
      final second = HostFrameCodec.encode({'protocolVersion': 1, 'requestId': 'two', 'ok': true, 'payload': <String, Object?>{}});
      expect(decoder.add(first.sublist(0, 2)), isEmpty);
      expect(decoder.add([...first.sublist(2), ...second]).map((frame) => frame['requestId']), ['one', 'two']);
    });

    test('rejects empty, oversized, and malformed frames', () {
      expect(() => HostFrameDecoder().add([0, 0, 0, 0]), throwsFormatException);
      final size = maxHostFrameBytes + 1;
      expect(() => HostFrameDecoder().add([size & 255, size >> 8 & 255, size >> 16 & 255, size >> 24 & 255]), throwsFormatException);
      final invalid = utf8.encode('{');
      expect(() => HostFrameDecoder().add([invalid.length, 0, 0, 0, ...invalid]), throwsFormatException);
    });
  });
}
