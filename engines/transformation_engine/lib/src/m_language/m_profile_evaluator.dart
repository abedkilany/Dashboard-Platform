part of 'm_evaluator.dart';

/// Direct typed F033 path for the bounded Table.Profile columns form.
base mixin _MEvaluatorProfile on _MEvaluatorRuntime {
  static const Set<String> _profilePrecedingOperators = <String>{
    'SelectColumns',
    'RenameColumns',
    'SelectRows',
    'SelectRowsWithErrors',
    'Sort',
    'ReplaceValue',
    'TransformColumnTypes',
    'Distinct',
    'SplitColumn',
    'CombineColumns',
    'Group',
    'Combine',
    'Pivot',
    'Unpivot',
  };

  Future<MExecutionResult> evaluateProfile({
    required MQuery query,
    required ErrorAwareResultPage authorizedInput,
    required QualityReportTransformationPort qualityReportPort,
    required OperationContext context,
  }) async {
    final profileResult = _profileCall(query);
    if (profileResult is MParseDiagnostic) {
      return MExecutionResult.failure(profileResult);
    }
    final call = profileResult as MTableCall;
    if (call.args.isEmpty ||
        call.args.length > 3 ||
        call.args[0] is! MIdentifier) {
      return _profileFailure('runtime.profileShapeUnsupported', call.span);
    }
    final additionalAggregates = call.args.length > 1 ? call.args[1] : null;
    if (additionalAggregates != null &&
        !(additionalAggregates is MLiteral &&
            additionalAggregates.kind == MLiteralKind.nullValue) &&
        !(additionalAggregates is MList &&
            additionalAggregates.values.isEmpty)) {
      return _profileFailure(
        'runtime.profileAdditionalAggregatesUnsupported',
        additionalAggregates.span,
      );
    }

    final explicitColumns = call.args.length == 3 ? call.args[2] : null;
    List<String>? selectedNames;
    if (explicitColumns != null &&
        !(explicitColumns is MLiteral &&
            explicitColumns.kind == MLiteralKind.nullValue)) {
      if (explicitColumns is! MList || explicitColumns.values.isEmpty) {
        return _profileFailure(
          'runtime.profileColumnsShapeUnsupported',
          explicitColumns.span,
        );
      }
      selectedNames = <String>[];
      for (final expression in explicitColumns.values) {
        if (expression is! MLiteral || expression.kind != MLiteralKind.text) {
          return _profileFailure(
            'runtime.profileColumnNameRequired',
            expression.span,
          );
        }
        final name = expression.value as String;
        if (selectedNames.contains(name)) {
          return _profileFailure(
            'runtime.profileColumnsDuplicate',
            expression.span,
          );
        }
        selectedNames.add(name);
      }
    }

    Object profileBindingResult;
    try {
      context.checkActive();
      profileBindingResult = _preflightProfileSequence(query, call);
    } on _MEvaluationFailure catch (error) {
      return MExecutionResult.failure(error.diagnostic);
    } on OperationCancelled {
      return _profileFailure('runtime.cancelled', call.span);
    } on OperationDeadlineExceeded {
      return _profileFailure('runtime.deadlineExceeded', call.span);
    }
    if (profileBindingResult is MParseDiagnostic) {
      return MExecutionResult.failure(profileBindingResult);
    }
    final profileBinding = profileBindingResult as MLetBinding;

    TransformErrorPage profileInput;
    try {
      context.checkActive();
      final sourceBatch = authorizedInput.maskedBatchForErrorAwareProcessing;
      _checkInputBudget(sourceBatch, context);
      final sourcePage = TransformErrorPage(
        batch: sourceBatch,
        issues: <TransformCellIssue>[
          for (final issue in authorizedInput.issues)
            TransformCellIssue(
              rowIndex: issue.rowIndex,
              columnId: issue.columnId,
              code: issue.code,
            ),
        ],
      );
      final environment = <String, MRuntimeValue>{
        'Source': MRuntimeTable(sourcePage),
      };
      for (final binding in query.bindings) {
        context.checkActive();
        if (identical(binding, profileBinding)) break;
        if (binding.value case MIdentifier(:final name)) {
          environment[binding.name] = environment[name]!;
          continue;
        }
        final evaluated = _evaluate(binding.value, environment, context);
        if (evaluated is! MRuntimeTable) {
          return _profileFailure(
            'runtime.profileSourceUnsupported',
            binding.span,
          );
        }
        environment[binding.name] = evaluated;
      }
      final sourceName = (call.args[0] as MIdentifier).name;
      final table = environment[sourceName];
      if (table is! MRuntimeTable) {
        return _profileFailure('runtime.profileSourceUnsupported', call.span);
      }
      profileInput = table.page;
    } on _MEvaluationFailure catch (error) {
      return MExecutionResult.failure(error.diagnostic);
    } on OperationCancelled {
      return _profileFailure('runtime.cancelled', call.span);
    } on OperationDeadlineExceeded {
      return _profileFailure('runtime.deadlineExceeded', call.span);
    } on Object {
      return _profileFailure('runtime.operatorFailure', call.span);
    }

    final columns = profileInput.batch.columns;
    final columnIds = <ColumnId>[];
    if (selectedNames == null) {
      columnIds.addAll(columns.map((column) => column.id));
    } else {
      for (final name in selectedNames) {
        final matching = columns
            .where((column) => column.name == name)
            .toList();
        if (matching.length != 1) {
          return _profileFailure('runtime.profileColumnUnknown', call.span);
        }
        columnIds.add(matching.single.id);
      }
    }
    try {
      context.checkActive();
      final result = await qualityReportPort.profileErrorAware(
        input: ErrorAwareResultPage(
          maskedBatch: profileInput.batch,
          issues: <ResultCellIssue>[
            for (final issue in profileInput.issues)
              ResultCellIssue(
                rowIndex: issue.rowIndex,
                columnId: issue.columnId,
                code: issue.code,
              ),
          ],
        ),
        columnIds: columnIds,
        context: context,
      );
      context.checkActive();
      return switch (result) {
        EngineSuccess<QualityReportResult>(:final value) =>
          MExecutionResult.qualityReportSuccess(value),
        EngineFailed<QualityReportResult>(:final failure) => _profileFailure(
          failure.code,
          call.span,
        ),
      };
    } on OperationCancelled {
      return _profileFailure('runtime.cancelled', call.span);
    } on OperationDeadlineExceeded {
      return _profileFailure('runtime.deadlineExceeded', call.span);
    } on Object {
      return _profileFailure('runtime.qualityReportUnavailable', call.span);
    }
  }

  Object _preflightProfileSequence(MQuery query, MTableCall profile) {
    final matches = query.bindings
        .where((binding) => identical(binding.value, profile))
        .toList();
    if (matches.length != 1 ||
        matches.single != query.bindings.last ||
        query.result is! MIdentifier ||
        (query.result as MIdentifier).name != matches.single.name) {
      return _profileFailure(
        'runtime.profileMustBeTerminal',
        profile.span,
      ).diagnostic!;
    }
    final known = <String>{'Source'};
    var calls = 0;
    for (final binding in query.bindings) {
      if (identical(binding, matches.single)) {
        calls++;
        if (calls > 256) {
          return _profileFailure(
            'runtime.operatorLimit',
            binding.span,
          ).diagnostic!;
        }
        final source = profile.args.first as MIdentifier;
        if (!known.contains(source.name)) {
          return _profileFailure(
            'runtime.profileSourceUnsupported',
            source.span,
          ).diagnostic!;
        }
        continue;
      }
      switch (binding.value) {
        case MIdentifier(:final name):
          if (!known.contains(name)) {
            return _profileFailure(
              'runtime.identifierUnknown',
              binding.value.span,
            ).diagnostic!;
          }
          known.add(binding.name);
          break;
        case MTableCall(:final function):
          if (!_profilePrecedingOperators.contains(function)) {
            return _profileFailure(
              'runtime.profileResolverOperatorUnsupported',
              binding.value.span,
            ).diagnostic!;
          }
          _validateExecutableShape(
            binding.value,
            allowEach: false,
            onCall: () {
              calls++;
              if (calls > 256) {
                _fail(
                  'runtime.operatorLimit',
                  'M query exceeds the operator-call limit.',
                  binding.span,
                );
              }
            },
          );
          final references = _validateProfileReferences(binding.value, known);
          if (references != null) return references;
          known.add(binding.name);
          break;
        default:
          return _profileFailure(
            'runtime.profileShapeUnsupported',
            binding.span,
          ).diagnostic!;
      }
    }
    return matches.single;
  }

  MParseDiagnostic? _validateProfileReferences(
    MExpression expression,
    Set<String> known,
  ) {
    MParseDiagnostic? fail(MSourceSpan span) =>
        _profileFailure('runtime.identifierUnknown', span).diagnostic;
    switch (expression) {
      case MIdentifier(:final name, :final span):
        if (!known.contains(name) && !_isBuiltInIdentifier(name))
          return fail(span);
        break;
      case MTableCall(:final args):
        for (final argument in args) {
          final diagnostic = _validateProfileReferences(argument, known);
          if (diagnostic != null) return diagnostic;
        }
        break;
      case MFunctionCall(:final args):
        for (final argument in args) {
          final diagnostic = _validateProfileReferences(argument, known);
          if (diagnostic != null) return diagnostic;
        }
        break;
      case MList(:final values):
        for (final value in values) {
          final diagnostic = _validateProfileReferences(value, known);
          if (diagnostic != null) return diagnostic;
        }
        break;
      case MRecord(:final fields):
        for (final field in fields) {
          final diagnostic = _validateProfileReferences(field.value, known);
          if (diagnostic != null) return diagnostic;
        }
        break;
      case MEach(:final body):
        return _validateProfileReferences(body, known);
      case MBinary(:final left, :final right):
        final leftDiagnostic = _validateProfileReferences(left, known);
        if (leftDiagnostic != null) return leftDiagnostic;
        return _validateProfileReferences(right, known);
      case MUnary(:final operand):
        return _validateProfileReferences(operand, known);
      case MLiteral() || MFieldReference():
        break;
    }
    return null;
  }

  Object _profileCall(MQuery query) {
    final profileBindings = query.bindings
        .where(
          (binding) =>
              binding.value is MTableCall &&
              (binding.value as MTableCall).function == 'Profile',
        )
        .toList();
    if (profileBindings.length != 1) {
      return _profileFailure(
        'runtime.profileCallRequired',
        query.result.span,
      ).diagnostic!;
    }
    return profileBindings.single.value as MTableCall;
  }

  MExecutionResult _profileFailure(String code, MSourceSpan span) =>
      MExecutionResult.failure(
        MParseDiagnostic(
          code: code,
          message: 'M quality profiling could not be completed safely.',
          span: span,
        ),
      );
}
