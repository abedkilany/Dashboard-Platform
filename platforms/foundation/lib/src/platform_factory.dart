import 'package:dashboard_security_engine/security_engine.dart'
    show SecureSecretStore;

import 'flutter_secure_storage_driver.dart';
import 'native_secure_secret_store.dart';

SecureSecretStore createSecureSecretStore({
  NativeSecureStorageDriver? nativeDriver,
}) {
  if (nativeDriver == null) {
    return NativeSecureSecretStore(const FlutterSecureStorageDriver());
  }
  return NativeSecureSecretStore(nativeDriver);
}
