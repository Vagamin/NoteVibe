import 'dart:io';
import 'dart:convert';
import 'package:flutter/services.dart';

import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/attachment_storage.dart';
import '../../data/vault/encrypted_attachment_storage.dart';
import '../../data/note_store.dart';
import '../../data/temporary_cache.dart';
import '../../domain/attachment.dart';
import '../../sync/sync_service.dart';

/// Adds, opens and saves attachments. The UI calls only this class.
class AttachmentService {
  final NoteStore store;
  final AttachmentStorage files;
  final SyncService sync;
  AttachmentService(this.store, this.files, this.sync);

  Future<AttachResult> pickPhotos(String noteId) async {
    final selected = await const MethodChannel('notevibe/update').invokeListMethod<Map<Object?, Object?>>('pickPhotos');
    final result = AttachResult();
    for (final photo in selected ?? const <Map<Object?, Object?>>[]) {
      final name = photo['name'] as String;
      final path = photo['path'] as String?;
      if (path == null) {
        result.failed.add('$name: ${photo['error']}');
        continue;
      }
      final file = File(path);
      try {
        if (await file.length() > maxAttachmentBytes) {
          throw const FormatException('Фото больше 100 МБ');
        }
        final bytes = await file.readAsBytes();
        final hash = await files.save(bytes);
        store.addAttachment(noteId: noteId, name: name,
          mime: photo['mime'] as String, size: bytes.length, sha256: hash);
        result.added++;
      } catch (e) {
        result.failed.add('$name: $e');
      } finally {
        try {
          await file.delete();
        } on FileSystemException {
          // Temporary cache cleanup can retry without interrupting the batch.
        }
      }
    }
    return result;
  }

  /// Lets the user pick files and attaches them to [noteId]. Returns the
  /// number of attached files; files that are too big are skipped with a message.
  Future<AttachResult> pickAndAttach(String noteId) async {
    final picked = await FilePicker.pickFiles();
    final result = AttachResult();
    try {
    for (final f in picked) {
      final path = f.path;
      if (path == null) {
        result.failed.add('${f.name}: не удалось прочитать');
        continue;
      }
      final file = File(path);
      final size = await file.length();
      if (size > maxAttachmentBytes) {
        result.failed.add('${f.name}: больше 100 МБ');
        continue;
      }
      final bytes = await file.readAsBytes();
      final hash = await files.save(bytes);
      store.addAttachment(
        noteId: noteId,
        name: f.name,
        mime: _mimeOf(f.name),
        size: bytes.length,
        sha256: hash,
      );
      result.added++;
    }
    } finally {
      if (Platform.isAndroid && files is EncryptedAttachmentStorage) await FilePicker.clearTemporaryFiles();
    }
    return result;
  }

  /// Path of the recording for playback. Verified copy, so a damaged file is not played.
  Future<String> playablePath(Attachment a) async {
    if (files is EncryptedAttachmentStorage) throw UnsupportedError('Зашифрованная запись воспроизводится только из памяти');
    final dir = await getTemporaryDirectory();
    final ext = p.extension(a.name).isEmpty ? '.bin' : p.extension(a.name);
    final out = File(p.join(dir.path, 'notevibe_play', '${a.sha256}$ext'));
    TemporaryCache.retain(out.path);
    try {
      if (!await out.exists()) await files.exportTo(a.sha256, out);
      return out.path;
    } catch (_) {
      TemporaryCache.release(out.path);
      rethrow;
    }
  }

  Future<void> open(Attachment a) async {
    if (files is EncryptedAttachmentStorage) throw UnsupportedError('Сначала явно сохраните открытую копию файла. Она больше не будет защищена паролем приложения.');
    final file = files.fileFor(a.sha256);
    if (!await file.exists()) throw const FileSystemException('Файл не найден на этом устройстве');
    final tmp = File(p.join(Directory.systemTemp.path, 'notevibe_open', a.name));
    TemporaryCache.retain(tmp.path);
    try {
      await files.exportTo(a.sha256, tmp);
      await OpenFilex.open(tmp.path, type: a.mime.isEmpty ? null : a.mime);
      TemporaryCache.protectFor(tmp.path, const Duration(days: 1));
    } finally {
      TemporaryCache.release(tmp.path);
    }
  }

