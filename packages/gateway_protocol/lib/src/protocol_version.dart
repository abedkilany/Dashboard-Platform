/// Protocol versions are explicit; unknown major versions must fail closed.
final class ProtocolVersion {
  const ProtocolVersion(this.major, this.minor);
  final int major;
  final int minor;
  static const current = ProtocolVersion(1, 0);
  bool isCompatibleWith(ProtocolVersion peer) => major == peer.major;
  @override
  String toString() => '$major.$minor';
}
