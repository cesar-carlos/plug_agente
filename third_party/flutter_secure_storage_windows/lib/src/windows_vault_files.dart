import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_secure_storage_windows/src/windows_vault_codec.dart';
import 'package:path/path.dart' as path;
import 'package:win32/win32.dart';

typedef _SidToString = int Function(Pointer, Pointer<Pointer<Utf16>>);
typedef _ParseDescriptor = int Function(Pointer<Utf16>, int, Pointer<Pointer>, Pointer<Uint32>);
typedef _DescribeDescriptor = int Function(Pointer, int, int, Pointer<Pointer<Utf16>>, Pointer<Uint32>);
typedef _GetSecurity = int Function(
  Pointer,
  int,
  int,
  Pointer<Pointer>,
  Pointer<Pointer>,
  Pointer<Pointer>,
  Pointer<Pointer>,
  Pointer<Pointer>,
);

enum _VaultInitialization { absent, prepared, committed }

/// File confidentiality is mandatory for machine DPAPI: only the current SID
/// and SYSTEM receive access. Never infer identity from environment variables.
abstract final class WindowsVaultFiles {
  static final List<int> _initializationBytes = ascii.encode('Plug Agente vault initialized v2\n');
  static final List<int> _committedBytes = ascii.encode('Plug Agente vault initialized v2:committed\n');
  static final _advapi = DynamicLibrary.open('advapi32.dll');
  static final _SidToString _sidToString =
      _advapi.lookupFunction<Int32 Function(Pointer, Pointer<Pointer<Utf16>>), _SidToString>('ConvertSidToStringSidW');
  static final _ParseDescriptor _parseDescriptor = _advapi
      .lookupFunction<Int32 Function(Pointer<Utf16>, Uint32, Pointer<Pointer>, Pointer<Uint32>), _ParseDescriptor>(
    'ConvertStringSecurityDescriptorToSecurityDescriptorW',
  );
  static final _DescribeDescriptor _describe = _advapi.lookupFunction<
      Int32 Function(Pointer, Uint32, Uint32, Pointer<Pointer<Utf16>>, Pointer<Uint32>), _DescribeDescriptor>(
    'ConvertSecurityDescriptorToStringSecurityDescriptorW',
  );
  static final _GetSecurity _getSecurity = _advapi.lookupFunction<
      Uint32 Function(
        Pointer,
        Int32,
        Uint32,
        Pointer<Pointer>,
        Pointer<Pointer>,
        Pointer<Pointer>,
        Pointer<Pointer>,
        Pointer<Pointer>,
      ),
      _GetSecurity>('GetSecurityInfo');

  static String _sid(Pointer pointer) => using((arena) {
        final text = arena<Pointer<Utf16>>();
        if (_sidToString(pointer, text) == 0) _fail('Cannot resolve vault owner SID.');
        try {
          return text.value.toDartString();
        } finally {
          LocalFree(HLOCAL(text.value));
        }
      });

