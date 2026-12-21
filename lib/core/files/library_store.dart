import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'file_kind.dart';

class HistoryEvent {
  const HistoryEvent(this.at, this.action, [this.detail]);
  final DateTime at;
  final String action;
  final String? detail;

  Map<String, Object?> toJson() => {'at': at.millisecondsSinceEpoch, 'action': action, 'detail': detail};

  factory HistoryEvent.fromJson(Map<String, Object?> j) =>
      HistoryEvent(DateTime.fromMillisecondsSinceEpoch(j['at'] as int), j['action'] as String, j['detail'] as String?);
}

/// A document kept in the app's private library.
class LibraryEntry {
  LibraryEntry({
    required this.id,
    required this.name,
    required this.storedName,
    required this.size,
    required this.sha256,
    required this.createdAt,
    required this.modifiedAt,
    this.openedAt,
    this.favorite = false,
    this.folder = '',
    this.deletedAt,
    this.history = const [],
  });

  final String id;

  /// Display name including extension.
  final String name;

  /// File name on disk (id-based, never shown).
  final String storedName;
  final int size;
  final String sha256;
  final DateTime createdAt;
  final DateTime modifiedAt;
  final DateTime? openedAt;
  final bool favorite;

  /// Virtual folder ('' = top level).
  final String folder;

  /// Set while the file is in the trash.
  final DateTime? deletedAt;
  final List<HistoryEvent> history;

  FileKind get kind => FileKind.ofName(name);
  String get mime => mimeForName(name);
  bool get inTrash => deletedAt != null;
  DateTime get lastUsed => openedAt != null && openedAt!.isAfter(modifiedAt) ? openedAt! : modifiedAt;

  LibraryEntry copyWith({
    String? name,
    String? storedName,
    int? size,
    String? sha256,
    DateTime? modifiedAt,
    DateTime? openedAt,
    bool? favorite,
    String? folder,
    DateTime? deletedAt,
    bool clearDeleted = false,
    List<HistoryEvent>? history,
  }) => LibraryEntry(
    id: id,
    name: name ?? this.name,
    storedName: storedName ?? this.storedName,
    size: size ?? this.size,
    sha256: sha256 ?? this.sha256,
    createdAt: createdAt,
    modifiedAt: modifiedAt ?? this.modifiedAt,
    openedAt: openedAt ?? this.openedAt,
    favorite: favorite ?? this.favorite,
    folder: folder ?? this.folder,
    deletedAt: clearDeleted ? null : (deletedAt ?? this.deletedAt),
    history: history ?? this.history,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'storedName': storedName,
    'size': size,
    'sha256': sha256,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'modifiedAt': modifiedAt.millisecondsSinceEpoch,
    'openedAt': openedAt?.millisecondsSinceEpoch,
    'favorite': favorite,
    'folder': folder,
    'deletedAt': deletedAt?.millisecondsSinceEpoch,
    'history': [for (final h in history) h.toJson()],
  };

  factory LibraryEntry.fromJson(Map<String, Object?> j) {
    DateTime? d(Object? v) => v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
    return LibraryEntry(
      id: j['id'] as String,
      name: j['name'] as String,
      storedName: j['storedName'] as String,
      size: j['size'] as int,
      sha256: j['sha256'] as String,
      createdAt: d(j['createdAt'])!,
      modifiedAt: d(j['modifiedAt'])!,
      openedAt: d(j['openedAt']),
      favorite: j['favorite'] as bool? ?? false,
      folder: j['folder'] as String? ?? '',
      deletedAt: d(j['deletedAt']),
      history: [
        for (final h in (j['history'] as List? ?? const [])) HistoryEvent.fromJson((h as Map).cast<String, Object?>()),
      ],
    );
  }
}

class LibraryException implements Exception {
  LibraryException(this.message);
  final String message;
  @override
  String toString() => message;
}

enum LibrarySort { recent, name, size, type }

/// Result of adding a file: the new entry and, if the same content already
/// exists in the library, that earlier entry.
class AddResult {
  const AddResult(this.entry, this.duplicateOf);
  final LibraryEntry entry;
  final LibraryEntry? duplicateOf;
}

