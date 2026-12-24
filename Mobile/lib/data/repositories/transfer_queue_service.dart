import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import '../../core/protocol/remote_result.dart';
import 'phone_file_repository.dart';
import '../../core/services/android_upload.dart';
import 'upload_stream.dart';

class TransferSpeedMeter {
  final Stopwatch _totalSw = Stopwatch()..start();
  final Stopwatch _windowSw = Stopwatch()..start();
  int _windowBytes = 0;
  double _emaBps = 0;
  double _peakBps = 0;

  ({double liveBps, double peakBps}) record(int addedBytes) {
    _windowBytes += addedBytes;
    final totalMs = math.max(1, _totalSw.elapsedMilliseconds);
    final winMs = _windowSw.elapsedMilliseconds;

    if (winMs >= 120) {
      final instant = (_windowBytes * 1000.0) / winMs;
      _emaBps = _emaBps == 0 ? instant : (_emaBps * 0.45 + instant * 0.55);
      _windowBytes = 0;
      _windowSw.reset();
    } else if (_emaBps == 0) {
      _emaBps = (_windowBytes * 1000.0) / totalMs;
    }

    if (_emaBps > _peakBps) {
      _peakBps = _emaBps;
    }
    return (liveBps: _emaBps, peakBps: _peakBps);
  }

  ({double avgBps, double peakBps}) finish(int totalBytes) {
    _totalSw.stop();
    final sec = math.max(0.001, _totalSw.elapsedMilliseconds / 1000.0);
    final avgBps = totalBytes / sec;
    if (avgBps > _peakBps) _peakBps = avgBps;
    return (avgBps: avgBps, peakBps: _peakBps);
  }
}

typedef QueryWireFn = Future<String?> Function(String query, {Duration timeout});
typedef BinaryPutChunkFn = Future<RemoteResult<void>> Function({
  required String path,
  required int offset,
  required bool isFinal,
  required Uint8List data,
});
typedef BinaryGetChunkFn = Future<RemoteResult<Uint8List>> Function({
  required String path,
  required int offset,
  required int length,
});

/// Handles chunked pipelined downloads/uploads, async disk flushes (`await raf.writeFrom`),
/// SHA-256 verification, and partial-file handle safety outside presentation ViewModels.
class TransferQueueService {
  static const int chunkSize = 1024 * 1024;
  static const int pipelineDepth = 6;

  static Duration hashTimeoutForBytes(int totalBytes) {
    final extraSec = totalBytes > 0 ? totalBytes ~/ (10 * 1024 * 1024) : 0;
    final seconds = math.min(600, math.max(60, 60 + extraSec));
    return Duration(seconds: seconds);
  }

  final PhoneFileRepository phoneRepo;

  const TransferQueueService({required this.phoneRepo});

