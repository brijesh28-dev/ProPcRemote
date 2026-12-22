import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../security/biometric_auth_service.dart';
import '../security/credential_store.dart';
import '../services/email_launcher_port.dart';
import '../services/local_file_opener.dart';
import '../services/public_downloads_port.dart';

final clockProvider = Provider<Clock>((ref) => const Clock());

final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('Override sharedPreferencesProvider in bootstrap()'),
);

final credentialStoreProvider = Provider<CredentialStore>(
  (ref) => MigratingCredentialStore(
    inner: SecureCredentialStore(),
    prefs: ref.watch(sharedPreferencesProvider),
  ),
);

final biometricAuthProvider = Provider<BiometricAuthPort>(
  (ref) => LocalBiometricAuthService(),
);

final localFileOpenerProvider = Provider<LocalFileOpenerPort>(
  (ref) => MethodChannelFileOpener(),
);

final publicDownloadsPortProvider = Provider<PublicDownloadsPort>(
  (ref) => MethodChannelPublicDownloadsPort(),
);

final emailLauncherProvider = Provider<EmailLauncherPort>(
  (ref) => MethodChannelEmailLauncher(),
);
