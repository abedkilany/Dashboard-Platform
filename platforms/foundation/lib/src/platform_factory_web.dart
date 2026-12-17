import 'package:dashboard_security_engine/dashboard_security_engine.dart'
    show SecureSecretStore;

import 'browser_secure_secret_store.dart';
import 'native_secure_secret_store.dart';

SecureSecretStore createSecureSecretStore({
  NativeSecureStorageDriver? nativeDriver,
}) =>
    const BrowserSecureSecretStore();