/// Persistent index of library files. All writes are atomic (temp + rename),
/// and the index is reconciled with the files on disk when loaded.
class LibraryStore {
  LibraryStore({required this.libraryDir, required this.trashDir, required this.indexFile, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Directory libraryDir;
  final Directory trashDir;
  final File indexFile;
  final DateTime Function() _clock;
  static const _uuid = Uuid();

  /// Trash items older than this are purged on load.
  static const trashRetention = Duration(days: 30);

  final Map<String, LibraryEntry> _entries = {};

  // The singleton store can be called concurrently by imports, tool outputs,
  // and UI actions. Serialize the entire mutation, not just the JSON write:
  // name allocation, file moves and metadata must see the same state.
  Future<void> _pending = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final operation = _pending.then((_) async {
      try {
        return await action();
      } on FileSystemException {
        throw LibraryException('Could not update document storage. Check available space and try again.');
      }
    });
    // A failed operation must not poison the queue.
    _pending = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }

  Iterable<String> _namesIn(String folder, {String? excluding}) =>
      active.where((e) => e.folder == folder && e.id != excluding).map((e) => e.name);

  List<LibraryEntry> get all => List.unmodifiable(_entries.values);
  List<LibraryEntry> get active => _entries.values.where((e) => !e.inTrash).toList();
  List<LibraryEntry> get trash => _entries.values.where((e) => e.inTrash).toList();
  LibraryEntry? byId(String id) => _entries[id];

  File fileOf(LibraryEntry e) => File(p.join((e.inTrash ? trashDir : libraryDir).path, e.storedName));

  Future<void> load() => _serialized(_load);

  Future<void> _load() async {
    await libraryDir.create(recursive: true);
    await trashDir.create(recursive: true);
    _entries.clear();
    var changed = false;
    if (await indexFile.exists()) {
      var damaged = false;
      try {
        final data = jsonDecode(await indexFile.readAsString());
        if (data is! Map || data['entries'] is! List) {
          throw const FormatException('Invalid library index');
        }
        for (final j in data['entries'] as List) {
          try {
            final e = LibraryEntry.fromJson((j as Map).cast<String, Object?>());
            if (e.id.isEmpty ||
                !_safeStoredName(e.storedName) ||
                _entries.containsKey(e.id) ||
                _entries.values.any((other) => other.storedName == e.storedName && other.inTrash == e.inTrash)) {
              throw const FormatException('Invalid library entry');
            }
            _entries[e.id] = e;
          } on FormatException {
            damaged = true;
          } on TypeError {
            damaged = true;
          } on RangeError {
            damaged = true;
          }
        }
      } on FormatException {
        damaged = true;
      }
      if (damaged) {
        // Preserve the old index even if a previous one was also damaged.
        var backup = File('${indexFile.path}.corrupt');
        if (await backup.exists()) backup = File('${indexFile.path}.corrupt-${_uuid.v4()}');
        // Copy rather than move; low storage must not remove the only index.
        await indexFile.copy(backup.path);
        changed = true;
      }
    }
    // A crash between moving a document and saving metadata leaves it on the
    // other side of the trash boundary. Recover its existing ID and history.
    for (final e in _entries.values.toList()) {
      if (await fileOf(e).exists()) continue;
      final alternate = e.inTrash
          ? e.copyWith(clearDeleted: true, name: uniqueName(e.name, _namesIn(e.folder, excluding: e.id)))
          : e.copyWith(deletedAt: _clock());
      if (await fileOf(alternate).exists() &&
          await _hash(fileOf(alternate)) == e.sha256 &&
          !_entries.values.any(
            (other) => other.id != e.id && other.inTrash == alternate.inTrash && other.storedName == e.storedName,
          )) {
        _entries[e.id] = alternate.copyWith(
          history: [...e.history, HistoryEvent(_clock(), 'Recovered', 'Interrupted file move')],
        );
      } else {
        _entries.remove(e.id);
      }
      changed = true;
    }
    // Re-adopt files from both locations, not just the active library.
    // Distinct files with the same stored stem must not overwrite an entry.
    for (final dir in [libraryDir, trashDir]) {
      final inTrash = dir.path == trashDir.path;
      final known = _entries.values.where((e) => e.inTrash == inTrash).map((e) => e.storedName).toSet();
      await for (final f in dir.list(followLinks: false)) {
        if (f is! File) continue;
        final name = p.basename(f.path);
        if (name.startsWith('.snappdf-stage-')) {
          // Copy staging never deletes the source until the target is complete.
          await _deleteTemporary(f);
          continue;
        }
        if (!_safeStoredName(name) || known.contains(name)) continue;
        final now = _clock();
        var id = p.basenameWithoutExtension(name);
        if (_entries.containsKey(id)) id = _uuid.v4();
        _entries[id] = LibraryEntry(
          id: id,
          name: uniqueName('Recovered${p.extension(name)}', _namesIn('')),
          storedName: name,
          size: await f.length(),
          sha256: await _hash(f),
          createdAt: now,
          modifiedAt: now,
          deletedAt: inTrash ? now : null,
          history: [HistoryEvent(now, 'Recovered')],
        );
        changed = true;
      }
    }
    // Purge expired trash only when its on-disk deletion succeeds.
    final cutoff = _clock().subtract(trashRetention);
    for (final e in trash) {
      if (e.deletedAt!.isBefore(cutoff)) {
        try {
          await _deleteFile(fileOf(e));
          _entries.remove(e.id);
          changed = true;
        } on FileSystemException {
          // Keep the entry accessible so deletion can be retried.
        }
      }
    }
    if (changed) await _save();
  }

  static bool _safeStoredName(String name) =>
      name.isNotEmpty && !name.startsWith('.') && !name.contains('/') && !name.contains(r'\');

  Future<void> _save() async {
    await indexFile.parent.create(recursive: true);
    final tmp = File('${indexFile.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({
        'version': 1,
        'entries': [for (final e in _entries.values) e.toJson()],
      }),
      flush: true,
    );
    await tmp.rename(indexFile.path);
  }