  static String get currentSid => using((arena) {
        final token = arena<Pointer>();
        final opened = OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, token);
        if (!opened.value) _fail('Cannot read vault owner token.');
        final handle = HANDLE(token.value);
        try {
          final size = arena<Uint32>();
          GetTokenInformation(handle, TokenUser, nullptr, 0, size);
          if (size.value == 0) _fail('Cannot size vault owner token.');
          final information = arena<Uint8>(size.value);
          if (!GetTokenInformation(handle, TokenUser, information, size.value, size).value) {
            _fail('Cannot read vault owner identity.');
          }
          // TOKEN_USER starts with SID_AND_ATTRIBUTES, whose first member is PSID.
          return _sid(information.cast<Pointer>().value);
        } finally {
          CloseHandle(handle);
        }
      });

  static String _describeDacl(Pointer descriptor) => using((arena) {
        final text = arena<Pointer<Utf16>>();
        if (_describe(descriptor, 1, 4, text, nullptr) == 0) _fail('Cannot inspect vault DACL.');
        try {
          return text.value.toDartString();
        } finally {
          LocalFree(HLOCAL(text.value));
        }
      });

  static T _withDescriptor<T>(T Function(Pointer descriptor, String sid) action) => using((arena) {
        final sid = currentSid;
        final output = arena<Pointer>();
        final sddl = 'O:${sid}D:P(A;;FA;;;SY)(A;;FA;;;$sid)';
        if (_parseDescriptor(sddl.toNativeUtf16(allocator: arena), 1, output, nullptr) == 0) {
          _fail('Cannot create private vault permissions.');
        }
        try {
          return action(output.value, sid);
        } finally {
          LocalFree(HLOCAL(output.value));
        }
      });

  static void _verifyAccess(HANDLE handle, {required bool requirePrivate}) => _withDescriptor((expected, sid) {
        using((arena) {
          final owner = arena<Pointer>();
          final descriptor = arena<Pointer>();
          // SE_FILE_OBJECT=1; OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION.
          final error = _getSecurity(handle, 1, 5, owner, nullptr, nullptr, nullptr, descriptor);
          if (error != 0) throw FileSystemException('Cannot inspect private vault permissions (Windows $error).');
          try {
            final ownerSid = _sid(owner.value);
            // Older elevated writers can have Administrators as file owner.
            final trustedLegacyOwner = ownerSid == 'S-1-5-32-544' || ownerSid == 'S-1-5-18';
            if ((ownerSid != sid && (requirePrivate || !trustedLegacyOwner)) ||
                (requirePrivate && _describeDacl(descriptor.value) != _describeDacl(expected))) {
              throw const FileSystemException('Secure storage permissions are not private to this user and SYSTEM.');
            }
          } finally {
            LocalFree(HLOCAL(descriptor.value));
          }
        });
      });

  /// Hold parent directory handles without FILE_SHARE_DELETE until the entire
  /// operation ends, refusing junctions/symlinks instead of following them.
  static T withStableParents<T>(String filePath, T Function() action) {
    final handles = <HANDLE>[];
    try {
      final parents = <String>[];
      var current = path.dirname(path.absolute(filePath));
      while (true) {
        parents.add(current);
        final parent = path.dirname(current);
        if (parent == current) break;
        current = parent;
      }
      for (final parent in parents.reversed) {
        final opened = using(
          (arena) => CreateFile(
            parent.toPcwstr(allocator: arena),
            FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ | FILE_SHARE_WRITE,
            null,
            OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
            null,
          ),
        );
        if (!opened.value.isValid) _fail('Cannot lock vault directory.');
        handles.add(opened.value);
        _inspect(opened.value, directory: true);
      }
      return action();
    } finally {
      handles.reversed.forEach(CloseHandle);
    }
  }

  static void _inspect(HANDLE handle, {bool directory = false}) => using((arena) {
        final information = arena<BY_HANDLE_FILE_INFORMATION>();
        if (!GetFileInformationByHandle(handle, information).value) _fail('Cannot inspect vault file.');
        final flags = information.ref.dwFileAttributes;
        if ((flags & FILE_ATTRIBUTE_REPARSE_POINT) != 0 ||
            (!directory && ((flags & FILE_ATTRIBUTE_DIRECTORY) != 0 || information.ref.nNumberOfLinks != 1))) {
          throw const FileSystemException('Linked secure storage paths are not permitted.');
        }
      });

  static Uint8List? read(String filePath, {bool requirePrivate = false}) => using((arena) {
        final opened = CreateFile(
          filePath.toPcwstr(allocator: arena),
          GENERIC_READ | READ_CONTROL,
          FILE_SHARE_READ,
          null,
          OPEN_EXISTING,
          FILE_FLAG_OPEN_REPARSE_POINT,
          null,
        );
        if (!opened.value.isValid) {
          if (opened.error == ERROR_FILE_NOT_FOUND) return null;
          if (opened.error == ERROR_SUCCESS) {
            // A Dart/FFI transition can lose thread-local GetLastError. Only
            // dart:io's native open may confirm absence; never infer it from 0.
            try {
              File(filePath).openSync().closeSync();
            } on FileSystemException catch (error) {
              if (error.osError?.errorCode == ERROR_FILE_NOT_FOUND) return null;
              rethrow;
            }
          }
          _fail('Cannot open secure storage.', opened.error);
        }
        final handle = opened.value;
        try {
          _inspect(handle);
          final info = arena<BY_HANDLE_FILE_INFORMATION>();
          if (!GetFileInformationByHandle(handle, info).value) _fail('Cannot size secure storage.');
          final size = info.ref.nFileSizeLow;
          if (info.ref.nFileSizeHigh != 0 || size > 64 * 1024 * 1024) {
            throw const FileSystemException('Secure storage exceeds the supported size.');
          }
          final buffer = arena<Uint8>(size == 0 ? 1 : size);
          final received = arena<Uint32>();
          if (!ReadFile(handle, buffer, size, received, null).value || received.value != size) {
            _fail('Cannot read complete secure storage.');
          }
          final bytes = Uint8List.fromList(buffer.asTypedList(size));
          _verifyAccess(handle, requirePrivate: requirePrivate || WindowsVaultCodec.isMachineVault(bytes));
          return bytes;
        } finally {
          CloseHandle(handle);
        }
      });

  /// CREATE_NEW prevents following links or truncating existing evidence. The
  /// restrictive DACL exists before the first ciphertext byte reaches disk.
  static void create(String filePath, List<int> bytes) => _withDescriptor((descriptor, _) {
        using((arena) {
          final security = arena<SECURITY_ATTRIBUTES>();
          security.ref.nLength = sizeOf<SECURITY_ATTRIBUTES>();
          security.ref.lpSecurityDescriptor = descriptor;
          final opened = CreateFile(
            filePath.toPcwstr(allocator: arena),
            GENERIC_WRITE | READ_CONTROL,
            FILE_SHARE_READ,
            security,
            CREATE_NEW,
            FILE_ATTRIBUTE_NORMAL,
            null,
          );
          if (!opened.value.isValid) _fail('Cannot create private secure storage.');
          try {
            _verifyAccess(opened.value, requirePrivate: true);
            final buffer = arena<Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);
            final written = arena<Uint32>();
            if (!WriteFile(opened.value, buffer, bytes.length, written, null).value || written.value != bytes.length) {
              _fail('Cannot write complete secure storage.');
            }
            if (!FlushFileBuffers(opened.value).value) _fail('Cannot flush secure storage.');
          } finally {
            CloseHandle(opened.value);
          }
        });
      });

  static void replace(String source, String destination, {bool overwrite = true}) => using((arena) {
        final result = MoveFileEx(
          source.toPcwstr(allocator: arena),
          destination.toPcwstr(allocator: arena),
          MOVEFILE_WRITE_THROUGH | (overwrite ? MOVEFILE_REPLACE_EXISTING : 0),
        );
        if (!result.value) _fail('Secure storage atomic replacement failed.');
      });

  static void createAtomic(
    String filePath,
    List<int> bytes, {
    void Function(String, List<int>)? writeFile,
    bool overwrite = false,
  }) {
    final nonce = List.generate(16, (_) => Random.secure().nextInt(256))
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    final candidate = File('$filePath.next.$pid.$nonce');
    var created = false;
    try {
      (writeFile ?? create)(candidate.path, bytes);
      created = true;
      final verified = read(candidate.path, requirePrivate: true);
      if (verified == null || !_equal(verified, bytes)) {
        throw const FileSystemException('Secure storage evidence readback failed.');
      }
      // Backups use no replacement; only a validated marker transition opts in.
      replace(candidate.path, filePath, overwrite: overwrite);
    } finally {
      if (created && candidate.existsSync()) candidate.deleteSync();
    }
  }

  static _VaultInitialization _readInitialization(String filePath) {
    final bytes = read('$filePath.initialized', requirePrivate: true);
    if (bytes == null) return _VaultInitialization.absent;
    if (_equal(bytes, _initializationBytes)) return _VaultInitialization.prepared;
    if (_equal(bytes, _committedBytes)) return _VaultInitialization.committed;
    throw const FileSystemException('Secure storage initialization evidence is invalid.');
  }

  static void ensureInitialized(String filePath) {
    if (_readInitialization(filePath) == _VaultInitialization.absent) {
      createAtomic('$filePath.initialized', _initializationBytes);
    }
    if (_readInitialization(filePath) == _VaultInitialization.absent) {
      throw const FileSystemException('Secure storage initialization evidence is unavailable.');
    }
  }

  static void markMachineCommitted(String filePath) {
    if (_readInitialization(filePath) == _VaultInitialization.committed) return;
    final active = readActive(filePath);
    if (active == null || !WindowsVaultCodec.isMachineVault(active)) {
      throw const FileSystemException('A valid machine vault is required before completing migration.');
    }
    WindowsVaultCodec.decode(active);
    ensureInitialized(filePath);
    createAtomic('$filePath.initialized', _committedBytes, overwrite: true);
    if (_readInitialization(filePath) != _VaultInitialization.committed) {
      throw const FileSystemException('Secure storage migration completion was not confirmed.');
    }
  }

  /// Missing active data must not turn an initialized installation into an
  /// empty map: callers could otherwise generate replacement journal keys.
  static Uint8List? readActive(String filePath) {
    final initialized = _readInitialization(filePath);
    final bytes = read(filePath);
    if (bytes == null &&
        (initialized != _VaultInitialization.absent || read('$filePath.user-v1.bak', requirePrivate: true) != null)) {
      throw const FileSystemException('Active vault missing; retained initialization evidence requires recovery.');
    }
    if (bytes != null && initialized == _VaultInitialization.committed && !WindowsVaultCodec.isMachineVault(bytes)) {
      throw const FileSystemException('Legacy vault restored after migration; explicit recovery is required.');
    }
    return bytes;
  }

  static bool _equal(List<int> first, List<int> second) {
    if (first.length != second.length) return false;
    for (var i = 0; i < first.length; i++) {
      if (first[i] != second[i]) return false;
    }
    return true;
  }

  static Never _fail(String message, [WIN32_ERROR? error]) =>
      throw WindowsException((error ?? GetLastError()).toHRESULT(), message: message);
}
