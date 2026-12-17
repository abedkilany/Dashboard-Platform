import 'package:dashboard_security_engine/security_engine.dart'
    show SecureSecretStore;

import 'src/native_secure_secret_store.dart';
import 'src/platform_factory.dart'
    if (dart.library.js_interop) 'src/platform_factory_web.dart'
    as platformFactory;

export 'src/native_secure_secret_store.dart'
    show NativeSecureStorageDriver, NativeSecureSecretStore;
export 'src/browser_secure_secret_store.dart'
    show BrowserCredentialStorageUnavailable, BrowserSecureSecretStore;

/// Creates the secure-vault backend selected for the current target.
///
/// Web intentionally rejects persistent source credentials. Native targets
/// require an OS-protected key-store driver; there is no plaintext fallback.
SecureSecretStore createSecureSecretStore({
  NativeSecureStorageDriver? nativeDriver,
}) => platformFactory.createSecureSecretStore(nativeDriver: nativeDriver);
