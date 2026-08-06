import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;

import '../vault/secure_storage.dart';

/// Raised for user-facing cloud backup/restore failures.
class CloudBackupException implements Exception {
  CloudBackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Metadata returned by [CloudBackupService.listBackups].
class CloudBackupEntry {
  CloudBackupEntry({
    required this.fileId,
    required this.name,
    required this.createdAt,
    required this.sizeBytes,
  });
  final String fileId;
  final String name;
  final DateTime createdAt;
  final int sizeBytes;
}

/// Handles the Drive transport layer for cloud backups.
///
/// Security pipeline (upload):
///   BackupService.export() => AES-256-GCM encrypted .aio bytes  [ENCRYPT]
///        |
///   GZIP compress                                               [COMPRESS]
///        |
///   SHA-256 hash stored in Drive file metadata                  [INTEGRITY]
///        |
///   Upload to appDataFolder (hidden, app-scoped)                [UPLOAD]
///
/// Security pipeline (restore):
///   Download from Drive                                         [DOWNLOAD]
///        |
///   SHA-256 verify vs metadata hash                            [VERIFY]
///        |
///   GZIP decompress => raw .aio bytes                           [DECOMPRESS]
///        |
///   BackupService.restore(bytes, passphrase)                    [DECRYPT & MERGE]
///
/// The passphrase-based AES-256 encryption is entirely the responsibility of
/// [BackupService]. This service only handles compress / integrity / transport.
class CloudBackupService {
  CloudBackupService._();

  // Drive scope: sandboxed to this app only; user's Drive files are invisible.
  static const _scopes = [drive.DriveApi.driveAppdataScope];

  static const _folderName = 'appDataFolder';
  static const _mimeType = 'application/octet-stream';
  static const _hashProperty = 'sha256';

  // Maximum number of cloud backups to retain.
  static const int maxBackupsToKeep = 5;

  static final GoogleSignIn _googleSignIn = GoogleSignIn(scopes: _scopes);

  static const _kAutoBackupPassword = 'backup.autoPassword';

  static Future<void> setAutoBackupPassword(String? password) async {
    final storage = VaultSecureStorage();
    if (password == null || password.isEmpty) {
      await storage.delete(_kAutoBackupPassword);
    } else {
      await storage.write(_kAutoBackupPassword, password);
    }
  }

  static Future<String?> getAutoBackupPassword() async {
    final storage = VaultSecureStorage();
    return await storage.read(_kAutoBackupPassword);
  }

  // ---- Authentication ------------------------------------------------------

  static Stream<GoogleSignInAccount?> get userStream => _googleSignIn.onCurrentUserChanged;

  /// Returns the currently signed-in Google account, or null if not signed in.
  static GoogleSignInAccount? get currentAccount => _googleSignIn.currentUser;

  /// Signs in silently first; falls back to the interactive flow if needed.
  /// Returns the signed-in account.
  static Future<GoogleSignInAccount> signIn() async {
    // Try silent sign-in first (already authenticated).
    GoogleSignInAccount? account;
    try {
      account = await _googleSignIn.signInSilently();
    } catch (e) {
      // Ignored: If silent sign-in throws, we fall back to normal sign-in.
    }
    
    if (account == null) {
      try {
        account = await _googleSignIn.signIn();
      } catch (e) {
        throw CloudBackupException(
          'Sign-in failed. Ensure your OAuth Client ID and SHA-1 are configured in Google Cloud Console. Details: $e',
        );
      }
    }
    
    if (account == null) {
      throw CloudBackupException('Google sign-in was cancelled');
    }
    return account;
  }

  /// Signs the user out and clears cached credentials.
  static Future<void> signOut() async {
    await _googleSignIn.signOut();
  }

  // ---- Drive API -----------------------------------------------------------

  static Future<drive.DriveApi> _driveApi() async {
    final account = _googleSignIn.currentUser;
    if (account == null) {
      throw CloudBackupException('Not signed in to Google');
    }
    final headers = await account.authHeaders;
    final client = _AuthClient(headers);
    return drive.DriveApi(client);
  }

  // ---- Upload --------------------------------------------------------------

