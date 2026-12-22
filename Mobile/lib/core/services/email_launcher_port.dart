import 'package:flutter/services.dart';

abstract interface class EmailLauncherPort {
  Future<bool> sendEmail({
    required String to,
    required String subject,
    required String body,
  });
}

class MethodChannelEmailLauncher implements EmailLauncherPort {
  static const MethodChannel _channel = MethodChannel('com.propc.remote/share');

  @override
  Future<bool> sendEmail({
    required String to,
    required String subject,
    required String body,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('sendEmail', {
        'to': to,
        'subject': subject,
        'body': body,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}

class FakeEmailLauncherPort implements EmailLauncherPort {
  final List<({String to, String subject, String body})> sent = [];
  bool nextResult;

  FakeEmailLauncherPort({this.nextResult = true});

  @override
  Future<bool> sendEmail({
    required String to,
    required String subject,
    required String body,
  }) async {
    sent.add((to: to, subject: subject, body: body));
    return nextResult;
  }
}
