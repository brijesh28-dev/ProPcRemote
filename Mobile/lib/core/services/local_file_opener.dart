import 'package:flutter/services.dart';

abstract interface class LocalFileOpenerPort {
  Future<bool> openFile(String path);
}

class MethodChannelFileOpener implements LocalFileOpenerPort {
  static const MethodChannel _channel = MethodChannel('com.propc.remote/files');

  @override
  Future<bool> openFile(String path) async {
    try {
      final ok = await _channel.invokeMethod<bool>('openFile', {'path': path});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}

class FakeLocalFileOpenerPort implements LocalFileOpenerPort {
  final List<String> openedPaths = [];
  bool nextResult;

  FakeLocalFileOpenerPort({this.nextResult = true});

  @override
  Future<bool> openFile(String path) async {
    openedPaths.add(path);
    return nextResult;
  }
}
