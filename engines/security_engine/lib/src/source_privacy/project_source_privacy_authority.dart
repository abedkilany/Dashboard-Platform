import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'source_privacy_policy.dart';

typedef AuthorizePrivacyPolicyWrite = Future<bool> Function(
  SourceGenerationStamp generation,
  OperationContext context,
);

/// A project-owned policy and the identities explicitly allowed to materialize it.
final class ProjectSourcePrivacyRule {
  ProjectSourcePrivacyRule({
    required this.generation,
    required this.label,
    required this.purposeId,
    required this.audienceId,
    required Iterable<({String principalId, String roleId})> readers,
    required this.revision,
  }) : readers = List.unmodifiable(readers);

  final SourceGenerationStamp generation;
  final SourcePrivacyLabel label;
  final String purposeId;
  final String audienceId;
  final List<({String principalId, String roleId})> readers;
  final int revision;

  SourcePrivacyStamp get stamp => SourcePrivacyStamp(
    generation: generation,
    label: label,
    policyRevision: revision,
    labelRevision: revision,
    purposeId: purposeId,
    audienceId: audienceId,
    evidenceId: base64Url.encode(
      utf8.encode(
        jsonEncode([
          generation.projectId,
          generation.profileId,
          generation.incarnationId,
          generation.profileRevision,
          generation.sourceId,
          revision,
        ]),
      ),
    ),
  );
}

/// Reads current rules from project storage and checks the current profile on
/// every decision. An empty reader list revokes materialization.
final class ProjectSourcePrivacyAuthority implements SourcePrivacyAuthority {
  const ProjectSourcePrivacyAuthority({
    required this.storage,
    required this.profiles,
    required this.authorizeWrite,
  });

  static const _key = 'security.sourcePrivacy.v1';
  final StoragePort storage;
  final ConnectionProfilePort profiles;
  final AuthorizePrivacyPolicyWrite authorizeWrite;

  bool _id(String value) =>
      value.isNotEmpty && value.length <= 256 && !value.contains('\u0000');

  bool _scope(SourceGenerationStamp generation, OperationContext context) =>
      context.projectId == generation.projectId &&
      _id(generation.projectId) &&
      _id(generation.profileId) &&
      isValidProfileIncarnationId(generation.incarnationId) &&
      generation.profileRevision > 0 &&
      generation.sourceId != null &&
      _id(generation.sourceId!) &&
      context.sourceScope.contains(generation.sourceId) &&
      (context.principalId != null && _id(context.principalId!)) &&
      (context.roleId != null && _id(context.roleId!));

  Future<bool> _currentProfile(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    context.checkActive();
    final profile = await profiles.getById(generation.profileId, context);
    context.checkActive();
    return profile != null &&
        profile.projectId == generation.projectId &&
        profile.id == generation.profileId &&
        profile.incarnationId == generation.incarnationId &&
        profile.revision == generation.profileRevision;
  }

  List<ProjectSourcePrivacyRule> _read(ProjectDocument document) {
    if (document.schemaVersion != 1)
      throw const FormatException('Unknown project schema');
    if (!document.data.containsKey(_key)) return [];
    final raw = document.data[_key];
    if (raw is! Map || raw['version'] != 1 || raw['rules'] is! List) {
      throw const FormatException('Invalid privacy policy');
    }
    final rules = raw['rules'] as List;
    if (rules.length > 1024)
      throw const FormatException('Privacy policy limit');
    final result = <ProjectSourcePrivacyRule>[];
    final sources = <String>{};
    for (final item in rules) {
      if (item is! Map ||
          item['profile'] is! String ||
          item['incarnation'] is! String ||
          item['profileRevision'] is! int ||
          item['source'] is! String ||
          item['revision'] is! int ||
          item['label'] is! String ||
          item['purpose'] is! String ||
          item['audience'] is! String ||
          item['readers'] is! List) {
        throw const FormatException('Invalid privacy rule');
      }
      final label = SourcePrivacyLabel.values.where(
        (v) => v.name == item['label'],
      );
      if (label.length != 1 || label.single == SourcePrivacyLabel.unknown) {
        throw const FormatException('Invalid privacy label');
      }
      final readers = <({String principalId, String roleId})>[];
      for (final reader in item['readers'] as List) {
        if (reader is! Map ||
            reader['principal'] is! String ||
            reader['role'] is! String) {
          throw const FormatException('Invalid privacy reader');
        }
        readers.add((
          principalId: reader['principal'] as String,
          roleId: reader['role'] as String,
        ));
      }
      final rule = ProjectSourcePrivacyRule(
        generation: SourceGenerationStamp(
          projectId: document.id,
          profileId: item['profile'] as String,
          incarnationId: item['incarnation'] as String,
          profileRevision: item['profileRevision'] as int,
          sourceId: item['source'] as String,
        ),
        label: label.single,
        purposeId: item['purpose'] as String,
        audienceId: item['audience'] as String,
        readers: readers,
        revision: item['revision'] as int,
      );
      if (!_valid(rule) || !sources.add(rule.generation.sourceId!)) {
        throw const FormatException('Invalid or duplicate privacy rule');
      }
      result.add(rule);
    }
    return result;
  }

