import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/bounded_query_helper.dart';
import 'package:test/test.dart';

OperationContext context({
  CancellationToken? token,
  ExecutionBudget? budget,
  Duration deadline = const Duration(minutes: 1),
}) => OperationContext(
  correlationId: 'request',
  cancellation: token ?? CancellationToken(),
  deadline: DateTime.now().toUtc().add(deadline),
  budget: budget,
);

QueryBatch batch(List<List<TypedValue>> rows) => QueryBatch(
  columns: const [QueryColumn(id: 'c', name: 'value', logicalType: 'text')],
  rows: rows,
  partial: false,
);

void main() {
  test('collects bounded batches under default limits', () async {
    final result = await const BoundedQueryCollector().collect(
      Stream.fromIterable([
        batch([
          [const TextValue('a')],
        ]),
        batch([
          [const TextValue('b')],
        ]),
      ]),
      context(),
    );
    expect(result.rows.length, 2);
  });

  test(
    'fails without returning partial rows when row or byte budget is exceeded',
    () async {
      final collector = const BoundedQueryCollector();
      final rowContext = context(
        budget: const ExecutionBudget(
          maxRows: 1,
          maxBytes: 1000,
          timeout: Duration(seconds: 30),
          maxConcurrency: 2,
        ),
      );
      await expectLater(
        collector.collect(
          Stream.fromIterable([
            batch([
              [const TextValue('a')],
            ]),
            batch([
              [const TextValue('b')],
            ]),
          ]),
          rowContext,
        ),
        throwsA(isA<QueryBoundExceeded>()),
      );
      final byteContext = context(
        budget: const ExecutionBudget(
          maxRows: 10,
          maxBytes: 16,
          timeout: Duration(seconds: 30),
          maxConcurrency: 2,
        ),
      );
      await expectLater(
        collector.collect(
          Stream.value(
            batch([
              [const TextValue('oversized')],
            ]),
          ),
          byteContext,
        ),
        throwsA(isA<QueryBoundExceeded>()),
      );
    },
  );

  test('checks cancellation between batches and discards prior rows', () async {
    final token = CancellationToken();
    Stream<QueryBatch> source() async* {
      yield batch([
        [const TextValue('first')],
      ]);
      token.cancel();
      yield batch([
        [const TextValue('second')],
      ]);
    }

    await expectLater(
      const BoundedQueryCollector().collect(source(), context(token: token)),
      throwsA(isA<OperationCancelled>()),
    );
  });

  test('checks an already expired deadline', () async {
    final expired = OperationContext(
      correlationId: 'x',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().subtract(const Duration(seconds: 1)),
    );
    await expectLater(
      const BoundedQueryCollector().collect(Stream.value(batch([])), expired),
      throwsA(isA<OperationDeadlineExceeded>()),
    );
  });

  test('per-source limiter caps work and cancels queued admission', () async {
    final limiter = PerSourceConcurrencyLimiter(maxPerSource: 1);
    final releaseFirst = Completer<void>();
    final firstContext = context();
    final first = limiter.run('s', firstContext, () => releaseFirst.future);
    final token = CancellationToken();
    final waiting = limiter.run(
      's',
      context(token: token),
      () async => 'unexpected',
    );
    token.cancel();
    await expectLater(waiting, throwsA(isA<OperationCancelled>()));
    releaseFirst.complete();
    await first;
  });

  test(
    'times out and cancels a provider stream that emits no batches',
    () async {
      var cancelled = false;
      final controller = StreamController<QueryBatch>(
        onCancel: () {
          cancelled = true;
        },
      );
      addTearDown(controller.close);
      final ctx = context(
        budget: const ExecutionBudget(
          maxRows: 10,
          maxBytes: 1000,
          timeout: Duration(milliseconds: 20),
          maxConcurrency: 2,
        ),
      );
      await expectLater(
        const BoundedQueryCollector().collect(controller.stream, ctx),
        throwsA(isA<QueryBoundExceeded>()),
      );
      expect(cancelled, isTrue);
    },
  );

  test(
    'cancellation interrupts a silent provider stream and cancels subscription',
    () async {
      var cancelled = false;
      final controller = StreamController<QueryBatch>(
        onCancel: () {
          cancelled = true;
        },
      );
      addTearDown(controller.close);
      final token = CancellationToken();
      final pending = const BoundedQueryCollector().collect(
        controller.stream,
        context(token: token),
      );
      token.cancel();
      await expectLater(pending, throwsA(isA<OperationCancelled>()));
      expect(cancelled, isTrue);
    },
  );

  test(
    'does not wait forever on a stalled subscription cancellation future',
    () async {
      final cancelDone = Completer<void>();
      final controller = StreamController<QueryBatch>(
        onCancel: () => cancelDone.future,
      );
      final ctx = context(
        budget: const ExecutionBudget(
          maxRows: 10,
          maxBytes: 1000,
          timeout: Duration(milliseconds: 10),
          maxConcurrency: 2,
        ),
      );
      await expectLater(
        const BoundedQueryCollector()
            .collect(controller.stream, ctx)
            .timeout(const Duration(seconds: 1)),
        throwsA(isA<QueryBoundExceeded>()),
      );
      cancelDone.complete();
      await controller.close();
    },
  );

  test(
    'counts integer and datetime values conservatively and checks column names',
    () async {
      final smallBudget = context(
        budget: const ExecutionBudget(
          maxRows: 10,
          maxBytes: 50,
          timeout: Duration(seconds: 30),
          maxConcurrency: 2,
        ),
      );
      final integerBatch = QueryBatch(
        columns: const [
          QueryColumn(id: 'c', name: 'value', logicalType: 'integer'),
        ],
        rows: const [
          [IntegerValue(9223372036854775807)],
        ],
        partial: false,
      );
      await expectLater(
        const BoundedQueryCollector().collect(
          Stream.value(integerBatch),
          smallBudget,
        ),
        throwsA(isA<QueryBoundExceeded>()),
      );
      final dateBatch = QueryBatch(
        columns: const [
          QueryColumn(id: 'c', name: 'value', logicalType: 'datetime'),
        ],
        rows: [
          [DateTimeValue(DateTime.utc(2026, 12, 18, 1, 2, 3))],
        ],
        partial: false,
      );
      await expectLater(
        const BoundedQueryCollector().collect(
          Stream.value(dateBatch),
          smallBudget,
        ),
        throwsA(isA<QueryBoundExceeded>()),
      );
      final mismatchFuture = const BoundedQueryCollector().collect(
        Stream.fromIterable([
          batch([
            [const TextValue('a')],
          ]),
          QueryBatch(
            columns: const [
              QueryColumn(id: 'c', name: 'renamed', logicalType: 'text'),
            ],
            rows: const [],
            partial: false,
          ),
        ]),
        context(),
      );
      await expectLater(mismatchFuture, throwsA(isA<QueryBoundExceeded>()));
    },
  );
}