  static Future<String> _hash(File f) async => (await sha256.bind(f.openRead()).first).toString();

  /// Adds [source] to the library under display name [name]. With [move]
  /// the source file is moved instead of copied (for temporary outputs).
  Future<AddResult> add(
    File source, {
    required String name,
    bool move = true,
    String action = 'Created',
    String? detail,
    String folder = '',
  }) => _serialized(() => _add(source, name: name, move: move, action: action, detail: detail, folder: folder));

  Future<AddResult> _add(
    File source, {
    required String name,
    required bool move,
    required String action,
    String? detail,
    String folder = '',
  }) async {
    if (!await source.exists()) {
      throw LibraryException('The file to save no longer exists.');
    }
    final id = _uuid.v4();
    var ext = p.extension(name).toLowerCase();
    if (ext.isEmpty) ext = p.extension(source.path).toLowerCase();
    final displayName = sanitizeFileName(p.extension(name).isEmpty ? '$name$ext' : name);
    final cleanFolder = folder.trim();
    // Use only the sanitized extension for the private storage path.
    ext = p.extension(displayName).toLowerCase();
    if (!RegExp(r'^\.[a-z0-9]{1,16}$').hasMatch(ext)) ext = '';
    final uniqueDisplayName = uniqueName(displayName, _namesIn(cleanFolder));
    final storedName = '$id$ext';
    final target = File(p.join(libraryDir.path, storedName));
    await libraryDir.create(recursive: true);
    // Never move an existing library document away from its original entry.
    final sourcePath = p.normalize(source.absolute.path);
    final alreadyInLibrary = _entries.values.any((e) => p.normalize(fileOf(e).absolute.path) == sourcePath);
    if (move && !alreadyInLibrary) {
      await _moveFile(source, target);
    } else {
      await _copyFile(source, target);
    }
    final hash = await _hash(target);
    final now = _clock();
    final duplicate = active.where((e) => e.sha256 == hash).fold<LibraryEntry?>(null, (a, b) => a ?? b);
    final entry = LibraryEntry(
      id: id,
      name: uniqueDisplayName,
      storedName: storedName,
      size: await target.length(),
      sha256: hash,
      createdAt: now,
      modifiedAt: now,
      folder: cleanFolder,
      history: [HistoryEvent(now, action, detail)],
    );
    _entries[id] = entry;
    await _save();
    return AddResult(entry, duplicate);
  }

