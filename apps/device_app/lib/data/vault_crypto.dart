/// Container format and AEAD helpers for the local vault.
///
/// Supports two backwards-compatible container versions:
///
/// Version 1 (single-shot AEAD, 35-byte header):
///   0..3   magic  "AEGV"
///   4      version (1)
///   5      key version (1..255)
///   6      nonce length (12)
///   7..18  nonce (12 bytes)
///   19..34 tag (16 bytes)
///   35..   ciphertext
///
/// Version 2 (streaming chunked AEAD, constant-RAM for multi-GB media):
///   0..3   magic  "AEGV"
///   4      version (2)
///   5      key version (1..255)
///   6      nonce length (12)
///   7      reserved (0)
///   8..11  chunk size in bytes (uint32 big-endian, default 1 MiB)
///   Followed by 1..N chunk records:
///     0..3   plainLen (uint32 big-endian)
///     4      flags (bit 0 = isFinal)
///     5..16  nonce (12 bytes)
///     17..32 tag (16 bytes)
///     33..   ciphertext (plainLen bytes)
///
/// AAD for chunk `i` binds magic, version, keyVersion, 64-bit chunkIndex, and
/// flags so chunks cannot be reordered, truncated, or duplicated.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

class VaultAuthException implements Exception {
  const VaultAuthException(this.message);
  final String message;
  @override
  String toString() => 'VaultAuthException: $message';
}

class VaultFormatException implements Exception {
  const VaultFormatException(this.message);
  final String message;
  @override
  String toString() => 'VaultFormatException: $message';
}

class VaultCrypto {
  VaultCrypto({AesGcm? algorithm}) : _algorithm = algorithm ?? AesGcm.with256bits();

  final AesGcm _algorithm;

  static const List<int> magic = [0x41, 0x45, 0x47, 0x56]; // "AEGV"
  static const int version = 1;
  static const int streamVersion = 2;
  static const int nonceLength = 12;
  static const int macLength = 16;
  static const int headerLength = 4 + 1 + 1 + 1 + nonceLength + macLength;
  static const int v2HeaderLength = 12;
  static const int v2ChunkHeaderLength = 4 + 1 + nonceLength + macLength;
  static const int defaultChunkSize = 1024 * 1024; // 1 MiB

  static const int _isolateThresholdBytes = 32 * 1024;

  Future<Uint8List> seal({
    required Uint8List plaintext,
    required SecretKey key,
    int keyVersion = 1,
  }) async {
    if (plaintext.length >= _isolateThresholdBytes) {
      final keyBytes = Uint8List.fromList(await key.extractBytes());
      final data = Uint8List.fromList(plaintext);
      return Isolate.run(
        () => _sealSync(plaintext: data, keyBytes: keyBytes, keyVersion: keyVersion),
      );
    }
    final nonce = _algorithm.newNonce();
    final box = await _algorithm.encrypt(
      plaintext,
      secretKey: key,
      nonce: nonce,
      aad: _aadStatic(keyVersion),
    );
    return _packV1(
      nonce: nonce,
      macBytes: box.mac.bytes,
      cipherText: box.cipherText,
      keyVersion: keyVersion,
    );
  }

  static Future<Uint8List> _sealSync({
    required Uint8List plaintext,
    required Uint8List keyBytes,
    required int keyVersion,
  }) async {
    final algo = AesGcm.with256bits();
    final nonce = algo.newNonce();
    final box = await algo.encrypt(
      plaintext,
      secretKey: SecretKey(keyBytes),
      nonce: nonce,
      aad: _aadStatic(keyVersion),
    );
    return _packV1(
      nonce: nonce,
      macBytes: box.mac.bytes,
      cipherText: box.cipherText,
      keyVersion: keyVersion,
    );
  }

  static Uint8List _packV1({
    required List<int> nonce,
    required List<int> macBytes,
    required List<int> cipherText,
    required int keyVersion,
  }) {
    final out = Uint8List(headerLength + cipherText.length);
    out.setRange(0, 4, magic);
    out[4] = version;
    out[5] = keyVersion;
    out[6] = nonceLength;
    out.setRange(7, 7 + nonceLength, nonce);
    out.setRange(7 + nonceLength, 7 + nonceLength + macLength, macBytes);
    out.setRange(headerLength, headerLength + cipherText.length, cipherText);
    return out;
  }

