import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart' hide Page;

import 'm_editor_panel.dart';
import 'm_editor_session.dart';

typedef ResolveMEditorInputs =
    Future<Map<String, List<QueryResultRef>>?> Function(
      StoredTransformPipeline pipeline,
      OperationContext context,
    );

typedef TryMEditorFold = Future<MEditorFoldAttempt> Function(
  StoredTransformPipeline pipeline,
  OperationContext context,
);

sealed class MEditorFoldAttempt {
  const MEditorFoldAttempt();
}

/// The current plan or provider cannot be folded safely. The workspace may
/// continue through its bounded authorized local execution path.
final class MEditorFoldUnavailable extends MEditorFoldAttempt {
  const MEditorFoldUnavailable(this.code);

  final String code;
}

/// The callback completed a registered, authorized folded execution.
final class MEditorFoldExecuted extends MEditorFoldAttempt {
  const MEditorFoldExecuted(this.result, {this.queryIdentity});

  final QueryResultRef result;
  final QueryPlanIdentity? queryIdentity;
}

/// Folding or its authorization failed. The workspace must not retry locally.
final class MEditorFoldRejected extends MEditorFoldAttempt {
  const MEditorFoldRejected(this.failure);

  final EngineFailure failure;
}

/// Production editor surface. It persists query text and its plan through the
/// repository CAS and delegates execution to the authorized result registry.
class MEditorWorkspace extends StatefulWidget {
  MEditorWorkspace({
    super.key,
    required this.session,
    required this.results,
    required this.resolveInputs,
    this.tryFold,
    this.contextForPipeline,
    required Map<String, String> sourceAliases,
  }) : sourceAliases = Map<String, String>.unmodifiable(sourceAliases);

  final MEditorSession session;
  final ErrorAwareQueryResultsPort results;
  final ResolveMEditorInputs resolveInputs;
  final TryMEditorFold? tryFold;
  final OperationContext Function(StoredTransformPipeline)? contextForPipeline;
  final Map<String, String> sourceAliases;

  @override
  State<MEditorWorkspace> createState() => _MEditorWorkspaceState();
}

class _MEditorWorkspaceState extends State<MEditorWorkspace> {
  final _pipelineId = TextEditingController();
  final _diagnostics = <MEditorDiagnosticView>[];
  final _derived = <QueryResultRef>[];
  ResultPageLease? _output;
  OperationContext? _derivedContext;
  StreamSubscription<QueryResultRevocation>? _revocations;
  Timer? _expiry;
  bool _busy = false;
  String? _status;
  bool _readOnly = false;
  bool _revoked = false;

  void _onChanged(String text) {
    widget.session.edit(text);
    if (_diagnostics.isNotEmpty || _status != null) {
      setState(() {
        _diagnostics.clear();
        _status = null;
      });
    }
  }

  @override
  void dispose() {
    _pipelineId.dispose();
    unawaited(_revocations?.cancel());
    _releaseDerived();
    super.dispose();
  }

