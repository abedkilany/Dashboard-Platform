part of 'm_transform_plan_compiler.dart';

mixin _MTransformPlanJoinLowering on _MTransformPlanValues {
  Map<String, Map<String, ColumnId>> get sourceColumnIdsByName;
  Map<String, Map<String, String>> get sourceLogicalTypesByName;

  Object _compileNestedJoinExpansion(
    MLetBinding joinBinding,
    MLetBinding expansionBinding,
    Map<String, TransformInputRef> refs,
    Set<String> reservedBindingNames,
  ) {
    final join = joinBinding.value as MTableCall;
    final expansion = expansionBinding.value as MTableCall;
    final joinArgs = join.args;
    final expandArgs = expansion.args;
    if (joinArgs.length < 5 ||
        joinArgs.length > 6 ||
        joinArgs[0] is! MIdentifier ||
        joinArgs[1] is! MList ||
        joinArgs[2] is! MIdentifier ||
        joinArgs[3] is! MList ||
        joinArgs[4] is! MLiteral ||
        (joinArgs[4] as MLiteral).kind != MLiteralKind.text) {
      return MTransformPlanCompiler._failure(
        'm.compileNestedJoinShapeUnsupported',
        join.span,
      );
    }
    if (expandArgs.length < 3 ||
        expandArgs.length > 4 ||
        expandArgs[0] is! MIdentifier ||
        (expandArgs[0] as MIdentifier).name != joinBinding.name ||
        expandArgs[1] is! MLiteral ||
        (expandArgs[1] as MLiteral).kind != MLiteralKind.text ||
        expandArgs[2] is! MList ||
        (expandArgs.length == 4 && expandArgs[3] is! MList)) {
      return MTransformPlanCompiler._failure(
        'm.compileExpandTableShapeUnsupported',
        expansion.span,
      );
    }
    final nestedName = (joinArgs[4] as MLiteral).value as String;
    if (nestedName.isEmpty || nestedName.length > 256) {
      return MTransformPlanCompiler._failure(
        'm.compileNestedJoinNameInvalid',
        join.span,
      );
    }
    if ((expandArgs[1] as MLiteral).value != nestedName) {
      return MTransformPlanCompiler._failure(
        'm.compileExpandNestedColumnMismatch',
        expansion.span,
      );
    }
    final kindName = joinArgs.length == 6
        ? (joinArgs[5] is MIdentifier ? (joinArgs[5] as MIdentifier).name : '')
        : 'JoinKind.LeftOuter';
    final kind = switch (kindName) {
      'JoinKind.Inner' => 'inner',
      'JoinKind.LeftOuter' => 'left',
      'JoinKind.RightOuter' => 'right',
      'JoinKind.FullOuter' => 'full',
      _ => null,
    };
    if (kind == null) {
      return MTransformPlanCompiler._failure(
        'm.compileNestedJoinKindUnsupported',
        join.span,
      );
    }
    final leftName = (joinArgs[0] as MIdentifier).name;
    final rightName = (joinArgs[2] as MIdentifier).name;
    final leftRef = refs[leftName];
    final rightRef = refs[rightName];
    if (leftRef == null ||
        rightRef == null ||
        leftRef.kind != TransformInputKind.source ||
        rightRef.kind != TransformInputKind.source ||
        !sourceColumnIdsByName.containsKey(leftRef.id) ||
        !sourceColumnIdsByName.containsKey(rightRef.id)) {
      return MTransformPlanCompiler._failure(
        'm.compileNestedJoinSourceUnsupported',
        join.span,
      );
    }
    final leftSchema = sourceColumnIdsByName[leftRef.id]!;
    final rightSchema = sourceColumnIdsByName[rightRef.id]!;
    if (leftSchema.values.toSet().length != leftSchema.length ||
        rightSchema.values.toSet().length != rightSchema.length) {
      return MTransformPlanCompiler._failure(
        'm.compileNestedJoinSchemaInvalid',
        join.span,
      );
    }
    if (leftSchema.containsKey(nestedName)) {
      return MTransformPlanCompiler._failure(
        'm.compileNestedJoinNameCollision',
        join.span,
      );
    }
    final leftKeys = _sourceColumnIds(
      leftRef.id,
      _stringList(joinArgs[1]),
      join.span,
    );
    if (leftKeys is MPlanCompilationResult) return leftKeys;
    final rightKeys = _sourceColumnIds(
      rightRef.id,
      _stringList(joinArgs[3]),
      join.span,
    );
    if (rightKeys is MPlanCompilationResult) return rightKeys;
    final leftKeyIds = leftKeys as List<String>;
    final rightKeyIds = rightKeys as List<String>;
    if (leftKeyIds.length != rightKeyIds.length ||
        leftKeyIds.toSet().length != leftKeyIds.length ||
        rightKeyIds.toSet().length != rightKeyIds.length) {
      return MTransformPlanCompiler._failure(
        'm.compileNestedJoinKeysInvalid',
        join.span,
      );
    }
    final leftTypes = sourceLogicalTypesByName[leftRef.id] ?? const {};
    final rightTypes = sourceLogicalTypesByName[rightRef.id] ?? const {};
    final leftKeyNames = _stringList(joinArgs[1]);
    final rightKeyNames = _stringList(joinArgs[3]);
    for (var index = 0; index < leftKeyNames.length; index++) {
      final leftType = leftTypes[leftKeyNames[index]];
      final rightType = rightTypes[rightKeyNames[index]];
      if (leftType == null ||
          rightType == null ||
          !(leftType == rightType ||
              (leftType == 'integer' && rightType == 'decimal') ||
              (leftType == 'decimal' && rightType == 'integer'))) {
        return MTransformPlanCompiler._failure(
          'm.compileNestedJoinKeyTypeUnsupported',
          join.span,
        );
      }
    }
    final expandedRightNames = _stringList(expandArgs[2]);
    if (expandedRightNames.toSet().length != expandedRightNames.length ||
        expandedRightNames.any((name) => !rightSchema.containsKey(name))) {
      return MTransformPlanCompiler._failure(
        'm.compileExpandColumnsInvalid',
        expansion.span,
      );
    }
    final outputNames = expandArgs.length == 4
        ? _stringList(expandArgs[3])
        : expandedRightNames;
    if (outputNames.length != expandedRightNames.length ||
        outputNames.toSet().length != outputNames.length) {
      return MTransformPlanCompiler._failure(
        'm.compileExpandOutputNamesInvalid',
        expansion.span,
      );
    }
    final leftNames = leftSchema.keys.toSet();
    if (outputNames.any(leftNames.contains)) {
      return MTransformPlanCompiler._failure(
        'm.compileExpandOutputCollision',
        expansion.span,
      );
    }
    final prefix = 'right.';
    final joinRightIds = <String, String>{};
    final usedIds = leftSchema.values.toSet();
    for (final entry in rightSchema.entries) {
      var id = 'join:right:${entry.value}';
      var suffix = 2;
      while (!usedIds.add(id)) {
        id = 'join:right:${entry.value}:$suffix';
        suffix++;
      }
      joinRightIds[entry.key] = id;
    }
    final joined = _step(
      joinBinding.name,
      'nestedJoin',
      {
        'leftKeyIds': _textList(leftKeyIds),
        'rightKeyIds': _textList(rightKeyIds),
        'kind': _text(kind),
        'maxOutputRows': _integer(100000),
        'maxFanoutPerLeftRow': _integer(1000),
        'nullsEqual': _boolean(true),
        'rightNamePrefix': _text(prefix),
      },
      leftRef,
      additionalInputs: [rightRef],
    );
    final projectedIds = <String>[
      ...leftSchema.values,
      for (final name in expandedRightNames) joinRightIds[name]!,
    ];
    final selectId = _derivedStepId(
      expansionBinding.name,
      'select',
      refs,
      reservedBindingNames,
    );
    final selected = _step(selectId, 'selectColumns', {
      'columnIds': _textList(projectedIds),
    }, TransformInputRef(kind: TransformInputKind.step, id: joined.id));
    final renames = <String, TransformArgument>{};
    for (var index = 0; index < expandedRightNames.length; index++) {
      renames[joinRightIds[expandedRightNames[index]]!] = _text(
        outputNames[index],
      );
    }
    final renamed = _step(expansionBinding.name, 'renameColumns', {
      'renames': RecordTransformArgument(renames),
    }, TransformInputRef(kind: TransformInputKind.step, id: selected.id));
    final columns = _MCompileColumns([
      for (final column in leftSchema.entries)
        (id: column.value, name: column.key, type: leftTypes[column.key]),
      for (var index = 0; index < expandedRightNames.length; index++)
        (
          id: joinRightIds[expandedRightNames[index]]!,
          name: outputNames[index],
          type: rightTypes[expandedRightNames[index]],
        ),
    ]);
    return (<TransformStep>[joined, selected, renamed], columns);
  }

  Object _sourceColumnIds(
    String sourceName,
    List<String> names,
    MSourceSpan span,
  ) {
    final columns = sourceColumnIdsByName[sourceName];
    if (columns == null ||
        names.isEmpty ||
        names.toSet().length != names.length ||
        names.any((name) => columns[name] == null || columns[name]!.isEmpty)) {
      return MTransformPlanCompiler._failure(
        'm.compileUnknownJoinColumn',
        span,
      );
    }
    return <String>[for (final name in names) columns[name]!];
  }
}
