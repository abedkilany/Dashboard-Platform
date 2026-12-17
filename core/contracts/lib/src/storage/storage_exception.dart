enum StorageErrorCode {
  notFound,
  alreadyExists,
  revisionConflict,
  unsupportedSchema,
  invalidDocument,
  unavailable,
  cancelled,
}

final class StorageException implements Exception {
  const StorageException(this.code, this.message);
  final StorageErrorCode code;
  final String message;
  @override
  String toString() => 'StorageException(${code.name}): $message';
}
