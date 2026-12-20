import 'dart:convert';
import 'dart:typed_data';

const int maxHostFrameBytes = 1024 * 1024;

/// Bounded little-endian length framing for one UTF-8 JSON envelope per frame.
final class HostFrameCodec {
  const HostFrameCodec._();

  static Uint8List encode(Map<String, Object?> envelope) {
    final payload = utf8.encode(jsonEncode(envelope));
    try {
      if (payload.isEmpty || payload.length > maxHostFrameBytes) {
        throw const FormatException('Provider host frame exceeds its limit.');
      }
      final frame = Uint8List(payload.length + 4);
      ByteData.sublistView(frame).setUint32(0, payload.length, Endian.little);
      frame.setRange(4, frame.length, payload);
      return frame;
    } finally {
      // JSON frames may carry one ephemeral credential. The returned frame is
      // wiped by FramedHostTransport after the private pipe flushes.
      payload.fillRange(0, payload.length, 0);
    }
  }

  static Map<String, Object?> decodePayload(List<int> payload) {
    final value = jsonDecode(utf8.decode(payload, allowMalformed: false));
    if (value is! Map<String, Object?> ||
        value['protocolVersion'] != 1 ||
        value['requestId'] is! String) {
      throw const FormatException('Malformed provider host response.');
    }
    return value;
  }
}

/// Incremental decoder that never buffers more than one maximum-sized frame.
final class HostFrameDecoder {
  final List<int> _buffer = <int>[];

  List<Map<String, Object?>> add(List<int> bytes) {
    final frames = <Map<String, Object?>>[];
    var offset = 0;
    while (offset < bytes.length) {
      if (_buffer.length < 4) {
        final count = _min(4 - _buffer.length, bytes.length - offset);
        _buffer.addAll(bytes.skip(offset).take(count));
        offset += count;
        if (_buffer.length < 4) break;
      }
      final header = Uint8List.fromList(_buffer.take(4).toList());
      final size = ByteData.sublistView(header).getUint32(0, Endian.little);
      if (size == 0 || size > maxHostFrameBytes) {
        throw const FormatException('Provider host frame exceeds its limit.');
      }
      final targetSize = size + 4;
      if (_buffer.length < targetSize) {
        final count = _min(targetSize - _buffer.length, bytes.length - offset);
        _buffer.addAll(bytes.skip(offset).take(count));
        offset += count;
        if (_buffer.length < targetSize) break;
      }
      frames.add(HostFrameCodec.decodePayload(_buffer.sublist(4, targetSize)));
      _buffer.removeRange(0, targetSize);
    }
    return frames;
  }

  static int _min(int left, int right) => left < right ? left : right;
}
