import 'package:local_auth/local_auth.dart';

abstract interface class BiometricAuthPort {
  Future<bool> isSupported();
  Future<bool> authenticate({required String reason});
}

class LocalBiometricAuthService implements BiometricAuthPort {
  final LocalAuthentication _auth;

  LocalBiometricAuthService({LocalAuthentication? auth})
      : _auth = auth ?? LocalAuthentication();

  @override
  Future<bool> isSupported() async {
    try {
      final canCheck = await _auth.canCheckBiometrics;
      final isSupported = await _auth.isDeviceSupported();
      return canCheck || isSupported;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> authenticate({required String reason}) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        persistAcrossBackgrounding: true,
      );
    } on LocalAuthException {
      return false;
    } catch (_) {
      return false;
    }
  }
}

class FakeBiometricAuthPort implements BiometricAuthPort {
  bool supported;
  bool nextResult;
  int callCount = 0;

  FakeBiometricAuthPort({this.supported = true, this.nextResult = true});

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<bool> authenticate({required String reason}) async {
    callCount++;
    return nextResult;
  }
}
