import 'package:dashboard_security_engine/security_engine.dart';

abstract interface class LocalSourcePrivacyAuthority
    implements SourcePrivacyAuthority {
  String get localSourceId;

  bool ownsGeneration(SourceGenerationStamp generation);
}

/// Routes privacy decisions to the authority that owns the matching source
/// generation. Profile-backed provider policies and the encrypted local import
/// owner policy remain independent authorities.
final class ProjectSourcePrivacyRouter implements SourcePrivacyAuthority {
  const ProjectSourcePrivacyRouter({
    required this.profiles,
    required this.localImports,
  });

  final SourcePrivacyAuthority profiles;
  final SourcePrivacyAuthority? localImports;

  SourcePrivacyAuthority _authority(SourceGenerationStamp generation) {
    final local = localImports;
    if (local is LocalSourcePrivacyAuthority &&
        local.localSourceId == generation.sourceId) {
      if (local.ownsGeneration(generation)) return local;
      throw StateError('Local source privacy authority is unavailable.');
    }
    return profiles;
  }

  @override
  Future<SourcePrivacyStamp?> resolveCurrent(
    SourceGenerationStamp generation,
    OperationContext context,
  ) => _authority(generation).resolveCurrent(generation, context);

  @override
  Future<SourcePrivacyAuthorization> authorizeMaterialization(
    SourcePrivacyStamp stamp,
    OperationContext context,
  ) => _authority(stamp.generation).authorizeMaterialization(stamp, context);
}