  Future<String?> runDownload({
    required String transferId,
    required String remotePath,
    required String fileName,
    required int totalBytes,
    required bool autoResume,
    required String? expectedSha256,
    required String? offerId,
    required String? resumePartialPath,
    required QueryWireFn sendQuery,
    BinaryGetChunkFn? sendBinaryGetChunk,
    required Future<bool> Function(String id) waitWhilePausedOrCheckCancelled,
    required void Function({
      double? progress,
      String? speed,
      double? bytesPerSec,
      double? peakBytesPerSec,
      bool? checksumVerified,
      String? partialPath,
      bool clearPartialPath,
      String? savedPath,
      String? savedDisplayPath,
      String? errorMessage,
      String? terminalState,
    }) onProgress,
  }) async {
    Directory? dir;
    File? partFile;
    try {
      dir = await phoneRepo.resolveDownloadsDir();
      partFile = (resumePartialPath != null && resumePartialPath.isNotEmpty)
          ? File(resumePartialPath)
          : await phoneRepo.reserveStagingFile(dir, fileName, transferId);
      // Persist the staging path before moving any bytes so a kill/restart can recover it.
      onProgress(partialPath: partFile.path);

      final meter = TransferSpeedMeter();
      var transferredBytes = 0;

      if (totalBytes == 0) {
        final sink = partFile.openWrite(mode: FileMode.write);
        var sinkClosed = false;
        try {
          final b64 = await sendQuery(
            'FILE:GET:$remotePath',
            timeout: const Duration(seconds: 20),
          );
          if (b64 == null || b64.startsWith('ERROR:') || b64.startsWith('BLOCKED:')) {
            await sink.close();
            sinkClosed = true;
            if (!autoResume && await partFile.exists()) await partFile.delete();
            onProgress(
              bytesPerSec: 0,
              clearPartialPath: true,
              errorMessage: b64 ?? 'Download failed',
              terminalState: 'failed',
            );
            if (offerId != null) {
              unawaited(sendQuery('FILE:TRANSFER_ACK:$offerId|FAILED|0|0|0'));
            }
            return null;
          }
          if (b64.isNotEmpty) {
            final raw = base64Decode(b64);
            sink.add(raw);
            transferredBytes = raw.length;
            meter.record(raw.length);
          }
          await sink.flush();
          await sink.close();
          sinkClosed = true;
        } finally {
          if (!sinkClosed) {
            try {
              await sink.close();
            } catch (_) {}
          }
        }
      } else {
        final chunkCount = (totalBytes + chunkSize - 1) ~/ chunkSize;
        var resumeChunkIdx = 0;

        if (autoResume && await partFile.exists()) {
          final existingLen = await partFile.length();
          final alignedChunks = existingLen ~/ chunkSize;
          if (alignedChunks > 0 && alignedChunks < chunkCount) {
            resumeChunkIdx = alignedChunks;
            transferredBytes = resumeChunkIdx * chunkSize;
            if (existingLen != transferredBytes) {
              final rafTrunc = await partFile.open(mode: FileMode.writeOnlyAppend);
              await rafTrunc.truncate(transferredBytes);
              await rafTrunc.close();
            }
          }
        }

        final raf = await partFile.open(
          mode: resumeChunkIdx > 0 ? FileMode.writeOnlyAppend : FileMode.write,
        );
        var rafClosed = false;
        try {
          final readyChunks = <int, Uint8List>{};
          var nextDispatchIdx = resumeChunkIdx;
          var nextWriteIdx = resumeChunkIdx;
          var failed = false;
          var cancelled = false;
          String? failureMsg;
          Future<void> writeQueue = Future.value();

          Future<void> flushReadyChunksSerialized() {
            final next = writeQueue.then((_) async {
              while (readyChunks.containsKey(nextWriteIdx)) {
                final data = readyChunks.remove(nextWriteIdx)!;
                await raf.writeFrom(data);
                nextWriteIdx++;
              }
            });
            writeQueue = next;
            return next;
          }

          if (resumeChunkIdx > 0) {
            onProgress(
              progress: (transferredBytes / totalBytes).clamp(0.0, 1.0),
              speed: 'Resuming…',
            );
          }

          Future<void> worker() async {
            while (!failed && !cancelled) {
              if (await waitWhilePausedOrCheckCancelled(transferId)) {
                cancelled = true;
                return;
              }
              if (nextDispatchIdx >= chunkCount) return;
              final idx = nextDispatchIdx++;
              final offset = idx * chunkSize;
              final len = math.min(chunkSize, totalBytes - offset);

              final Uint8List bytes;
              if (sendBinaryGetChunk != null) {
                final res = await sendBinaryGetChunk(
                  path: remotePath,
                  offset: offset,
                  length: len,
                );
                if (res is RemoteFailureResult<Uint8List>) {
                  failed = true;
                  failureMsg ??= res.failure.wireCode;
                  return;
                }
                bytes = (res as RemoteSuccess<Uint8List>).value;
              } else {
                final b64 = await sendQuery(
                  'FILE:GETCHUNK:$remotePath|$offset|$len',
                  timeout: const Duration(seconds: 30),
                );
                if (b64 == null ||
                    b64.isEmpty ||
                    b64.startsWith('ERROR:') ||
                    b64.startsWith('BLOCKED:')) {
                  failed = true;
                  failureMsg ??= b64 ?? 'Chunk $idx read failed';
                  return;
                }

                try {
                  bytes = base64Decode(b64);
                } on FormatException {
                  failed = true;
                  failureMsg ??= 'Invalid chunk encoding for chunk $idx';
                  return;
                }
              }
              if (bytes.isEmpty) {
                failed = true;
                failureMsg ??= 'Empty chunk $idx received';
                return;
              }

              readyChunks[idx] = bytes;
              transferredBytes += bytes.length;
              final sample = meter.record(bytes.length);
              await flushReadyChunksSerialized();

              onProgress(
                progress: (transferredBytes / totalBytes).clamp(0.0, 1.0),
                bytesPerSec: sample.liveBps,
                peakBytesPerSec: sample.peakBps,
              );
            }
          }

          final remainingCount = math.max(1, chunkCount - resumeChunkIdx);
          final workers = List.generate(
            math.min(pipelineDepth, remainingCount),
            (_) => worker(),
          );
          await Future.wait(workers);
          await writeQueue;

          if (cancelled) {
            await raf.close();
            rafClosed = true;
            if (await partFile.exists()) await partFile.delete();
            onProgress(
              speed: 'Cancelled',
              bytesPerSec: 0,
              clearPartialPath: true,
              terminalState: 'cancelled',
            );
            if (offerId != null) {
              unawaited(sendQuery('FILE:TRANSFER_ACK:$offerId|CANCELLED|0|0|0'));
            }
            return null;
          }
          if (failed) {
            await raf.close();
            rafClosed = true;
            if (!autoResume && await partFile.exists()) {
              await partFile.delete();
            }
            onProgress(
              bytesPerSec: 0,
              partialPath: autoResume ? partFile.path : null,
              clearPartialPath: !autoResume,
              errorMessage: failureMsg ?? 'Download failed',
              terminalState: 'failed',
            );
            if (offerId != null) {
              unawaited(sendQuery('FILE:TRANSFER_ACK:$offerId|FAILED|0|0|0'));
            }
            return null;
          }
          await raf.flush();
          await raf.close();
          rafClosed = true;
        } finally {
          if (!rafClosed) {
            try {
              await raf.close();
            } catch (_) {}
          }
        }
      }

      final stagedFile = partFile;
      Future<bool> discardIfCancelled() async {
        if (!await waitWhilePausedOrCheckCancelled(transferId)) return false;
        if (await stagedFile.exists()) await stagedFile.delete();
        onProgress(speed: 'Cancelled', bytesPerSec: 0,
            clearPartialPath: true, terminalState: 'cancelled');
        if (offerId != null) {
          unawaited(sendQuery('FILE:TRANSFER_ACK:$offerId|CANCELLED|0|0|0'));
        }
        return true;
      }

      if (await discardIfCancelled()) return null;
      var verified = false;
      final expectedHex = (expectedSha256 != null && expectedSha256.length == 64)
          ? expectedSha256.toLowerCase()
          : (await sendQuery(
              'FILE:HASH:$remotePath',
              timeout: hashTimeoutForBytes(totalBytes),
            ))?.trim().toLowerCase();

      if (expectedHex != null && expectedHex.length == 64) {
        onProgress(speed: 'Verifying SHA-256…', terminalState: 'verifying');
        final actualHex = await phoneRepo.computeSha256Hex(partFile.path);
        if (actualHex != expectedHex) {
          if (await partFile.exists()) await partFile.delete();
          onProgress(
            bytesPerSec: 0,
            clearPartialPath: true,
            errorMessage: 'SHA-256 checksum mismatch',
            terminalState: 'failed',
          );
          if (offerId != null) {
            unawaited(sendQuery('FILE:TRANSFER_ACK:$offerId|FAILED|0|0|0'));
          }
          return null;
        }
        verified = true;
      }

      final finalOut = await phoneRepo.uniqueFileInDir(dir, fileName);
      if (await discardIfCancelled()) return null;
      await partFile.rename(finalOut.path);
      final exported = await phoneRepo.exportDownloadedFile(finalOut, fileName);

      final finalStats = meter.finish(math.max(transferredBytes, totalBytes));
      onProgress(
        progress: 1.0,
        bytesPerSec: 0,
        peakBytesPerSec: finalStats.peakBps,
        checksumVerified: verified,
        speed: verified ? null : 'Unverified (no SHA-256)',
        savedPath: exported.path,
        savedDisplayPath: exported.displayPath,
        clearPartialPath: true,
        terminalState: 'completed:${finalStats.avgBps}',
      );
      if (offerId != null) {
        unawaited(
          sendQuery(
            'FILE:TRANSFER_ACK:$offerId|COMPLETED|${math.max(transferredBytes, totalBytes)}|${finalStats.avgBps.toStringAsFixed(0)}|${finalStats.peakBps.toStringAsFixed(0)}',
          ),
        );
      }
      return exported.path;
    } catch (e) {
      final staged = partFile;
      if (!autoResume && staged != null && await staged.exists()) {
        try {
          await staged.delete();
        } catch (_) {}
      }
      onProgress(
        bytesPerSec: 0,
        partialPath: (autoResume && staged != null) ? staged.path : null,
        clearPartialPath: !autoResume || staged == null,
        errorMessage: '$e',
        terminalState: 'failed',
      );
      if (offerId != null) {
        unawaited(sendQuery('FILE:TRANSFER_ACK:$offerId|FAILED|0|0|0'));
      }
      return null;
    }
  }