  LibraryEntry _require(String id) {
    final e = _entries[id];
    if (e == null) throw LibraryException('This file is no longer in your library.');
    return e;
  }

  Future<LibraryEntry> _update(LibraryEntry e) async {
    final previous = _entries[e.id];
    _entries[e.id] = e;
    try {
      await _save();
      return e;
    } catch (_) {
      if (previous == null) {
        _entries.remove(e.id);
      } else {
        _entries[e.id] = previous;
      }
      rethrow;
    }
  }

  /// Renames the display name; the extension is preserved.
  Future<LibraryEntry> rename(String id, String newName) => _serialized(() async {
    final e = _require(id);
    final ext = p.extension(e.name);
    var stem = newName.trim();
    if (stem.toLowerCase().endsWith(ext.toLowerCase())) {
      stem = stem.substring(0, stem.length - ext.length);
    }
    stem = sanitizeFileName(stem, fallback: '');
    if (stem.isEmpty) throw LibraryException('Enter a file name.');
    return _update(
      e.copyWith(
        name: uniqueName('$stem$ext', _namesIn(e.folder, excluding: e.id)),
        modifiedAt: _clock(),
        history: [...e.history, HistoryEvent(_clock(), 'Renamed', e.name)],
      ),
    );
  });

  Future<LibraryEntry> duplicate(String id) => _serialized(() async {
    final e = _require(id);
    final names = active.where((x) => x.folder == e.folder).map((x) => x.name);
    final copyName = uniqueName('${p.basenameWithoutExtension(e.name)} copy${p.extension(e.name)}', names);
    final result = await _add(
      fileOf(e),
      name: copyName,
      move: false,
      action: 'Duplicated',
      detail: e.name,
      folder: e.folder,
    );
    return result.entry;
  });

  Future<void> setFavorite(String id, bool favorite) => _serialized(() async {
    await _update(_require(id).copyWith(favorite: favorite));
  });

  Future<void> markOpened(String id) => _serialized(() async {
    final e = _entries[id];
    if (e != null) await _update(e.copyWith(openedAt: _clock()));
  });

  Future<void> moveToFolder(Iterable<String> ids, String folder) => _serialized(() async {
    final clean = folder.trim();
    // Validate all selected IDs before modifying anything. This operation
    // changes metadata only, so the whole update can be rolled back.
    final previous = {for (final id in ids.toSet()) id: _require(id)};
    if (previous.isEmpty) return;
    try {
      for (final e in previous.values) {
        _entries[e.id] = e.copyWith(
          name: uniqueName(e.name, _namesIn(clean, excluding: e.id)),
          folder: clean,
          history: [...e.history, HistoryEvent(_clock(), 'Moved', clean.isEmpty ? 'Top level' : clean)],
        );
      }
      await _save();
    } catch (_) {
      _entries.addAll(previous);
      rethrow;
    }
  });

  Future<List<LibraryEntry>> copyToFolder(Iterable<String> ids, String folder) => _serialized(() async {
    final out = <LibraryEntry>[];
    for (final id in ids) {
      final e = _require(id);
      final names = _namesIn(folder.trim());
      final r = await _add(
        fileOf(e),
        name: uniqueName(e.name, names),
        move: false,
        action: 'Copied',
        detail: e.name,
        folder: folder.trim(),
      );
      out.add(r.entry);
    }
    return out;
  });

  /// Moves to trash; recoverable for [trashRetention].
  Future<void> trashItems(Iterable<String> ids) => _serialized(() async {
    await trashDir.create(recursive: true);
    for (final id in ids) {
      final e = _require(id);
      if (e.inTrash) continue;
      final from = fileOf(e);
      final trashed = e.copyWith(deletedAt: _clock());
      await _moveFile(from, fileOf(trashed));
      _entries[id] = trashed;
      await _save();
    }
  });