  /// Uploads [aioBytes] (already AES-256 encrypted by [BackupService.export])
  /// to Google Drive appDataFolder.
  ///
  /// Steps:
  ///   1. GZIP compress the encrypted bytes.
  ///   2. Compute SHA-256 of the compressed payload.
  ///   3. Upload with the hash stored in Drive metadata.
  ///
  /// Returns the Drive file ID of the uploaded backup.
  static Future<String> upload(
    Uint8List aioBytes, {
    String? fileNameOverride,
  }) async {
    final api = await _driveApi();

    // [2] COMPRESS — GZIP the encrypted .aio bytes.
    final compressed = Uint8List.fromList(
      GZipCodec().encode(aioBytes),
    );

    // [3] INTEGRITY — SHA-256 hash of the compressed payload.
    final hash = sha256.convert(compressed).toString();

    // Build file name with timestamp.
    final stamp = DateTime.now();
    final name = fileNameOverride ??
        'AllInOne-${stamp.year}'
            '${_pad2(stamp.month)}'
            '${_pad2(stamp.day)}'
            '-${_pad2(stamp.hour)}'
            '${_pad2(stamp.minute)}.aio.gz';

    // [4] UPLOAD — POST to Drive appDataFolder.
    final metadata = drive.File()
      ..name = name
      ..parents = [_folderName]
      ..mimeType = _mimeType
      ..appProperties = {_hashProperty: hash};

    final media = drive.Media(
      Stream.value(compressed),
      compressed.length,
      contentType: _mimeType,
    );

    final created = await api.files.create(
      metadata,
      uploadMedia: media,
    );

    return created.id ??
        (throw CloudBackupException('Upload failed: no file ID returned'));
  }

  // ---- List ----------------------------------------------------------------

  /// Lists all backup files in Drive's appDataFolder, newest first.
  static Future<List<CloudBackupEntry>> listBackups() async {
    final api = await _driveApi();

    final result = await api.files.list(
      spaces: _folderName,
      $fields: 'files(id,name,createdTime,size)',
      orderBy: 'createdTime desc',
      pageSize: 20,
    );

    final files = result.files ?? [];
    return files
        .map((f) => CloudBackupEntry(
              fileId: f.id ?? '',
              name: f.name ?? 'Unknown',
              createdAt: f.createdTime ?? DateTime.now(),
              sizeBytes: int.tryParse(f.size ?? '0') ?? 0,
            ))
        .where((e) => e.fileId.isNotEmpty)
        .toList();
  }

  // ---- Download ------------------------------------------------------------

  /// Downloads backup [fileId] from Drive and returns the raw `.aio` bytes
  /// (integrity-verified, GZIP-decompressed).
  ///
  /// Steps:
  ///   1. DOWNLOAD file bytes from Drive.
  ///   2. VERIFY SHA-256 against the hash stored in Drive metadata.
  ///   3. DECOMPRESS GZIP => raw .aio bytes.
  ///
  /// The caller then passes the bytes to [BackupService.restore] for
  /// AES-256-GCM decryption and DB merge.
  static Future<Uint8List> download(String fileId) async {
    final api = await _driveApi();

    // Fetch metadata (for the stored hash).
    final meta = await api.files.get(
      fileId,
      $fields: 'appProperties',
    ) as drive.File;
    final expectedHash = meta.appProperties?[_hashProperty];

    // [1] DOWNLOAD — GET raw bytes.
    final response = await api.files.get(
      fileId,
      downloadOptions: drive.DownloadOptions.fullMedia,
    ) as drive.Media;

    final chunks = <int>[];
    await for (final chunk in response.stream) {
      chunks.addAll(chunk);
    }
    final compressed = Uint8List.fromList(chunks);

    // [2] VERIFY INTEGRITY — abort if hash mismatch.
    if (expectedHash != null && expectedHash.isNotEmpty) {
      final actualHash = sha256.convert(compressed).toString();
      if (actualHash != expectedHash) {
        throw CloudBackupException(
          'Backup integrity check failed — the file may be corrupt or tampered with.',
        );
      }
    }

    // [3] DECOMPRESS — GZIP decode => raw .aio bytes.
    try {
      final decompressed = GZipCodec().decode(compressed);
      return Uint8List.fromList(decompressed);
    } catch (_) {
      throw CloudBackupException(
          'Failed to decompress backup — file may be corrupt.');
    }
  }

  // ---- Cleanup -------------------------------------------------------------

  /// Deletes old backups in Drive, keeping only the [keepCount] most recent.
  static Future<void> deleteOldBackups(
      {int keepCount = maxBackupsToKeep}) async {
    final api = await _driveApi();

    final result = await api.files.list(
      spaces: _folderName,
      $fields: 'files(id,createdTime)',
      orderBy: 'createdTime desc',
      pageSize: 50,
    );

    final files = result.files ?? [];
    if (files.length <= keepCount) return;

    final toDelete = files.skip(keepCount);
    for (final f in toDelete) {
      if (f.id != null) {
        try {
          await api.files.delete(f.id!);
        } catch (_) {
          // Best effort — don't fail the backup over cleanup.
        }
      }
    }
  }

  // ---- Helpers -------------------------------------------------------------

  static String _pad2(int n) => n.toString().padLeft(2, '0');
}

/// A minimal [http.BaseClient] that injects Google OAuth headers into every request.
class _AuthClient extends http.BaseClient {
  _AuthClient(this._headers);
  final Map<String, String> _headers;
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.addAll(_headers);
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}
