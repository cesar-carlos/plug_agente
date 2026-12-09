import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Versioned machine-bound ciphertext. Old binaries refuse this format instead
/// of silently writing a user-bound vault after a downgrade.
abstract final class WindowsVaultCodec {
  // wincrypt.h flags not exported by the pinned win32 package.
  static const _localMachine = 0x4;
  static const _uiForbidden = 0x1;
  static final prefix = Uint8List.fromList(ascii.encode('PLUGVAULT2\n'));

  static bool isMachineVault(List<int> bytes) =>
      bytes.length >= prefix.length &&
      List.generate(prefix.length, (i) => bytes[i] == prefix[i]).every((value) => value);

  static Map<String, String> decode(List<int> bytes) {
    final payload = isMachineVault(bytes) ? bytes.sublist(prefix.length) : bytes;
    final dynamic decoded;
    final clear = _transform(payload, protect: false);
    try {
      decoded = jsonDecode(utf8.decode(clear));
    } on FormatException {
      // Parser exceptions can contain plaintext; never let those reach logs.
      throw const FormatException('Secure storage plaintext is invalid.');
    } finally {
      clear.fillRange(0, clear.length, 0);
    }
    if (decoded is! Map || decoded.entries.any((entry) => entry.key is! String || entry.value is! String)) {
      throw const FormatException('Secure storage entries are invalid.');
    }
    return Map<String, String>.from(decoded);
  }

  static Uint8List encode(Map<String, String> entries) => Uint8List.fromList([
        ...prefix,
        ..._transform(utf8.encode(jsonEncode(entries)), protect: true),
      ]);

  static Uint8List _transform(List<int> bytes, {required bool protect}) => using((arena) {
        final input = arena<CRYPT_INTEGER_BLOB>();
        input.ref.cbData = bytes.length;
        input.ref.pbData = arena<Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);
        final output = arena<CRYPT_INTEGER_BLOB>();
        try {
          final result = protect
              ? CryptProtectData(input, null, null, null, _localMachine | _uiForbidden, output)
              : CryptUnprotectData(input, null, null, null, _uiForbidden, output);
          if (!result.value) {
            throw WindowsException(result.error.toHRESULT(), message: 'Secure storage DPAPI operation failed.');
          }
          if (output.ref.pbData.address == 0) {
            throw const FormatException('Secure storage DPAPI returned no data.');
          }
          return Uint8List.fromList(output.ref.pbData.asTypedList(output.ref.cbData));
        } finally {
          input.ref.pbData.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
          if (output.ref.pbData.address != 0) {
            output.ref.pbData.asTypedList(output.ref.cbData).fillRange(0, output.ref.cbData, 0);
            LocalFree(HLOCAL(output.ref.pbData));
          }
        }
      });
}
