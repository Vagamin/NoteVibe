import 'dart:io';

class StorageAlreadyOpen extends FileSystemException {
  final Directory directory;

  StorageAlreadyOpen(this.directory, OSError? cause)
    : super('Хранилище уже открыто другим экземпляром приложения', '', cause);
}

/// Held for the entire unlocked vault lifetime, not just while saving a file.
/// The OS releases the lock on process termination. Never delete the lock file:
/// doing so could allow two processes to lock different underlying files.
class VaultLock {
  final RandomAccessFile _handle;
  bool _released = false;
  VaultLock._(this._handle);

  static Future<VaultLock> acquire(Directory directory) async {
    await directory.create(recursive: true);
    final file = File('${directory.path}/vault.lock');
    if (await FileSystemEntity.type(file.path, followLinks: false) == FileSystemEntityType.link) {
      throw const FileSystemException('Файл блокировки не должен быть ссылкой');
    }
    final handle = await file.open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.exclusive, 0, 1);
      return VaultLock._(handle);
    } on FileSystemException catch (error) {
      await handle.close();
      final code = error.osError?.errorCode;
      if (Platform.isWindows ? code != 33 : code != 11 && code != 13) rethrow;
      throw StorageAlreadyOpen(directory, error.osError);
    }
  }

  Future<void> release() async {
    if (_released) return;
    _released = true;
    try {
      await _handle.unlock(0, 1);
    } finally {
      await _handle.close();
    }
  }
}