  Future<Uint8List> open({
    required Uint8List container,
    required SecretKey key,
  }) async {
    if (container.length < 7) {
      throw const VaultFormatException('container is truncated');
    }
    _checkMagic(container);
    final ver = container[4];
    if (ver == streamVersion) {
      return _openV2InMemory(container: container, key: key);
    }
    if (ver != version) {
      throw VaultFormatException('unsupported container version $ver');
    }
    if (container.length < headerLength) {
      throw const VaultFormatException('container is truncated');
    }
    final keyVersion = container[5];
    final nonceLen = container[6];
    if (nonceLen != nonceLength) {
      throw const VaultFormatException('unexpected nonce length');
    }
    const nonceStart = 7;
    const macStart = nonceStart + nonceLength;
    final nonce = container.sublist(nonceStart, macStart);
    final macBytes = container.sublist(macStart, macStart + macLength);
    final cipherText = container.sublist(headerLength);

    if (cipherText.length >= _isolateThresholdBytes) {
      final keyBytes = Uint8List.fromList(await key.extractBytes());
      final cipherCopy = Uint8List.fromList(cipherText);
      final nonceCopy = Uint8List.fromList(nonce);
      final macCopy = Uint8List.fromList(macBytes);
      return Isolate.run(() async {
        final algo = AesGcm.with256bits();
        try {
          final clear = await algo.decrypt(
            SecretBox(cipherCopy, nonce: nonceCopy, mac: Mac(macCopy)),
            secretKey: SecretKey(keyBytes),
            aad: _aadStatic(keyVersion),
          );
          return Uint8List.fromList(clear);
        } on SecretBoxAuthenticationError {
          throw const VaultAuthException('ciphertext failed authentication');
        }
      });
    }

    try {
      final clear = await _algorithm.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: key,
        aad: _aadStatic(keyVersion),
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const VaultAuthException('ciphertext failed authentication');
    }
  }

  /// Encrypts [source] into [destination] in constant ~1 MiB chunks on a
  /// background isolate, returning the SHA-256 hex digest of the plaintext.
  Future<String> sealFile({
    required File source,
    required File destination,
    required SecretKey key,
    int keyVersion = 1,
    int chunkSize = defaultChunkSize,
    void Function(double progress)? onProgress,
  }) async {
    final keyBytes = Uint8List.fromList(await key.extractBytes());
    final srcPath = source.path;
    final dstPath = destination.path;

    return _runStreamWorker<String>(
      worker: _sealFileWorker,
      args: {
        'srcPath': srcPath,
        'dstPath': dstPath,
        'keyBytes': keyBytes,
        'keyVersion': keyVersion,
        'chunkSize': chunkSize,
      },
      onProgress: onProgress,
    );
  }

  /// Decrypts [containerFile] (either v1 or v2) to [destination] on a
  /// background isolate with constant memory for v2 containers, returning the
  /// plaintext SHA-256 hex digest.
  Future<String> openFileToPath({
    required File containerFile,
    required File destination,
    required SecretKey key,
    void Function(double progress)? onProgress,
  }) async {
    final keyBytes = Uint8List.fromList(await key.extractBytes());
    return _runStreamWorker<String>(
      worker: _openFileWorker,
      args: {
        'srcPath': containerFile.path,
        'dstPath': destination.path,
        'keyBytes': keyBytes,
      },
      onProgress: onProgress,
    );
  }

  /// Streams [containerFile] through AEAD verification and SHA-256 comparison
  /// without loading the entire file into RAM.
  Future<bool> verifyFile({
    required File containerFile,
    required SecretKey key,
    required String expectedChecksum,
  }) async {
    final keyBytes = Uint8List.fromList(await key.extractBytes());
    try {
      final actual = await _runStreamWorker<String>(
        worker: _openFileWorker,
        args: {
          'srcPath': containerFile.path,
          'dstPath': null,
          'keyBytes': keyBytes,
        },
      );
      return actual == expectedChecksum;
    } on VaultAuthException {
      return false;
    } on VaultFormatException {
      return false;
    }
  }

