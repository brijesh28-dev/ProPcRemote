import 'package:flutter/services.dart';

const _bulk = MethodChannel('com.propc.remote/bulk');

Future<Uint8List> androidBulkCipher(
  bool encrypt,
  Uint8List key,
  Uint8List nonce,
  Uint8List aad,
  Uint8List data,
) async {
  try {
    return (await _bulk.invokeMethod<Uint8List>(
      encrypt ? 'encrypt' : 'decrypt',
      {'key': key, 'nonce': nonce, 'aad': aad, 'data': data},
    ))!;
  } finally {
    key.fillRange(0, key.length, 0);
  }
}
