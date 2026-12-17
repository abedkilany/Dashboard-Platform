import 'package:dashboard_security_engine/dashboard_security_engine.dart'
    show SecureSecretStore;

import 'native_secure_secret_store.dart';

SecureSecretStore createSecureSecretStore({
  NativeSecureStorageDriver? nativeDriver,
}) {
  if (nativeDriver == null) {
    throw StateError('An OS-protected secure storage driver is required');
  }
  return NativeSecureSecretStore(nativeDriver);
}