  Future<void> restore(Iterable<String> ids) => _serialized(() async {
    for (final id in ids) {
      final e = _require(id);
      if (!e.inTrash) continue;
      final restored = e.copyWith(clearDeleted: true, name: uniqueName(e.name, _namesIn(e.folder, excluding: e.id)));
      await _moveFile(fileOf(e), fileOf(restored));
      _entries[id] = restored.copyWith(history: [...e.history, HistoryEvent(_clock(), 'Restored')]);
      await _save();
    }
  });

  /// Permanently deletes (from trash or library).
  Future<void> purge(Iterable<String> ids, {bool trashOnly = false}) =>
      _serialized(() => _purge(ids, trashOnly: trashOnly));

  Future<void> _purge(Iterable<String> ids, {bool trashOnly = false}) async {
    for (final id in ids.toList()) {
      final e = _entries[id];
      if (e == null) continue;
      if (trashOnly && !e.inTrash) {
        throw LibraryException('This file was restored. Move it to trash again before permanently deleting it.');
      }
      await _deleteFile(fileOf(e));
      _entries.remove(id);
      await _save();
    }
  }

  Future<void> emptyTrash() => _serialized(() => _purge(trash.map((e) => e.id).toList(), trashOnly: true));

  Future<LibraryEntry> recordHistory(String id, String action, [String? detail]) => _serialized(() async {
    final e = _require(id);
    return _update(e.copyWith(history: [...e.history, HistoryEvent(_clock(), action, detail)]));
  });

  List<String> get folders {
    final set = active.map((e) => e.folder).where((f) => f.isNotEmpty).toSet().toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return set;
  }

  /// Groups of active entries with identical content.
  List<List<LibraryEntry>> duplicates() {
    final groups = <String, List<LibraryEntry>>{};
    for (final e in active) {
      groups.putIfAbsent(e.sha256, () => []).add(e);
    }
    return groups.values.where((g) => g.length > 1).toList();
  }

  List<LibraryEntry> query({
    String text = '',
    FileKind? kind,
    bool favoritesOnly = false,
    String? folder,
    LibrarySort sort = LibrarySort.recent,
    bool trashOnly = false,
  }) {
    final q = text.trim().toLowerCase();
    final list = (trashOnly ? trash : active).where((e) {
      if (kind != null && e.kind != kind) return false;
      if (favoritesOnly && !e.favorite) return false;
      if (folder != null && e.folder != folder) return false;
      if (q.isNotEmpty && !e.name.toLowerCase().contains(q) && !e.folder.toLowerCase().contains(q)) {
        return false;
      }
      return true;
    }).toList();
    switch (sort) {
      case LibrarySort.recent:
        list.sort((a, b) => b.lastUsed.compareTo(a.lastUsed));
      case LibrarySort.name:
        list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case LibrarySort.size:
        list.sort((a, b) => b.size.compareTo(a.size));
      case LibrarySort.type:
        list.sort((a, b) {
          final k = a.kind.index.compareTo(b.kind.index);
          return k != 0 ? k : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
    }
    return list;
  }

  Future<void> _moveFile(File from, File to) async {
    await to.parent.create(recursive: true);
    if (await to.exists()) throw LibraryException('A file already exists at the destination. Nothing was overwritten.');
    try {
      await from.rename(to.path);
    } on FileSystemException {
      // A cross-filesystem move must not expose a partially copied document.
      await _copyFile(from, to);
      await _deleteFile(from);
    }
  }

  Future<void> _copyFile(File from, File to) async {
    final stage = File(p.join(to.parent.path, '.snappdf-stage-${_uuid.v4()}'));
    try {
      if (await to.exists()) {
        throw LibraryException('A file already exists at the destination. Nothing was overwritten.');
      }
      await from.copy(stage.path);
      if (await stage.length() != await from.length()) {
        throw LibraryException('The file could not be copied completely.');
      }
      await stage.rename(to.path);
    } finally {
      await _deleteTemporary(stage);
    }
  }

  static Future<void> _deleteFile(File f) async {
    if (await f.exists()) await f.delete();
  }

  static Future<void> _deleteTemporary(File f) async {
    try {
      await _deleteFile(f);
    } on FileSystemException {
      // Best effort only for temporary copies, never user documents.
    }
  }
}