  Future<Uint8List> _openV2InMemory({
    required Uint8List container,
    required SecretKey key,
  }) async {
    final keyBytes = Uint8List.fromList(await key.extractBytes());
    final copy = Uint8List.fromList(container);
    return Isolate.run(() async {
      if (copy.length < v2HeaderLength) {
        throw const VaultFormatException('v2 container header is truncated');
      }
      final keyVersion = copy[5];
      final nonceLen = copy[6];
      if (nonceLen != nonceLength) {
        throw const VaultFormatException('unexpected nonce length');
      }
      final chunkSize = _readUint32(copy, 8);
      if (chunkSize <= 0) {
        throw const VaultFormatException('invalid chunk size');
      }
      final algo = AesGcm.with256bits();
      final secretKey = SecretKey(keyBytes);
      final out = BytesBuilder(copy: false);
      var offset = v2HeaderLength;
      var chunkIndex = 0;
      var sawFinal = false;

      while (offset < copy.length) {
        if (offset + v2ChunkHeaderLength > copy.length) {
          throw const VaultFormatException('truncated v2 chunk header');
        }
        final plainLen = _readUint32(copy, offset);
        final flags = copy[offset + 4];
        final isFinal = (flags & 0x01) != 0;
        if (plainLen > chunkSize) {
          throw const VaultFormatException('chunk length exceeds header chunkSize');
        }
        final nonceStart = offset + 5;
        final macStart = nonceStart + nonceLength;
        final dataStart = macStart + macLength;
        if (dataStart + plainLen > copy.length) {
          throw const VaultFormatException('truncated v2 chunk payload');
        }
        final nonce = copy.sublist(nonceStart, macStart);
        final macBytes = copy.sublist(macStart, dataStart);
        final cipherText = copy.sublist(dataStart, dataStart + plainLen);

        try {
          final clear = await algo.decrypt(
            SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
            secretKey: secretKey,
            aad: _aadV2(keyVersion, chunkIndex, flags),
          );
          out.add(clear);
        } on SecretBoxAuthenticationError {
          throw const VaultAuthException('ciphertext failed authentication');
        }

        offset = dataStart + plainLen;
        chunkIndex++;
        if (isFinal) {
          sawFinal = true;
          if (offset != copy.length) {
            throw const VaultFormatException('trailing bytes after final chunk');
          }
          break;
        }
      }

      if (!sawFinal) {
        throw const VaultFormatException('missing final chunk marker');
      }
      return out.takeBytes();
    });
  }

  static Future<T> _runStreamWorker<T>({
    required void Function(Map<String, Object?>) worker,
    required Map<String, Object?> args,
    void Function(double progress)? onProgress,
  }) async {
    final port = ReceivePort();
    final payload = Map<String, Object?>.from(args)..['port'] = port.sendPort;
    await Isolate.spawn(worker, payload);

    await for (final msg in port) {
      if (msg is double) {
        onProgress?.call(msg);
      } else if (msg is Map && msg['ok'] == true) {
        port.close();
        return msg['result'] as T;
      } else if (msg is Map && msg['ok'] == false) {
        port.close();
        final kind = msg['kind'] as String? ?? 'error';
        final text = msg['message'] as String? ?? 'Unknown error';
        if (kind == 'auth') throw VaultAuthException(text);
        if (kind == 'format') throw VaultFormatException(text);
        throw StateError(text);
      }
    }
    throw StateError('Vault worker exited without result');
  }