  /// Saves a copy. If the user set a folder in settings, writes there directly;
  /// otherwise asks the system where to save, starting in Downloads.
  Future<String?> saveCopy(Attachment a) async {
    final bytes = await _verifiedBytes(a);
    final custom = store.getSetting(saveDirSetting);
    if (custom != null && custom.isNotEmpty) {
      final target = _uniqueFile(p.join(custom, a.name));
      await target.writeAsBytes(bytes, flush: true);
      store.setSavedCopy(a.sha256, target.path);
      return target.path;
    }
    final target = await FilePicker.saveFile(
      fileName: a.name,
      bytes: bytes,
      mimeType: a.mime.isEmpty ? 'application/octet-stream' : a.mime,
      dialogTitle: 'Сохранить файл',
      initialDirectory: defaultDownloadsDir,
    );
    if (target != null) store.setSavedCopy(a.sha256, target.toFilePath());
    return target?.toFilePath();
  }

  /// Explicit plaintext export for cross-application clipboard interoperability.
  Future<bool> copyToClipboard(Attachment a) async {
    final bytes = await _verifiedBytes(a);
    final temp = await getTemporaryDirectory();
    final name = p.basename(a.name.replaceAll('\\', '/'));
    final directory = await Directory(p.join(temp.path, 'notevibe_clipboard')).create(recursive: true);
    final target = File(p.join(directory.path, '${a.sha256}-${name.isEmpty ? 'attachment' : name}'));
    await target.writeAsBytes(bytes, flush: true);
    if (Platform.isAndroid) {
      await const MethodChannel('notevibe/update').invokeMethod<void>('attachmentClipboard', {
        'path': target.path, 'name': a.label, 'mime': a.mime,
      });
      return false;
    } else if (Platform.isWindows) {
      final script = "\$image = ${a.isImage ? r'$true' : r'$false'}\n" r'''
$ErrorActionPreference = 'Stop'
$path = $env:NOTEVIBE_CLIPBOARD_PATH
Add-Type -AssemblyName System.Windows.Forms
$data = New-Object System.Windows.Forms.DataObject
$files = New-Object System.Collections.Specialized.StringCollection
[void]$files.Add($path)
$data.SetFileDropList($files)
$source = $null
$preview = $null
$png = $null
$dib = $null
$hasImage = $false
try {
  if ($image) {
    try {
      Add-Type -AssemblyName System.Drawing
      $source = [System.Drawing.Image]::FromFile($path)
      # Clipboard history caps items at 4 MB. Keep the bitmap below that,
      # while FileDrop still points at the original, full-resolution file.
      $scale = [Math]::Min(1.0, 960.0 / [Math]::Max($source.Width, $source.Height))
      $width = [Math]::Max(1, [int]($source.Width * $scale))
      $height = [Math]::Max(1, [int]($source.Height * $scale))
      $preview = [System.Drawing.Bitmap]::new($source, $width, $height)
      $png = [System.IO.MemoryStream]::new()
      $preview.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
      $png.Position = 0
      $bmp = [System.IO.MemoryStream]::new()
      try {
        $preview.Save($bmp, [System.Drawing.Imaging.ImageFormat]::Bmp)
        $bytes = $bmp.ToArray()
        # CF_DIB is BMP data without the 14-byte file header.
        $dib = [System.IO.MemoryStream]::new($bytes, 14, $bytes.Length - 14)
      } finally { $bmp.Dispose() }
      $data.SetData('DeviceIndependentBitmap', $false, $dib)
      $data.SetData('PNG', $false, $png)
      $hasImage = $true
    } catch {
      # Windows may not decode this image format; still copy the file.
    }
  }
  [System.Windows.Forms.Clipboard]::SetDataObject($data, $true, 10, 50)
  if ($hasImage) { Write-Output 'image' }
} finally {
  if ($null -ne $dib) { $dib.Dispose() }
  if ($null -ne $png) { $png.Dispose() }
  if ($null -ne $preview) { $preview.Dispose() }
  if ($null -ne $source) { $source.Dispose() }
}
''';
      final encoded = base64Encode([for (final unit in script.codeUnits) ...[unit & 255, unit >> 8]]);
      final result = await Process.run('powershell.exe', ['-NoProfile', '-STA', '-EncodedCommand', encoded],
        environment: {'NOTEVIBE_CLIPBOARD_PATH': target.path});
      if (result.exitCode != 0) throw const FileSystemException('Не удалось скопировать файл в буфер обмена');
      return (result.stdout as String).trim() == 'image';
    } else {
      throw UnsupportedError('Копирование файлов поддерживается на Android и Windows');
    }
  }

