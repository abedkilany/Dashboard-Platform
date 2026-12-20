import 'dart:async';
import 'dart:io';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'host_frame_codec.dart';

/// Starts the bundled host through an injectable factory so the transport can
/// be exercised with deterministic in-memory streams without launching SQL.
abstract interface class ProviderHostProcessFactory {
  Future<ProviderHostChannel> start();
}

abstract interface class ProviderHostChannel {
  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  IOSink get stdin;
  Future<int> get exitCode;
  bool kill([ProcessSignal signal]);
}

final class ProcessHostChannel implements ProviderHostChannel {
  const ProcessHostChannel(this.process);
  final Process process;
  @override
  Stream<List<int>> get stdout => process.stdout;
  @override
  Stream<List<int>> get stderr => process.stderr;
  @override
  IOSink get stdin => process.stdin;
  @override
  Future<int> get exitCode => process.exitCode;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) =>
      process.kill(signal);
}

/// One request/response channel to a bundled provider host.
/// stdout is protocol-only; stderr is never surfaced as an unsanitized error.
final class FramedHostTransport {
  FramedHostTransport._(this._process) {
    _stdout = _process.stdout.listen(
      _onStdout,
      onError: (_) => _failAll(const HostTransportException('host_io_error')),
      onDone: () => _failAll(const HostTransportException('host_closed')),
      cancelOnError: true,
    );
    _stderr = _process.stderr.listen((_) {}, cancelOnError: true);
    unawaited(
      _process.exitCode.then((_) {
        _failAll(const HostTransportException('host_closed'));
      }),
    );
  }

  final ProviderHostChannel _process;
  late final StreamSubscription<List<int>> _stdout;
  late final StreamSubscription<List<int>> _stderr;
  final Map<String, Completer<Map<String, Object?>>> _pending = {};
  final HostFrameDecoder _decoder = HostFrameDecoder();
  Future<void> _writeTail = Future<void>.value();
  bool _closed = false;

  static Future<FramedHostTransport> start(
    ProviderHostProcessFactory factory,
    OperationContext context, {
    String expectedHost = 'sql_server',
  }) async {
    context.checkActive();
    final process = await factory.start();
    final transport = FramedHostTransport._(process);
    try {
      final hello = await transport.request(
        'hello',
        const <String, Object?>{},
        context,
      );
      if (hello['protocolVersion'] != 1 || hello['host'] != expectedHost) {
        throw const HostTransportException('protocol_mismatch');
      }
      return transport;
    } on Object {
      await transport.close();
      rethrow;
    }
  }

  Future<Map<String, Object?>> request(
    String operation,
    Map<String, Object?> payload,
    OperationContext context, {
    Map<String, Object?>? generation,
    String? requestId,
  }) async {
    context.checkActive();
    if (!_allowedOperations.contains(operation)) {
      throw const HostTransportException('operation_unsupported');
    }
    if (_closed) throw const HostTransportException('host_closed');
    final id = requestId ?? _requestId();
    if (_pending.containsKey(id)) {
      throw const HostTransportException('duplicate_request');
    }
    final result = Completer<Map<String, Object?>>();
    _pending[id] = result;
    final envelope = <String, Object?>{
      'protocolVersion': 1,
      'requestId': id,
      'operation': operation,
      if (generation != null) 'generation': generation,
      'payload': payload,
    };
    try {
      await _writeFrame(envelope);
      final remaining = context.deadline.toUtc().difference(
        DateTime.now().toUtc(),
      );
      if (remaining <= Duration.zero) {
        throw const OperationDeadlineExceeded();
      }
      final cancelled = Completer<void>();
      void onCancel() {
        if (!cancelled.isCompleted) cancelled.complete();
      }

      context.cancellation.addListener(onCancel);
      try {
        final response =
            await Future.any<Map<String, Object?>>([
              result.future,
              cancelled.future.then<Map<String, Object?>>((_) {
                throw const OperationCancelled();
              }),
            ]).timeout(
              remaining,
              onTimeout: () {
                throw const OperationDeadlineExceeded();
              },
            );
        context.checkActive();
        if (response['ok'] != true) {
          final error = response['error'];
          final code = error is Map ? error['code'] : null;
          throw HostTransportException(
            code is String && _safeCode.hasMatch(code)
                ? code
                : 'provider_denied',
          );
        }
        final responsePayload = response['payload'];
        return responsePayload is Map<String, Object?>
            ? responsePayload
            : const <String, Object?>{};
      } on OperationCancelled {
        await _cancelAndClose(id, payload, generation);
        rethrow;
      } on OperationDeadlineExceeded {
        await _cancelAndClose(id, payload, generation);
        rethrow;
      } on TimeoutException {
        await _cancelAndClose(id, payload, generation);
        throw const OperationDeadlineExceeded();
      } finally {
        context.cancellation.removeListener(onCancel);
      }
    } finally {
      _pending.remove(id);
    }
  }

