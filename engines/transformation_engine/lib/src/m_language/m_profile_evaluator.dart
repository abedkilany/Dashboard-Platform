part of 'm_evaluator.dart';

/// Direct typed F033 path for the bounded Table.Profile columns form.
base mixin _MEvaluatorProfile on _MEvaluatorRuntimeHost {
  Future<MExecutionResult> evaluateProfile({
    required MQuery query,
    required ErrorAwareResultPage authorizedInput,
    required QualityReportTransformationPort qualityReportPort,
    required OperationContext context,
  }) async {
    final profile = _profileCall(query);
    if (profile is MParseDiagnostic) {
      return MExecutionResult.failure(profile);
    }
    final call = profile as MTableCall;
    if (call.args.length != 3 || call.args[0] is! MIdentifier) {
      return _profileFailure('runtime.profileShapeUnsupported', call.span);
    }
    final aliases = <String>{'Source'};
    for (final binding in query.bindings) {
      if (binding.value is MIdentifier) {
        if (!aliases.contains((binding.value as MIdentifier).name)) {
          return _profileFailure('runtime.profileSourceUnsupported', binding.span);
        }
        aliases.add(binding.name);
      } else if (identical(binding.value, call)) {
        if (!aliases.contains((call.args[0] as MIdentifier).name)) {
          return _profileFailure('runtime.profileSourceUnsupported', call.span);
        }
      } else {
        return _profileFailure('runtime.profileShapeUnsupported', binding.span);
      }
    }
    final profileBindings = query.bindings
        .where((binding) => identical(binding.value, call))
        .toList();
    if (profileBindings.length != 1 ||
        profileBindings.single != query.bindings.last ||
        query.result is! MIdentifier ||
        (query.result as MIdentifier).name != profileBindings.single.name) {
      return _profileFailure('runtime.profileMustBeTerminal', call.span);
    }

    final additionalAggregates = call.args[1];
    if (additionalAggregates is! MLiteral ||
        additionalAggregates.kind != MLiteralKind.nullValue) {
      if (additionalAggregates is! MList ||
          additionalAggregates.values.isNotEmpty) {
        return _profileFailure(
          'runtime.profileAdditionalAggregatesUnsupported',
          additionalAggregates.span,
        );
      }
    }
    final selected = call.args[2];
    if (selected is! MList || selected.values.isEmpty) {
      return _profileFailure('runtime.profileColumnsRequired', selected.span);
    }
    final names = <String>[];
    for (final expression in selected.values) {
      if (expression is! MLiteral ||
          expression.kind != MLiteralKind.text) {
        return _profileFailure('runtime.profileColumnNameRequired', expression.span);
      }
      final name = expression.value as String;
      if (names.contains(name)) {
        return _profileFailure('runtime.profileColumnsDuplicate', expression.span);
      }
      names.add(name);
    }
    final inputColumns =
        authorizedInput.maskedBatchForErrorAwareProcessing.columns;
    final columnIds = <ColumnId>[];
    for (final name in names) {
      final matchingColumns =
          inputColumns.where((column) => column.name == name).toList();
      if (matchingColumns.length != 1) {
        return _profileFailure('runtime.profileColumnUnknown', call.span);
      }
      columnIds.add(matchingColumns.single.id);
    }
    try {
      context.checkActive();
      final result = await qualityReportPort.profileErrorAware(
        input: authorizedInput,
        columnIds: columnIds,
        context: context,
      );
      context.checkActive();
      return switch (result) {
        EngineSuccess<QualityReportResult>(:final value) =>
          MExecutionResult.qualityReportSuccess(value),
        EngineFailed<QualityReportResult>(:final failure) =>
          _profileFailure(failure.code, call.span),
      };
    } on OperationCancelled {
      return _profileFailure('runtime.cancelled', call.span);
    } on OperationDeadlineExceeded {
      return _profileFailure('runtime.deadlineExceeded', call.span);
    } on Object {
      return _profileFailure('runtime.qualityReportUnavailable', call.span);
    }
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

  MExecutionResult _profileFailure(
    String code,
    MSourceSpan span,
  ) => MExecutionResult.failure(
    MParseDiagnostic(
      code: code,
      message: 'M quality profiling could not be completed safely.',
      span: span,
    ),
  );
}