  static Future<void> _sealFileWorker(Map<String, Object?> args) async {
    final sendPort = args['port'] as SendPort;
    final srcPath = args['srcPath'] as String;
    final dstPath = args['dstPath'] as String;
    final keyBytes = args['keyBytes'] as Uint8List;
    final keyVersion = args['keyVersion'] as int;
    final chunkSize = args['chunkSize'] as int;

    RandomAccessFile? inRaf;
    RandomAccessFile? outRaf;
    try {
      final srcFile = File(srcPath);
      final dstFile = File(dstPath);
      await dstFile.parent.create(recursive: true);

      final totalBytes = await srcFile.length();
      inRaf = await srcFile.open(mode: FileMode.read);
      outRaf = await dstFile.open(mode: FileMode.write);

      final header = Uint8List(v2HeaderLength);
      header.setRange(0, 4, magic);
      header[4] = streamVersion;
      header[5] = keyVersion;
      header[6] = nonceLength;
      header[7] = 0;
      _writeUint32(header, 8, chunkSize);
      await outRaf.writeFrom(header);

      final algo = AesGcm.with256bits();
      final secretKey = SecretKey(keyBytes);
      final digestSink = _SingleDigestSink();
      final hashInput = crypto.sha256.startChunkedConversion(digestSink);

      var processed = 0;
      var chunkIndex = 0;
      var lastReportedPct = -1;

      if (totalBytes == 0) {
        const flags = 0x01;
        final nonce = algo.newNonce();
        final box = await algo.encrypt(
          const <int>[],
          secretKey: secretKey,
          nonce: nonce,
          aad: _aadV2(keyVersion, 0, flags),
        );
        final chunkHeader = Uint8List(v2ChunkHeaderLength);
        _writeUint32(chunkHeader, 0, 0);
        chunkHeader[4] = flags;
        chunkHeader.setRange(5, 5 + nonceLength, nonce);
        chunkHeader.setRange(5 + nonceLength, v2ChunkHeaderLength, box.mac.bytes);
        await outRaf.writeFrom(chunkHeader);
        sendPort.send(1.0);
      } else {
        while (processed < totalBytes) {
          final remaining = totalBytes - processed;
          final toRead = remaining < chunkSize ? remaining : chunkSize;
          final plain = await inRaf.read(toRead);
          if (plain.isEmpty) break;
          processed += plain.length;
          final isFinal = processed >= totalBytes;
          final flags = isFinal ? 0x01 : 0x00;

          hashInput.add(plain);

          final nonce = algo.newNonce();
          final box = await algo.encrypt(
            plain,
            secretKey: secretKey,
            nonce: nonce,
            aad: _aadV2(keyVersion, chunkIndex, flags),
          );

          final chunkHeader = Uint8List(v2ChunkHeaderLength);
          _writeUint32(chunkHeader, 0, plain.length);
          chunkHeader[4] = flags;
          chunkHeader.setRange(5, 5 + nonceLength, nonce);
          chunkHeader.setRange(5 + nonceLength, v2ChunkHeaderLength, box.mac.bytes);
          await outRaf.writeFrom(chunkHeader);
          await outRaf.writeFrom(box.cipherText);

          chunkIndex++;
          final pct = ((processed / totalBytes) * 100).floor();
          if (pct != lastReportedPct) {
            lastReportedPct = pct;
            sendPort.send(processed / totalBytes);
          }
        }
      }

      hashInput.close();
      await outRaf.flush();
      await outRaf.close();
      outRaf = null;
      await inRaf.close();
      inRaf = null;

      sendPort.send({'ok': true, 'result': digestSink.value!.toString()});
    } on Object catch (e) {
      await inRaf?.close();
      await outRaf?.close();
      sendPort.send({'ok': false, 'kind': 'error', 'message': e.toString()});
    }
  }

