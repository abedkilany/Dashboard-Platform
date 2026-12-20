import 'dart:async';
import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Helper-only result collection; it does not authorize or execute providers.
final class BoundedQueryCollector {
  const BoundedQueryCollector({
    this.defaultTimeout = const Duration(seconds: 30),
    this.defaultRows = 1000,
    this.defaultBytes = 2 * 1024 * 1024,
    this.cancelWait = const Duration(milliseconds: 250),
  });

  final Duration defaultTimeout;
  final int defaultRows, defaultBytes;
  final Duration cancelWait;

  Future<QueryBatch> collect(
    Stream<QueryBatch> batches,
    OperationContext context,
  ) async {
    final budget = context.budget;
    final maxRows = budget?.maxRows ?? defaultRows;
    final maxBytes = budget?.maxBytes ?? defaultBytes;
    final timeout = budget?.timeout ?? defaultTimeout;
    if (maxRows < 1 || maxBytes < 1 || timeout <= Duration.zero) {
      throw const QueryBoundExceeded('Invalid query budget.');
    }
    final watch = Stopwatch()..start();
    List<QueryColumn>? columns;
    final rows = <List<TypedValue>>[];
    final warnings = <String>[];
    var bytes = 0;
    var schemaCounted = false;
    var partial = false;
    String? continuation;
    context.checkActive();
    final iterator = StreamIterator<QueryBatch>(batches);
    try {
      while (await _moveNextWithinBounds(iterator, context, watch, timeout)) {
        context.checkActive();
        final batch = iterator.current;
        columns ??= batch.columns;
        if (columns.length != batch.columns.length ||
            !_sameColumns(columns, batch.columns)) {
          throw const QueryBoundExceeded('Query batch schema changed.');
        }
        if (!schemaCounted) {
          schemaCounted = true;
          bytes = _schemaSize(batch.columns);
          if (bytes > maxBytes)
            throw const QueryBoundExceeded(
              'Query schema exceeded its byte budget.',
            );
        }
        for (final row in batch.rows) {
          if (row.length != columns.length)
            throw const QueryBoundExceeded('Query row shape is invalid.');
          final rowBytes = _rowSize(row);
          if (rows.length + 1 > maxRows || bytes + rowBytes > maxBytes) {
            throw const QueryBoundExceeded('Query result exceeded its budget.');
          }
          rows.add(List<TypedValue>.unmodifiable(row));
          bytes += rowBytes;
        }
        for (final warning in batch.warnings) {
          if (warning.length > 1024)
            throw const QueryBoundExceeded(
              'Query warning exceeded its byte budget.',
            );
          if (warnings.length < 64) {
            final warningBytes = utf8.encode(warning).length;
            if (bytes + warningBytes > maxBytes)
              throw const QueryBoundExceeded(
                'Query result exceeded its byte budget.',
              );
            warnings.add(warning);
            bytes += warningBytes;
          }
        }
        continuation = batch.continuation;
        partial = partial || batch.partial;
      }
    } finally {
      await _cancelWithinBound(iterator);
    }
    context.checkActive();
    if (watch.elapsed > timeout)
      throw const QueryBoundExceeded('Query time budget exceeded.');
    final resultColumns = columns ?? const <QueryColumn>[];
    return QueryBatch(
      columns: resultColumns,
      rows: rows,
      continuation: continuation,
      partial: partial,
      warnings: warnings,
    );
  }

  Future<void> _cancelWithinBound(StreamIterator<QueryBatch> iterator) async {
    final boundedWait = cancelWait > const Duration(seconds: 1)
        ? const Duration(seconds: 1)
        : cancelWait;
    try {
      await iterator.cancel().timeout(boundedWait);
    } on TimeoutException {
      // The adapter is responsible for closing its provider request. Do not
      // let a stalled stream's cancellation future hold the caller forever.
    }
  }

  int _schemaSize(List<QueryColumn> columns) => columns.fold(
    0,
    (sum, column) =>
        sum +
        24 +
        utf8.encode(column.id).length +
        utf8.encode(column.name).length +
        utf8.encode(column.logicalType).length,
  );

  Future<bool> _moveNextWithinBounds(
    StreamIterator<QueryBatch> iterator,
    OperationContext context,
    Stopwatch watch,
    Duration timeout,
  ) async {
    context.checkActive();
    final queryRemaining = timeout - watch.elapsed;
    if (queryRemaining <= Duration.zero) {
      throw const QueryBoundExceeded('Query time budget exceeded.');
    }
    final operationRemaining = context.deadlineUtc.difference(
      DateTime.now().toUtc(),
    );
    if (operationRemaining <= Duration.zero) context.checkActive();
    final waitDuration = operationRemaining < queryRemaining
        ? operationRemaining
        : queryRemaining;
    final operationDeadlineFirst = operationRemaining <= queryRemaining;
    final interrupted = Completer<void>();
    void wake() {
      if (!interrupted.isCompleted) interrupted.complete();
    }

    context.cancellation.addListener(wake);
    final timer = Timer(waitDuration, wake);
    try {
      return await Future.any<bool>([
        iterator.moveNext(),
        interrupted.future.then((_) {
          context.checkActive();
          if (operationDeadlineFirst) context.checkActive();
          throw const QueryBoundExceeded('Query time budget exceeded.');
        }),
      ]);
    } finally {
      timer.cancel();
      context.cancellation.removeListener(wake);
    }
  }