  /// Saves the chosen recordings as files into a folder the user picks.
  /// Each file is checked against its hash before it is written.
  Future<int> saveRecordings(List<Attachment> items) async {
    if (items.isEmpty) return 0;
    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: 'Сохранить записи в папку',
      initialDirectory: defaultDownloadsDir,
    );
    if (dir == null) return 0;
    var saved = 0;
    for (final a in items) {
      final bytes = await _verifiedBytes(a);
      await _uniqueFile(p.join(dir, a.name)).writeAsBytes(bytes, flush: true);
      saved++;
    }
    return saved;
  }

  /// Path of the saved copy, or null when there is no copy on disk.
  String? savedPath(Attachment a) {
    final saved = store.savedCopyPath(a.sha256);
    if (saved == null || !File(saved).existsSync()) return null;
    return saved;
  }

  /// Opens Explorer with the saved copy selected (Windows only).
  Future<void> openLocation(Attachment a) async {
    final saved = savedPath(a);
    if (saved == null) throw const FileSystemException('Копия файла не найдена');
    if (Platform.isWindows) await Process.run('explorer.exe', ['/select,', saved]);
  }

  static const saveDirSetting = 'attachments_dir';

  /// Downloads folder used when no custom folder is set.
  static String get defaultDownloadsDir {
    if (Platform.isAndroid) return '/storage/emulated/0/Download';
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '.';
    return p.join(home, 'Downloads');
  }

  static File _uniqueFile(String path) {
    var f = File(path);
    final base = p.basenameWithoutExtension(path);
    final ext = p.extension(path);
    var i = 1;
    while (f.existsSync()) {
      f = File(p.join(p.dirname(path), '$base ($i)$ext'));
      i++;
    }
    return f;
  }

  Future<Uint8List> _verifiedBytes(Attachment a) async {
    return files.readVerified(a.sha256, size: a.size);
  }

  /// Downloads the bytes from a paired device (the attachment is missing here).
  Future<void> download(Attachment a) => sync.fetchAttachment(a);

  /// Deletes the local copy but keeps the metadata. Refused unless another
  /// paired device has the file, so the bytes are never lost.
  Future<void> freeSpace(Attachment a) async {
    if (!store.hasRemoteHolder(a.sha256)) {
      throw const FileSystemException('Нельзя освободить: копии на других устройствах нет');
    }
    await files.delete(a.sha256);
  }

  void remove(Attachment a) {
    store.removeAttachment(a.id);
    // Keep the bytes only if another attachment still uses them.
    final stillUsed = store.allAttachmentHashes().contains(a.sha256);
    if (!stillUsed) files.delete(a.sha256);
  }

  static String _mimeOf(String name) {
    final ext = p.extension(name).toLowerCase();
    return switch (ext) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.gif' => 'image/gif',
      '.webp' => 'image/webp',
      '.heic' => 'image/heic',
      '.pdf' => 'application/pdf',
      '.txt' => 'text/plain',
      '.mp3' => 'audio/mpeg',
      '.mp4' => 'video/mp4',
      '.zip' => 'application/zip',
      _ => 'application/octet-stream',
    };
  }
}

class AttachResult {
  int added = 0;
  final List<String> failed = [];
}