  static Future<void> _openFileWorker(Map<String, Object?> args) async {
    final sendPort = args['port'] as SendPort;
    final srcPath = args['srcPath'] as String;
    final dstPath = args['dstPath'] as String?;
    final keyBytes = args['keyBytes'] as Uint8List;

    RandomAccessFile? inRaf;
    RandomAccessFile? outRaf;
    try {
      final srcFile = File(srcPath);
      final totalFileLen = await srcFile.length();
      if (totalFileLen < 7) {
        throw const VaultFormatException('container is truncated');
      }

      inRaf = await srcFile.open(mode: FileMode.read);
      final probe = await inRaf.read(7);
      _checkMagic(probe);
      final ver = probe[4];
      final keyVersion = probe[5];
      final nonceLen = probe[6];
      if (nonceLen != nonceLength) {
        throw const VaultFormatException('unexpected nonce length');
      }

      final algo = AesGcm.with256bits();
      final secretKey = SecretKey(keyBytes);
      final digestSink = _SingleDigestSink();
      final hashInput = crypto.sha256.startChunkedConversion(digestSink);

      if (dstPath != null) {
        final dstFile = File(dstPath);
        await dstFile.parent.create(recursive: true);
        outRaf = await dstFile.open(mode: FileMode.write);
      }

      if (ver == version) {
        if (totalFileLen < headerLength) {
          throw const VaultFormatException('container is truncated');
        }
        final restHeader = await inRaf.read(headerLength - 7);
        final nonce = restHeader.sublist(0, nonceLength);
        final macBytes = restHeader.sublist(nonceLength, nonceLength + macLength);
        final cipherText = await inRaf.read(totalFileLen - headerLength);

        try {
          final clear = await algo.decrypt(
            SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
            secretKey: secretKey,
            aad: _aadStatic(keyVersion),
          );
          hashInput.add(clear);
          if (outRaf != null) await outRaf.writeFrom(clear);
          sendPort.send(1.0);
        } on SecretBoxAuthenticationError {
          throw const VaultAuthException('ciphertext failed authentication');
        }
      } else if (ver == streamVersion) {
        if (totalFileLen < v2HeaderLength) {
          throw const VaultFormatException('v2 container header is truncated');
        }
        final v2Rest = await inRaf.read(v2HeaderLength - 7);
        final chunkSize = _readUint32(v2Rest, 1);
        if (chunkSize <= 0) {
          throw const VaultFormatException('invalid chunk size');
        }

        var offset = v2HeaderLength;
        var chunkIndex = 0;
        var sawFinal = false;
        var lastReportedPct = -1;

        while (offset < totalFileLen) {
          if (offset + v2ChunkHeaderLength > totalFileLen) {
            throw const VaultFormatException('truncated v2 chunk header');
          }
          final chunkHdr = await inRaf.read(v2ChunkHeaderLength);
          final plainLen = _readUint32(chunkHdr, 0);
          final flags = chunkHdr[4];
          final isFinal = (flags & 0x01) != 0;
          if (plainLen > chunkSize) {
            throw const VaultFormatException('chunk length exceeds header chunkSize');
          }
          offset += v2ChunkHeaderLength;
          if (offset + plainLen > totalFileLen) {
            throw const VaultFormatException('truncated v2 chunk payload');
          }

          final nonce = chunkHdr.sublist(5, 5 + nonceLength);
          final macBytes = chunkHdr.sublist(5 + nonceLength, v2ChunkHeaderLength);
          final cipherText = await inRaf.read(plainLen);
          offset += plainLen;

          try {
            final clear = await algo.decrypt(
              SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
              secretKey: secretKey,
              aad: _aadV2(keyVersion, chunkIndex, flags),
            );
            hashInput.add(clear);
            if (outRaf != null && clear.isNotEmpty) {
              await outRaf.writeFrom(clear);
            }
          } on SecretBoxAuthenticationError {
            throw const VaultAuthException('ciphertext failed authentication');
          }

          chunkIndex++;
          final pct = ((offset / totalFileLen) * 100).floor();
          if (pct != lastReportedPct) {
            lastReportedPct = pct;
            sendPort.send(offset / totalFileLen);
          }

          if (isFinal) {
            sawFinal = true;
            if (offset != totalFileLen) {
              throw const VaultFormatException('trailing bytes after final chunk');
            }
            break;
          }
        }
        if (!sawFinal) {
          throw const VaultFormatException('missing final chunk marker');
        }
      } else {
        throw VaultFormatException('unsupported container version $ver');
      }

      hashInput.close();
      if (outRaf != null) {
        await outRaf.flush();
        await outRaf.close();
        outRaf = null;
      }
      await inRaf.close();
      inRaf = null;

      sendPort.send({'ok': true, 'result': digestSink.value!.toString()});
    } on VaultAuthException catch (e) {
      await inRaf?.close();
      await outRaf?.close();
      sendPort.send({'ok': false, 'kind': 'auth', 'message': e.message});
    } on VaultFormatException catch (e) {
      await inRaf?.close();
      await outRaf?.close();
      sendPort.send({'ok': false, 'kind': 'format', 'message': e.message});
    } on Object catch (e) {
      await inRaf?.close();
      await outRaf?.close();
      sendPort.send({'ok': false, 'kind': 'error', 'message': e.toString()});
    }
  }

  static void _checkMagic(List<int> header) {
    for (var i = 0; i < magic.length; i++) {
      if (header[i] != magic[i]) {
        throw const VaultFormatException('not a vault container');
      }
    }
  }

  static int _readUint32(List<int> bytes, int offset) =>
      ((bytes[offset] & 0xFF) << 24) |
      ((bytes[offset + 1] & 0xFF) << 16) |
      ((bytes[offset + 2] & 0xFF) << 8) |
      (bytes[offset + 3] & 0xFF);

  static void _writeUint32(List<int> bytes, int offset, int value) {
    bytes[offset] = (value >> 24) & 0xFF;
    bytes[offset + 1] = (value >> 16) & 0xFF;
    bytes[offset + 2] = (value >> 8) & 0xFF;
    bytes[offset + 3] = value & 0xFF;
  }

  static List<int> _aadStatic(int keyVersion) => [...magic, version, keyVersion];

  static List<int> _aadV2(int keyVersion, int chunkIndex, int flags) {
    final out = Uint8List(4 + 1 + 1 + 8 + 1);
    out.setRange(0, 4, magic);
    out[4] = streamVersion;
    out[5] = keyVersion;
    // 64-bit big-endian chunk index
    var idx = chunkIndex;
    for (var i = 13; i >= 6; i--) {
      out[i] = idx & 0xFF;
      idx >>= 8;
    }
    out[14] = flags & 0xFF;
    return out;
  }
}

class _SingleDigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}