  bool _sameColumns(List<QueryColumn> a, List<QueryColumn> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].name != b[i].name ||
          a[i].logicalType != b[i].logicalType ||
          a[i].nullable != b[i].nullable)
        return false;
    }
    return true;
  }

  int _rowSize(List<TypedValue> row) {
    var total = 8; // Conservative row/container overhead.
    for (final value in row) {
      total += switch (value) {
        NullValue() => 1,
        BooleanValue() => 2,
        IntegerValue(:final value) => 16 + value.toString().length,
        DecimalValue(:final value) => 16 + utf8.encode(value).length,
        TextValue(:final value) => 16 + utf8.encode(value).length,
        DateTimeValue(:final value) =>
          16 + utf8.encode(value.toIso8601String()).length,
        DateOnlyValue(:final value) => 16 + utf8.encode(value).length,
        TimeOnlyValue(:final value) => 16 + utf8.encode(value).length,
        BinaryValue(:final value) => 16 + value.length,
      };
    }
    return total;
  }
}

final class QueryBoundExceeded implements Exception {
  const QueryBoundExceeded(this.safeMessage);
  final String safeMessage;
  @override
  String toString() => safeMessage;
}

/// FIFO, cancellation-aware per-source concurrency admission helper.
final class PerSourceConcurrencyLimiter {
  PerSourceConcurrencyLimiter({this.maxPerSource = 2}) {
    if (maxPerSource < 1)
      throw ArgumentError.value(maxPerSource, 'maxPerSource');
  }
  final int maxPerSource;
  final Map<String, _SourceQueue> _sources = {};

  Future<T> run<T>(
    String sourceId,
    OperationContext context,
    Future<T> Function() action,
  ) async {
    if (sourceId.isEmpty) throw ArgumentError.value(sourceId, 'sourceId');
    final release = await _acquire(sourceId, context);
    try {
      context.checkActive();
      return await action();
    } finally {
      release();
    }
  }

  Future<void Function()> _acquire(
    String sourceId,
    OperationContext context,
  ) async {
    context.checkActive();
    final state = _sources.putIfAbsent(sourceId, _SourceQueue.new);
    final capacity = _capacity(context);
    if (state.active < capacity && state.waiters.isEmpty) {
      state.active++;
      return () => _release(sourceId, state);
    }
    final waiter = _Waiter(capacity);
    state.waiters.add(waiter);
    void cancel() {
      if (!waiter.completer.isCompleted) {
        waiter.completer.completeError(const OperationCancelled());
      }
    }

    context.cancellation.addListener(cancel);
    final remaining = context.deadlineUtc.difference(DateTime.now().toUtc());
    final timer = Timer(remaining.isNegative ? Duration.zero : remaining, () {
      if (!waiter.completer.isCompleted) {
        waiter.completer.completeError(const OperationDeadlineExceeded());
      }
    });
    try {
      await waiter.completer.future;
      context.checkActive();
      return () => _release(sourceId, state);
    } catch (_) {
      if (waiter.granted) _release(sourceId, state);
      rethrow;
    } finally {
      timer.cancel();
      context.cancellation.removeListener(cancel);
      state.waiters.remove(waiter);
      if (!waiter.granted) _drain(sourceId, state);
    }
  }

  void _release(String sourceId, _SourceQueue state) {
    if (state.active <= 0) throw StateError('No source permit is held.');
    state.active--;
    _drain(sourceId, state);
    if (state.active == 0 && state.waiters.isEmpty) _sources.remove(sourceId);
  }

  void _drain(String sourceId, _SourceQueue state) {
    while (state.waiters.isNotEmpty) {
      final waiter = state.waiters.removeAt(0);
      if (waiter.completer.isCompleted) continue;
      if (state.active >= waiter.capacity) {
        state.waiters.insert(0, waiter);
        break;
      }
      state.active++;
      waiter.granted = true;
      waiter.completer.complete();
      break;
    }
    if (state.active == 0 && state.waiters.isEmpty) _sources.remove(sourceId);
  }

  int _capacity(OperationContext context) {
    final requested = context.budget?.maxConcurrency ?? 2;
    if (requested < 1)
      throw const QueryBoundExceeded('Invalid concurrency budget.');
    return requested < maxPerSource ? requested : maxPerSource;
  }
}

final class _SourceQueue {
  int active = 0;
  final List<_Waiter> waiters = [];
}

final class _Waiter {
  _Waiter(this.capacity);
  final int capacity;
  final Completer<void> completer = Completer<void>();
  bool granted = false;
}
