import '../operation/operation_context.dart';
import '../profiles/connection_profile.dart';
import '../security/source_invalidation.dart';
import 'engine_contract.dart';
import 'read_authority_contracts.dart';

/// One approved certificate pin for one specific connection attempt. The
/// certificate is public identity material, not a password or a private key.
/// Only the injected consent authority may authorize its use.
final class TlsCertificatePin {
  TlsCertificatePin({
    required this.consentId,
    required this.generation,
    required this.principalId,
    required this.host,
    required this.port,
    required this.sha256,
    required List<int> certificateDer,
    required this.approvedAt,
    required this.expiresAt,
  }) : certificateDer = List<int>.unmodifiable(certificateDer.take(16385)) {
    validateAuthorityReference(consentId);
    validateResolvedGeneration(generation);
    if (principalId.isEmpty ||
        host.isEmpty ||
        host.length > 253 ||
        port < 1 ||
        port > 65535 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256) ||
        this.certificateDer.isEmpty ||
        this.certificateDer.length > 16384 ||
        this.certificateDer.any((byte) => byte < 0 || byte > 255) ||
        !expiresAt.isAfter(approvedAt) ||
        expiresAt.difference(approvedAt) > const Duration(minutes: 5)) {
      throw ArgumentError('Invalid scoped TLS certificate pin.');
    }
  }

  final String consentId;
  final SourceGenerationStamp generation;
  final String principalId;
  final String host;
  final int port;
  final String sha256;
  final List<int> certificateDer;
  final DateTime approvedAt;
  final DateTime expiresAt;
}

/// Trusted consent port: require explicit confirmation of an independently
/// supplied certificate/fingerprint, exact endpoint/profile generation and
/// principal, record audit before return, consume the grant once, and return
/// failure with no pin on unknown/expired/revoked consent. Never trust a
/// caller-created pin or automatically accept a presented invalid certificate.
abstract interface class TlsCertificateConsentPort {
  Future<EngineResult<TlsCertificatePin>> consumeApprovedPin(
    ConnectionProfile profile,
    OperationContext context,
  );
}