  Future<bool> runUpload({
    required String transferId,
    required String localPath,
    required String destPath,
    required int totalBytes,
    required bool autoResume,
    required QueryWireFn sendQuery,
    BinaryPutChunkFn? sendBinaryPutChunk,
    required Future<bool> Function(String id) waitWhilePausedOrCheckCancelled,
    required void Function({
      double? progress,
      String? speed,
      double? bytesPerSec,
      double? peakBytesPerSec,
      bool? checksumVerified,
      String? errorMessage,
      String? terminalState,
    }) onProgress,
  }) async {
    final localFile = File(localPath);
    try {
      if (await waitWhilePausedOrCheckCancelled(transferId)) {
        onProgress(speed: 'Cancelled', bytesPerSec: 0, terminalState: 'cancelled');
        unawaited(sendQuery('FILE:ABORT:$destPath'));
        return false;
      }

      final direct = AndroidUpload.supports(localPath);
      final meter = TransferSpeedMeter();
      var uploadedBytes = 0;
      final int block = sendBinaryPutChunk != null && totalBytes >= 32 * chunkSize
          ? 2 * chunkSize
          : chunkSize;

      Future<String?> putChunk(int offset, Uint8List bytes) async {
        if (sendBinaryPutChunk != null) {
          final res = await sendBinaryPutChunk(
            path: destPath,
            offset: offset,
            isFinal: false,
            data: bytes,
          );
          return switch (res) {
            RemoteSuccess<void>() => 'OK',
            RemoteFailureResult<void>(:final failure) => failure.wireCode,
          };
        }
        return await sendQuery(
          'FILE:PUTCHUNK:$destPath|$offset|0|${base64Encode(bytes)}',
          timeout: const Duration(seconds: 30),
        );
      }

      if (totalBytes > maxPcUploadBytes) {
        throw StateError('PC supports files up to 16 GiB');
      }
      if (autoResume && totalBytes > block) {
        final response = await sendQuery('FILE:PARTSIZE:$destPath');
        final part = int.tryParse(response?.trim() ?? '') ?? 0;
        if (part >= block && part < totalBytes) {
          uploadedBytes = part ~/ block * block;
        }
      }

      final resumeOffset = uploadedBytes;
      final reader = direct ? await AndroidUpload.open(localPath) : null;
      final file = direct ? null : await localFile.open();
      final String? localShaHex;
      try {
        final hash = direct ? null : phoneRepo.computeSha256Hex(localPath)
            .then<String?>((value) => value, onError: (_) => null);
        if (file != null && uploadedBytes > 0) {
          await file.setPosition(uploadedBytes);
        }
        final sent = await streamUpload(
          total: totalBytes,
          start: uploadedBytes,
          skipPrefix: file != null,
          chunk: block,
          depth: block == chunkSize ? pipelineDepth : 4,
          cancelled: () => waitWhilePausedOrCheckCancelled(transferId),
          read: reader != null ? reader.read : file!.read,
          send: putChunk,
          progress: (length) {
            uploadedBytes += length;
            final sample = meter.record(length);
            onProgress(
              progress: totalBytes > 0 ? (uploadedBytes / totalBytes).clamp(0.0, 1.0) : null,
              bytesPerSec: sample.liveBps,
              peakBytesPerSec: sample.peakBps,
            );
          },
        );
        if (!sent || await waitWhilePausedOrCheckCancelled(transferId)) {
          onProgress(speed: 'Cancelled', bytesPerSec: 0, terminalState: 'cancelled');
          unawaited(sendQuery('FILE:ABORT:$destPath'));
          return false;
        }
        onProgress(speed: 'Verifying SHA-256…', terminalState: 'verifying');
        localShaHex = reader != null ? await reader.finish() : await hash;
      } finally {
        await reader?.close();
        await file?.close();
      }
      if (await waitWhilePausedOrCheckCancelled(transferId)) {
        onProgress(speed: 'Cancelled', bytesPerSec: 0, terminalState: 'cancelled');
        unawaited(sendQuery('FILE:ABORT:$destPath'));
        return false;
      }
      if (localShaHex == null || localShaHex.length != 64) {
        onProgress(
          bytesPerSec: 0,
          errorMessage: 'Failed to compute local SHA-256 checksum',
          terminalState: 'failed',
        );
        return false;
      }
      final commitRsp = await sendQuery(
        'FILE:PUTDONE:$destPath|$localShaHex',
        timeout: hashTimeoutForBytes(uploadedBytes),
      );
      if (commitRsp != 'OK') {
        onProgress(
          bytesPerSec: 0,
          errorMessage: commitRsp ?? 'SHA-256 verification failed',
          terminalState: 'failed',
        );
        return false;
      }

      final finalStats = meter.finish(uploadedBytes - resumeOffset);
      onProgress(
        progress: 1.0,
        bytesPerSec: 0,
        peakBytesPerSec: finalStats.peakBps,
        checksumVerified: true,
        terminalState: 'completed:${finalStats.avgBps}',
      );
      return true;
    } catch (e) {
      onProgress(bytesPerSec: 0, errorMessage: '$e', terminalState: 'failed');
      return false;
    }
  }
}