  Future<void> _compile() async {
    setState(() {
      _busy = true;
      _status = null;
      _diagnostics.clear();
    });
    final result = await widget.session.compile();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _diagnostics.addAll(
        result.diagnostics.map(
          (value) => MEditorDiagnosticView(
            code: value.code,
            message: value.message,
            line: value.line,
            column: value.column,
          ),
        ),
      );
      _status = result.isSuccess
          ? 'Query validated against the current authorized schema.'
          : 'Query validation failed.';
    });
  }

  Future<void> _open() async {
    final id = _pipelineId.text.trim();
    if (id.isEmpty) return;
    _releaseDerived();
    setState(() {
      _busy = true;
      _status = null;
      _diagnostics.clear();
      _readOnly = true;
    });
    final result = await widget.session.open(id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _readOnly = false;
      _status = result is EngineSuccess<StoredTransformPipeline>
          ? 'Saved query opened.'
          : 'Saved query is unavailable.';
    });
  }

  Future<void> _save() async {
    final id = _pipelineId.text.trim();
    if (id.isEmpty) return;
    _releaseDerived();
    setState(() {
      _busy = true;
      _status = null;
      _diagnostics.clear();
      _readOnly = true;
    });
    final result = await widget.session.save(id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _readOnly = false;
      _status = result is EngineSuccess<StoredTransformPipeline>
          ? 'Query and compiled plan saved.'
          : result is EngineFailed<StoredTransformPipeline>
          ? 'Save failed: ${result.failure.code}'
          : 'Save failed.';
    });
  }

  Future<void> _execute() async {
    final pipeline = widget.session.openedPipeline;
    if (pipeline == null) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    final OperationContext context;
    try {
      context = widget.contextForPipeline?.call(pipeline) ??
          widget.session.newContext();
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = 'Current transformation inputs are unavailable.';
        });
      }
      return;
    }
    _releaseDerived();
    _revoked = false;
    _derivedContext = context;
    _watchRevocations(context);
    var received = false;
    QueryPlanIdentity? foldedIdentity;
    String? localFallback;
    final tryFold = widget.tryFold;
    try {
      context.checkActive();
      if (pipeline.plan.declaredInputs.length == 1 && tryFold != null) {
        final attempt = await tryFold(pipeline, context);
        if (attempt case MEditorFoldExecuted(:final result, :final queryIdentity)) {
          if (!mounted || _revoked) {
            await _releaseSafely(result, context);
            return;
          }
          _derived.add(result);
          foldedIdentity = queryIdentity;
          received = true;
        } else if (attempt case MEditorFoldRejected(:final failure)) {
          _releaseDerived();
          if (mounted) {
            setState(() {
              _busy = false;
              _status = 'Authorized execution was denied: ${failure.code}';
            });
          }
          return;
        }
        if (attempt case MEditorFoldUnavailable(:final code)) {
          localFallback = code;
        }
        // MEditorFoldUnavailable deliberately falls through to the bounded
        // local route. Failures are represented as Rejected and never fall
        // back under different execution semantics.
      }

      if (!received) {
        final inputs = await widget.resolveInputs(pipeline, context);
        if (inputs == null) {
          _releaseDerived();
          if (mounted) {
            setState(() {
              _busy = false;
              _status = 'Authorized input selection is unavailable.';
            });
          }
          return;
        }
        await for (final result in widget.results.deriveAuthorized(
          pipeline.identity,
          pipeline.plan,
          inputs,
          context,
        )) {
          if (!mounted) {
            if (result case EngineSuccess<QueryResultRef>(:final value)) {
              unawaited(_releaseSafely(value, context));
            }
            continue;
          }
          if (result case EngineSuccess<QueryResultRef>(:final value)) {
            if (_derived.isEmpty) {
              received = true;
              _derived.add(value);
            } else {
              // This editor displays one bounded result page. Release any
              // additional page references instead of retaining hidden data.
              unawaited(_releaseSafely(value, context));
            }
          } else {
            _releaseDerived();
            setState(() {
              _busy = false;
              _status = 'Authorized execution was denied.';
            });
            return;
          }
        }
      }
      if (!mounted) {
        _releaseDerived();
        return;
      }
      if (!received) {
        _releaseDerived();
        setState(() {
          _busy = false;
          _status = 'Execution returned no registered result.';
        });
        return;
      }
      for (final ref in List<QueryResultRef>.of(_derived)) {
        if (_revoked) {
          _releaseDerived();
          setState(() {
            _busy = false;
            _status = 'Execution access was revoked.';
          });
          return;
        }
        final current = await widget.results.revalidateResult(ref, context);
        if (current is! EngineSuccess<void>) {
          _releaseDerived();
          setState(() {
            _busy = false;
            _status = 'Execution result is no longer authorized.';
          });
          return;
        }
      }
      if (!mounted) {
        _releaseDerived();
        return;
      }
      if (_revoked) {
        _releaseDerived();
        setState(() {
          _busy = false;
          _status = 'Execution access was revoked.';
        });
        return;
      }
      final outputRef = _derived.first;
      final output = await widget.results.resolveCurrentResultPage(
        outputRef,
        context,
      );
      if (!mounted) {
        _releaseDerived();
        return;
      }
      final currentPipeline = await widget.session.pipelines.loadPipeline(
        pipeline.pipelineId, context,
      );
      if (!mounted) {
        _releaseDerived();
        return;
      }
      if (_revoked ||
          currentPipeline is! EngineSuccess<StoredTransformPipeline> ||
          currentPipeline.value.identity.revision != pipeline.identity.revision ||
          output is! EngineSuccess<ResultPageLease> ||
          output.value.ref.value != outputRef.value ||
          !_matchesOutput(output.value, pipeline.identity, foldedIdentity)) {
        _releaseDerived();
        setState(() {
          _busy = false;
          _status = 'Execution output is no longer authorized.';
        });
        return;
      }
      _output = output.value;
      final delay = output.value.expiresAt.difference(DateTime.now().toUtc());
      _expiry = Timer(delay.isNegative ? Duration.zero : delay, () {
        if (!mounted) return;
        _releaseDerived();
        setState(() => _status = 'Execution access expired.');
      });
      setState(() {
        _busy = false;
        _status = localFallback != null
            ? 'Authorized local execution completed ($localFallback).'
            : output.value.page.complete
                ? 'Authorized execution completed.'
                : 'Authorized execution returned a bounded page.';
      });
    } on Object {
      _releaseDerived();
      if (mounted) {
        setState(() {
          _busy = false;
          _status = 'Authorized execution is unavailable.';
        });
      }
    }
  }

  bool _matchesOutput(
    ResultPageLease page,
    TransformPlanIdentity pipeline,
    QueryPlanIdentity? folded,
  ) {
    if (folded == null) {
      return page.transformPlanIdentity?.pipelineId == pipeline.pipelineId &&
          page.transformPlanIdentity?.revision == pipeline.revision;
    }
    final identity = page.queryPlanIdentity;
    return page.intent == ResultReadIntent.query &&
        page.transformPlanIdentity == null &&
        page.page.complete &&
        identity != null &&
        identity.planId == folded.planId &&
        identity.revision == folded.revision &&
        identity.schemaFingerprint == folded.schemaFingerprint;
  }

  void _watchRevocations(OperationContext context) {
    unawaited(_revocations?.cancel());
    _revocations = widget.results.watchRevocations(context).listen((event) {
      if (_derived.any((ref) => ref.value == event.ref.value)) {
        _revoked = true;
        _releaseDerived();
        if (mounted) {
          setState(() => _status = 'Execution access was revoked.');
        }
      }
    });
  }

  void _releaseDerived() {
    final context = _derivedContext;
    final refs = List<QueryResultRef>.of(_derived);
    _derived.clear();
    _expiry?.cancel();
    _expiry = null;
    _output = null;
    _derivedContext = null;
    unawaited(_revocations?.cancel());
    _revocations = null;
    if (context != null) {
      for (final ref in refs) {
        unawaited(_releaseSafely(ref, context));
      }
    }
  }

  Future<void> _releaseSafely(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    try {
      await widget.results.releaseResult(ref, context);
    } on Object {
      // Revoked and expired results are already hidden by the registry.
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edit M query')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _pipelineId,
          decoration: const InputDecoration(labelText: 'Pipeline ID'),
          enabled: !_busy,
        ),
        const SizedBox(height: 8),
        MEditorPanel(
          initialText: widget.session.text,
          diagnostics: _diagnostics,
          isReadOnly: _busy || _readOnly,
          onChanged: _onChanged,
        ),
        if (widget.sourceAliases.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text(
            'M input aliases available for up to 64 authorized table inputs:',
          ),
          for (final entry in widget.sourceAliases.entries)
            Text('${entry.key} → ${entry.value}'),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: _busy ? null : _compile,
              child: const Text('Validate'),
            ),
            OutlinedButton(
              onPressed: _busy ? null : _open,
              child: const Text('Open saved query'),
            ),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: const Text('Save query'),
            ),
            OutlinedButton(
              onPressed: _busy || widget.session.openedPipeline == null
                  ? null
                  : _execute,
              child: const Text('Execute with current authority'),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_output case final output?) ...[
          const SizedBox(height: 16),
          const Text('Authorized M query output'),
          _buildOutput(output),
        ],
        if (_status case final status?)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(status),
            ),
          ),
      ],
    ),
  );

  Widget _buildOutput(ResultPageLease lease) {
    final batch = lease.page.maskedBatchForErrorAwareProcessing;
    const maxVisibleRows = 100;
    const maxVisibleColumns = 20;
    final columns = batch.columns.take(maxVisibleColumns).toList();
    final rows = batch.rows.take(maxVisibleRows).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (columns.isEmpty)
          const Text('The authorized query returned no columns.')
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: [
                for (final column in columns)
                  DataColumn(label: Text(column.name)),
              ],
              rows: [
                for (final row in rows)
                  DataRow(
                    cells: [
                      for (final value in row.take(columns.length))
                        DataCell(Text(_displayValue(value))),
                    ],
                  ),
              ],
            ),
          ),
        if (batch.rows.length > maxVisibleRows ||
            batch.columns.length > maxVisibleColumns ||
            !lease.page.complete)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Showing at most $maxVisibleRows rows and '
              '$maxVisibleColumns columns from this authorized page.',
            ),
          ),
      ],
    );
  }

  String _displayValue(TypedValue value) => switch (value) {
    NullValue() => 'NULL',
    BooleanValue(:final value) => value ? 'true' : 'false',
    IntegerValue(:final value) => value.toString(),
    DecimalValue(:final value) => value,
    TextValue(:final value) => value,
    DateTimeValue(:final value) => value.toIso8601String(),
    DateOnlyValue(:final value) => value,
    TimeOnlyValue(:final value) => value,
    BinaryValue() => '[binary value]',
  };
}