  Future<void> _writeFrame(Map<String, Object?> envelope) {
    final frame = HostFrameCodec.encode(envelope);
    final next = _writeTail.then((_) async {
      try {
        if (_closed) throw const HostTransportException('host_closed');
        _process.stdin.add(frame);
        await _process.stdin.flush();
      } finally {
        // Do not retain request bytes (including an encoded password) after
        // the child pipe has accepted the frame or writing has failed.
        frame.fillRange(0, frame.length, 0);
      }
    });
    _writeTail = next.catchError((Object _) {});
    return next;
  }

  Future<void> _cancelAndClose(
    String targetRequestId,
    Map<String, Object?> payload,
    Map<String, Object?>? generation,
  ) async {
    final sessionId = payload['sessionId'];
    if (!_closed && sessionId is String && generation != null) {
      final cancelId = _requestId();
      final response = Completer<Map<String, Object?>>();
      _pending[cancelId] = response;
      try {
        await _writeFrame(<String, Object?>{
          'protocolVersion': 1,
          'requestId': cancelId,
          'operation': 'cancel',
          'generation': generation,
          'payload': <String, Object?>{
            'sessionId': sessionId,
            'targetRequestId': targetRequestId,
          },
        }).timeout(const Duration(milliseconds: 250));
        await response.future.timeout(const Duration(milliseconds: 250));
      } on Object {
        // Cancellation acknowledgement is bounded and best effort. Closing the
        // private child below still prevents work from outliving its owner.
      } finally {
        _pending.remove(cancelId);
      }
    }
    await close();
  }

  void _onStdout(List<int> bytes) {
    if (_closed) return;
    try {
      for (final decoded in _decoder.add(bytes)) {
        final pending = _pending[decoded['requestId'] as String];
        if (pending == null || pending.isCompleted) {
          throw const HostTransportException('unexpected_response');
        }
        pending.complete(decoded);
      }
    } on Object catch (error) {
      _failAll(
        error is HostTransportException
            ? error
            : const HostTransportException('malformed_response'),
      );
      unawaited(close());
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _failAll(const HostTransportException('host_closed'));
    await _stdout.cancel();
    await _stderr.cancel();
    _process.kill();
  }

  void _failAll(Object error) {
    for (final pending in _pending.values) {
      if (!pending.isCompleted) pending.completeError(error);
    }
  }

  static const Set<String> _allowedOperations = {
    'hello',
    'connect',
    'listDatabases',
    'schema',
    'grants',
    'execute',
    'cancel',
    'close',
  };

  static String _requestId() =>
      '${DateTime.now().toUtc().microsecondsSinceEpoch}-${_nextId++}';
  static int _nextId = 0;
  static final RegExp _safeCode = RegExp(r'^[a-z][a-z0-9_]{0,63}$');
}

final class HostTransportException implements Exception {
  const HostTransportException(this.code);
  final String code;
  @override
  String toString() => 'Provider host request failed ($code).';
}
