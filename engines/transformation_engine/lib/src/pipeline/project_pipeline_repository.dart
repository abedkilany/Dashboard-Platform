import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../operator_protocol.dart';

/// Project-metadata repository for transformation plans.
///
/// Only versioned TransformPlan V2 metadata is written. The adapter uses the
/// StoragePort project revision as the atomic compare-and-swap boundary and
/// preserves unrelated project data, references and model revision.
final class ProjectTransformPipelineRepository
    implements MSourcePipelineRepositoryPort {
  ProjectTransformPipelineRepository({required this.storage});

  static const String storageKey = 'transform.pipelines.v2';
  static const int _maxPipelines = 256;
  static const int _maxMSourceBytes = 64 * 1024;

  final StoragePort storage;

  @override
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(
    String pipelineId,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      _validatePipelineId(pipelineId);
      final projectId = _requireProjectId(context);
      final project = await storage.readProject(projectId, context);
      context.checkActive();
      if (project == null) {
        return _failure('pipeline.projectNotFound');
      }
      if (context.modelRevision != null &&
          context.modelRevision != project.modelRevision) {
        return _failure('pipeline.staleModelRevision');
      }
      final records = _readRecords(project.data[storageKey]);
      final record = records[pipelineId];
      if (record == null) {
        return _failure('pipeline.notFound');
      }
      final plan = TransformPlanV2Codec.decodeObject(record['plan']);
      return EngineResult<StoredTransformPipeline>.success(
        StoredTransformPipeline(
          projectId: projectId,
          pipelineId: pipelineId,
          plan: plan,
          projectRevision: project.revision,
          mSource: _readMSource(record),
        ),
      );
    } on TransformProtocolException catch (error) {
      return _failure(error.code);
    } on OperationCancelled {
      return _failure('pipeline.cancelled');
    } on OperationDeadlineExceeded {
      return _failure('pipeline.deadlineExceeded');
    } on Object {
      return _failure('pipeline.readFailed');
    }
  }

  @override
  Future<EngineResult<StoredTransformPipeline>> savePipeline(
    String pipelineId,
    TransformPlan plan,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  ) => _savePipeline(
    pipelineId,
    plan,
    expectedPipelineRevision,
    expectedProjectRevision,
    context,
    mSource: null,
  );

  @override
  Future<EngineResult<StoredTransformPipeline>> saveMSourcePipeline(
    String pipelineId,
    TransformPlan plan,
    String mSource,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  ) => _savePipeline(
    pipelineId,
    plan,
    expectedPipelineRevision,
    expectedProjectRevision,
    context,
    mSource: mSource,
  );

  Future<EngineResult<StoredTransformPipeline>> _savePipeline(
    String pipelineId,
    TransformPlan plan,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context, {
    required String? mSource,
  }) async {
    try {
      context.checkActive();
      _validatePipelineId(pipelineId);
      if (mSource != null) _validateMSource(mSource);
      if (plan.schemaVersion != 2) {
        return _failure('pipeline.legacyPlanNotPersistable');
      }
      final encodedPlan = TransformPlanV2Codec.encode(plan);
      final projectId = _requireProjectId(context);
      final project = await storage.readProject(projectId, context);
      context.checkActive();
      if (project == null) {
        return _failure('pipeline.projectNotFound');
      }
      if (project.revision != expectedProjectRevision) {
        return _failure('pipeline.staleProjectRevision');
      }
      if (context.modelRevision != null &&
          context.modelRevision != project.modelRevision) {
        return _failure('pipeline.staleModelRevision');
      }

      final records = _readRecords(project.data[storageKey]);
      final existing = records[pipelineId];
      if (expectedPipelineRevision == null) {
        if (existing != null || plan.revision != 0) {
          return _failure('pipeline.createConflict');
        }
      } else {
        if (expectedPipelineRevision < 0 || existing == null) {
          return _failure('pipeline.revisionConflict');
        }
        final currentPlan = TransformPlanV2Codec.decodeObject(existing['plan']);
        if (currentPlan.revision != expectedPipelineRevision ||
            plan.revision != expectedPipelineRevision + 1) {
          return _failure('pipeline.revisionConflict');
        }
      }

      records[pipelineId] = <String, Object?>{
        'pipelineId': pipelineId,
        'plan': jsonDecode(encodedPlan),
        'mSource': mSource,
      };
      if (records.length > _maxPipelines) {
        return _failure('pipeline.countLimit');
      }
      final data = <String, Object?>{
        ...project.data,
        storageKey: <String, Object?>{
          'schemaVersion': 2,
          'pipelines': <Object?>[
            for (final id in records.keys.toList()..sort()) records[id],
          ],
        },
      };
      final write = ProjectWrite(
        id: project.id,
        name: project.name,
        schemaVersion: project.schemaVersion,
        expectedRevision: project.revision,
        modelRevision: project.modelRevision,
        refs: project.refs,
        data: data,
      );
      final saved = await storage.saveProject(write, context);
      context.checkActive();
      if (saved.id != projectId ||
          saved.revision != project.revision + 1 ||
          saved.modelRevision != project.modelRevision) {
        return _failure('pipeline.storageCasUnverified');
      }

      // Re-open through StoragePort to ensure the saved metadata decodes to the
      // same plan. This is a production readback, not a test execution.
      final reopened = await storage.readProject(projectId, context);
      context.checkActive();
      if (reopened == null || reopened.revision != saved.revision) {
        return _failure('pipeline.saveReadbackMismatch');
      }
      final readbackRecord = _readRecords(
        reopened.data[storageKey],
      )[pipelineId];
      if (readbackRecord == null) {
        return _failure('pipeline.saveReadbackMismatch');
      }
      final readbackPlan = TransformPlanV2Codec.decodeObject(
        readbackRecord['plan'],
      );
      if (TransformPlanV2Codec.encode(readbackPlan) != encodedPlan) {
        return _failure('pipeline.saveReadbackMismatch');
      }
      final readbackMSource = _readMSource(readbackRecord);
      if (readbackMSource != mSource) {
        return _failure('pipeline.saveReadbackMismatch');
      }
      return EngineResult<StoredTransformPipeline>.success(
        StoredTransformPipeline(
          projectId: projectId,
          pipelineId: pipelineId,
          plan: readbackPlan,
          projectRevision: reopened.revision,
          mSource: readbackMSource,
        ),
      );
    } on TransformProtocolException catch (error) {
      return _failure(error.code);
    } on OperationCancelled {
      return _failure('pipeline.cancelled');
    } on OperationDeadlineExceeded {
      return _failure('pipeline.deadlineExceeded');
    } on Object {
      // Do not leak storage backend details or project contents.
      return _failure('pipeline.writeFailed');
    }
  }

  static Map<String, Map<String, Object?>> _readRecords(Object? value) {
    if (value == null) return <String, Map<String, Object?>>{};
    final index = _object(value, 'pipelineIndex');
    _exactKeys(index, const {'schemaVersion', 'pipelines'});
    if (index['schemaVersion'] != 2) {
      throw const TransformProtocolException('pipeline.unknownIndexVersion');
    }
    final rawRecords = index['pipelines'];
    if (rawRecords is! List<Object?> || rawRecords.length > _maxPipelines) {
      throw const TransformProtocolException('pipeline.invalidIndex');
    }
    final records = <String, Map<String, Object?>>{};
    for (final raw in rawRecords) {
      final record = _object(raw, 'pipelineRecord');
      if (record.length != 2 && record.length != 3 ||
          record.keys.any(
            (key) => !const {'pipelineId', 'plan', 'mSource'}.contains(key),
          ) ||
          !record.containsKey('pipelineId') ||
          !record.containsKey('plan')) {
        throw const TransformProtocolException('pipeline.invalidFields');
      }
      final id = record['pipelineId'];
      if (id is! String ||
          id.isEmpty ||
          id.length > 256 ||
          id.contains('\u0000')) {
        throw const TransformProtocolException('pipeline.invalidId');
      }
      if (records.containsKey(id)) {
        throw const TransformProtocolException('pipeline.duplicateId');
      }
      final plan = TransformPlanV2Codec.decodeObject(record['plan']);
      if (plan.schemaVersion != 2) {
        throw const TransformProtocolException('pipeline.invalidPlanVersion');
      }
      _readMSource(record);
      records[id] = record;
    }
    return records;
  }

  static Map<String, Object?> _object(Object? value, String field) {
    if (value is! Map<Object?, Object?> ||
        value.keys.any((key) => key is! String)) {
      throw TransformProtocolException('pipeline.invalidObject:$field');
    }
    return value.cast<String, Object?>();
  }

  static void _exactKeys(Map<String, Object?> object, Set<String> expected) {
    if (object.length != expected.length ||
        object.keys.any((key) => !expected.contains(key)) ||
        expected.any((key) => !object.containsKey(key))) {
      throw const TransformProtocolException('pipeline.invalidFields');
    }
  }

  static void _validatePipelineId(String pipelineId) {
    if (pipelineId.isEmpty ||
        pipelineId.length > 256 ||
        pipelineId.contains('\u0000')) {
      throw const TransformProtocolException('pipeline.invalidId');
    }
  }

  static String? _readMSource(Map<String, Object?> record) {
    if (!record.containsKey('mSource') || record['mSource'] == null)
      return null;
    final value = record['mSource'];
    if (value is! String) {
      throw const TransformProtocolException('pipeline.invalidMSource');
    }
    _validateMSource(value);
    return value;
  }

  static void _validateMSource(String value) {
    if (value.contains('\u0000') ||
        utf8.encode(value).length > _maxMSourceBytes) {
      throw const TransformProtocolException('pipeline.invalidMSource');
    }
  }

  static String _requireProjectId(OperationContext context) {
    final projectId = context.projectId;
    if (projectId == null ||
        projectId.isEmpty ||
        projectId.length > 256 ||
        projectId.contains('\u0000')) {
      throw const TransformProtocolException('pipeline.projectRequired');
    }
    return projectId;
  }

  static EngineFailed<StoredTransformPipeline> _failure(String code) =>
      EngineFailed<StoredTransformPipeline>(
        EngineFailure(
          code: code,
          message: 'Transformation pipeline operation could not be completed.',
        ),
      );
}