  bool _valid(ProjectSourcePrivacyRule rule) {
    try {
      validateResolvedGeneration(rule.generation);
      return _id(rule.generation.profileId) &&
          _id(rule.generation.sourceId!) &&
          rule.revision > 0 &&
          rule.label != SourcePrivacyLabel.unknown &&
          _id(rule.purposeId) &&
          _id(rule.audienceId) &&
          rule.readers.length <= 256 &&
          rule.readers.toSet().length == rule.readers.length &&
          rule.readers.every((r) => _id(r.principalId) && _id(r.roleId));
    } on Object {
      return false;
    }
  }

  Map<String, Object?> _encode(ProjectSourcePrivacyRule rule) => {
    'profile': rule.generation.profileId,
    'incarnation': rule.generation.incarnationId,
    'profileRevision': rule.generation.profileRevision,
    'source': rule.generation.sourceId,
    'revision': rule.revision,
    'label': rule.label.name,
    'purpose': rule.purposeId,
    'audience': rule.audienceId,
    'readers': [
      for (final r in rule.readers)
        {'principal': r.principalId, 'role': r.roleId},
    ],
  };

  Future<ProjectSourcePrivacyRule?> _resolve(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    context.checkActive();
    if (!_scope(generation, context) ||
        !await _currentProfile(generation, context))
      return null;
    final document = await storage.readProject(generation.projectId, context);
    context.checkActive();
    if (document == null || document.id != generation.projectId) return null;
    final matches = _read(document).where((r) => r.generation == generation);
    if (matches.length != 1 || !await _currentProfile(generation, context))
      return null;
    return matches.single;
  }

  @override
  Future<SourcePrivacyStamp?> resolveCurrent(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    try {
      final rule = await _resolve(generation, context);
      if (rule == null || !_reader(rule, context)) return null;
      return rule.stamp;
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on Object {
      return null;
    }
  }

  bool _reader(ProjectSourcePrivacyRule rule, OperationContext context) => rule
      .readers
      .contains((principalId: context.principalId, roleId: context.roleId));

  @override
  Future<SourcePrivacyAuthorization> authorizeMaterialization(
    SourcePrivacyStamp stamp,
    OperationContext context,
  ) async {
    try {
      final rule = await _resolve(stamp.generation, context);
      if (rule == null)
        return const SourcePrivacyAuthorization(
          state: SourcePrivacyAuthorizationState.unknown,
          evidenceId: '',
          policyRevision: 0,
        );
      final current = rule.stamp;
      final granted =
          _reader(rule, context) &&
          current.label == stamp.label &&
          current.policyRevision == stamp.policyRevision &&
          current.labelRevision == stamp.labelRevision &&
          current.purposeId == stamp.purposeId &&
          current.audienceId == stamp.audienceId &&
          current.evidenceId == stamp.evidenceId;
      return SourcePrivacyAuthorization(
        state: granted
            ? SourcePrivacyAuthorizationState.granted
            : SourcePrivacyAuthorizationState.denied,
        evidenceId: granted ? current.evidenceId : '',
        policyRevision: current.policyRevision,
      );
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on Object {
      return const SourcePrivacyAuthorization(
        state: SourcePrivacyAuthorizationState.unknown,
        evidenceId: '',
        policyRevision: 0,
      );
    }
  }

  /// The caller must supply both revisions. Null creates a new source rule.
  /// A changed generation requires an explicit replacement of the old revision.
  Future<void> save({
    required ProjectSourcePrivacyRule rule,
    required int? expectedRuleRevision,
    required int expectedProjectRevision,
    required OperationContext context,
  }) async {
    context.checkActive();
    if (!_valid(rule) ||
        !_scope(rule.generation, context) ||
        rule.revision != (expectedRuleRevision ?? 0) + 1 ||
        !await authorizeWrite(rule.generation, context) ||
        !await _currentProfile(rule.generation, context)) {
      throw StateError('Privacy policy write denied.');
    }
    final document = await storage.readProject(
      rule.generation.projectId,
      context,
    );
    context.checkActive();
    if (document == null ||
        document.id != rule.generation.projectId ||
        document.revision != expectedProjectRevision) {
      throw StateError('Privacy policy project revision changed.');
    }
    final rules = _read(document);
    final index = rules.indexWhere(
      (r) => r.generation.sourceId == rule.generation.sourceId,
    );
    if ((index < 0 ? null : rules[index].revision) != expectedRuleRevision) {
      throw StateError('Privacy policy revision changed.');
    }
    if (index < 0) {
      rules.add(rule);
    } else {
      rules[index] = rule;
    }
    if (rules.length > 1024) throw StateError('Privacy policy limit exceeded.');
    final data = Map<String, Object?>.of(document.data)
      ..[_key] = {
        'version': 1,
        'rules': [for (final r in rules) _encode(r)],
      };
    context.checkActive();
    if (!await authorizeWrite(rule.generation, context) ||
        !await _currentProfile(rule.generation, context)) {
      throw StateError('Privacy policy write authority changed.');
    }
    await storage.saveProject(
      ProjectWrite(
        id: document.id,
        name: document.name,
        schemaVersion: document.schemaVersion,
        expectedRevision: document.revision,
        data: data,
        modelRevision: document.modelRevision,
        refs: document.refs,
      ),
      context,
    );
  }
}
