import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snappdf/core/files/file_kind.dart';
import 'package:snappdf/core/files/library_store.dart';

void main() {
  late Directory root;
  late LibraryStore store;
  var now = DateTime(2026, 1, 1, 10);

  LibraryStore make() => LibraryStore(
    libraryDir: Directory(p.join(root.path, 'library')),
    trashDir: Directory(p.join(root.path, 'trash')),
    indexFile: File(p.join(root.path, 'data', 'library.json')),
    clock: () => now,
  );

  Future<File> temp(String name, String content) async {
    final f = File(p.join(root.path, 'tmp', name));
    await f.parent.create(recursive: true);
    return f.writeAsString(content);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('snappdf_lib');
    now = DateTime(2026, 1, 1, 10);
    store = make();
    await store.load();
  });

  tearDown(() => root.delete(recursive: true));

  test('adds files with private storage names and survives reload', () async {
    final src = await temp('a.pdf', '%PDF-1.7 a');
    final r = await store.add(src, name: 'Report.pdf');
    expect(await src.exists(), isFalse, reason: 'moved by default');
    expect(store.fileOf(r.entry).existsSync(), isTrue);
    expect(r.entry.kind, FileKind.pdf);
    final again = make();
    await again.load();
    expect(again.active.single.name, 'Report.pdf');
    expect(again.active.single.history.single.action, 'Created');
  });

  test('display names are unique within a folder', () async {
    final a = await store.add(await temp('1.pdf', '1'), name: 'Scan.pdf');
    final b = await store.add(await temp('2.pdf', '2'), name: 'Scan.pdf');
    final c = await store.add(await temp('3.pdf', '3'), name: 'scan.pdf');
    expect([a.entry.name, b.entry.name, c.entry.name], ['Scan.pdf', 'Scan (2).pdf', 'scan (3).pdf']);
    final other = await store.add(await temp('4.pdf', '4'), name: 'Scan.pdf', folder: 'Work');
    expect(other.entry.name, 'Scan.pdf');
  });

  test('copy mode keeps the source', () async {
    final src = await temp('b.jpg', 'jpg');
    await store.add(src, name: 'b.jpg', move: false);
    expect(await src.exists(), isTrue);
  });

  test('detects duplicate content', () async {
    final a = await store.add(await temp('1.txt', 'same'), name: 'one.txt');
    final b = await store.add(await temp('2.txt', 'same'), name: 'two.txt');
    expect(a.duplicateOf, isNull);
    expect(b.duplicateOf?.id, a.entry.id);
    expect(store.duplicates().single.length, 2);
  });

  test('rename keeps the extension and validates', () async {
    final e = (await store.add(await temp('x.pdf', 'x'), name: 'x.pdf')).entry;
    expect((await store.rename(e.id, 'Invoice March')).name, 'Invoice March.pdf');
    expect((await store.rename(e.id, 'Final.pdf')).name, 'Final.pdf');
    expect((await store.rename(e.id, 'bad/name')).name, 'bad_name.pdf');
    expect(() => store.rename(e.id, '   '), throwsA(isA<LibraryException>()));
  });

  test('duplicate creates an independent copy with a unique name', () async {
    final e = (await store.add(await temp('d.pdf', 'd'), name: 'Doc.pdf')).entry;
    final c1 = await store.duplicate(e.id);
    final c2 = await store.duplicate(e.id);
    expect(c1.name, 'Doc copy.pdf');
    expect(c2.name, 'Doc copy (2).pdf');
    expect(store.fileOf(c1).path, isNot(store.fileOf(e).path));
  });

  test('trash, restore and purge', () async {
    final e = (await store.add(await temp('t.pdf', 't'), name: 't.pdf')).entry;
    await store.trashItems([e.id]);
    expect(store.active, isEmpty);
    expect(store.trash.single.id, e.id);
    expect(store.fileOf(store.byId(e.id)!).existsSync(), isTrue, reason: 'file moved to trash, not deleted');
    await store.restore([e.id]);
    expect(store.active.single.id, e.id);
    expect(store.fileOf(store.byId(e.id)!).existsSync(), isTrue);
    final path = store.fileOf(store.byId(e.id)!).path;
    await store.purge([e.id]);
    expect(store.all, isEmpty);
    expect(File(path).existsSync(), isFalse);
  });

  test('trash older than the retention period is purged on load', () async {
    final e = (await store.add(await temp('o.pdf', 'o'), name: 'o.pdf')).entry;
    await store.trashItems([e.id]);
    now = now.add(const Duration(days: 31));
    final later = make();
    await later.load();
    expect(later.all, isEmpty);
  });

  test('folders, favourites, search and sorting', () async {
    final a = (await store.add(await temp('a', 'aaaa'), name: 'Alpha.pdf')).entry;
    now = now.add(const Duration(minutes: 1));
    final b = (await store.add(await temp('b', 'b'), name: 'beta.jpg')).entry;
    await store.moveToFolder([a.id], 'Work');
    await store.setFavorite(b.id, true);
    expect(store.folders, ['Work']);
    expect(store.query(folder: 'Work').single.id, a.id);
    expect(store.query(favoritesOnly: true).single.id, b.id);
    expect(store.query(text: 'alp').single.id, a.id);
    expect(store.query(kind: FileKind.image).single.id, b.id);
    expect(store.query(sort: LibrarySort.name).map((e) => e.name), ['Alpha.pdf', 'beta.jpg']);
    expect(store.query(sort: LibrarySort.size).first.id, a.id);
    expect(store.query().first.id, b.id, reason: 'most recent first');
    final copies = await store.copyToFolder([b.id], 'Work');
    expect(copies.single.folder, 'Work');
    expect(store.query(folder: 'Work').length, 2);
  });

  test('recovers from a missing file and a corrupt index', () async {
    final e = (await store.add(await temp('m.pdf', 'm'), name: 'm.pdf')).entry;
    await store.fileOf(e).delete();
    final r1 = make();
    await r1.load();
    expect(r1.all, isEmpty, reason: 'entry without a file is dropped');

    final kept = (await r1.add(await temp('k.pdf', 'k'), name: 'k.pdf')).entry;
    await File(p.join(root.path, 'data', 'library.json')).writeAsString('{not json');
    final r2 = make();
    await r2.load();
    expect(r2.active.single.storedName, kept.storedName, reason: 'orphan files are re-adopted');
    expect(File(p.join(root.path, 'data', 'library.json.corrupt')).existsSync(), isTrue);
  });

  test('concurrent imports serialize names, bytes and index persistence', () async {
    final sources = [for (var i = 0; i < 16; i++) await temp('concurrent-$i.pdf', 'document-$i')];
    final results = await Future.wait([for (final source in sources) store.add(source, name: 'Scan.pdf', move: false)]);
    expect(results.map((r) => r.entry.name.toLowerCase()).toSet(), hasLength(16));
    final recovered = make();
    await recovered.load();
    expect(recovered.active, hasLength(16));
    for (var i = 0; i < results.length; i++) {
      final entry = recovered.byId(results[i].entry.id)!;
      expect(await recovered.fileOf(entry).readAsString(), 'document-$i');
      expect(await sources[i].exists(), isTrue);
    }
  });

  test('failed mutation does not poison the queue and concurrent history is retained', () async {
    final e = (await store.add(await temp('queue.pdf', 'queue'), name: 'Queue.pdf')).entry;
    await expectLater(store.rename(e.id, '   '), throwsA(isA<LibraryException>()));
    await Future.wait([
      store.setFavorite(e.id, true),
      store.rename(e.id, 'Renamed'),
      store.recordHistory(e.id, 'Exported'),
      store.markOpened(e.id),
    ]);
    final recovered = make();
    await recovered.load();
    final entry = recovered.byId(e.id)!;
    expect(entry.favorite, isTrue);
    expect(entry.name, 'Renamed.pdf');
    expect(entry.openedAt, now);
    expect(entry.history.map((h) => h.action), ['Created', 'Renamed', 'Exported']);
  });

  test('rename, move and restore collisions never lose documents', () async {
    final a = (await store.add(await temp('collision-a.pdf', 'a'), name: 'Invoice.pdf')).entry;
    final b = (await store.add(await temp('collision-b.pdf', 'b'), name: 'B.pdf')).entry;
    final c = (await store.add(await temp('collision-c.pdf', 'c'), name: 'Invoice.pdf', folder: 'Work')).entry;
    expect((await store.rename(b.id, 'invoice')).name, 'invoice (2).pdf');
    await store.moveToFolder([c.id], '');
    expect(store.byId(c.id)!.name, 'Invoice (3).pdf');
    await store.trashItems([a.id]);
    final d = (await store.add(await temp('collision-d.pdf', 'd'), name: 'Invoice.pdf')).entry;
    await store.restore([a.id]);
    expect(store.byId(a.id)!.name, 'Invoice (4).pdf');
    final recovered = make();
    await recovered.load();
    for (final (entry, contents) in [(a, 'a'), (b, 'b'), (c, 'c'), (d, 'd')]) {
      expect(await recovered.fileOf(recovered.byId(entry.id)!).readAsString(), contents);
    }
  });

  test('default add never moves a managed library source away from its original', () async {
    final original = (await store.add(await temp('original.pdf', 'original'), name: 'Original.pdf')).entry;
    final result = await store.add(store.fileOf(original), name: 'Another.pdf');
    expect(await store.fileOf(original).readAsString(), 'original');
    expect(await store.fileOf(result.entry).readAsString(), 'original');
    expect(store.fileOf(original).path, isNot(store.fileOf(result.entry).path));
  });

  test('restart after interrupted trash and restore preserves ID, metadata and document bytes', () async {
    final e = (await store.add(await temp('interrupted.pdf', 'contents'), name: 'Report.pdf', folder: 'Work')).entry;
    await store.setFavorite(e.id, true);
    // Simulate process death after moving the file, before committing metadata.
    await store.fileOf(e).rename(p.join(store.trashDir.path, e.storedName));
    final afterTrash = make();
    await afterTrash.load();
    final trashed = afterTrash.trash.single;
    expect(trashed.id, e.id);
    expect(trashed.name, 'Report.pdf');
    expect(trashed.folder, 'Work');
    expect(trashed.favorite, isTrue);
    expect(await afterTrash.fileOf(trashed).readAsString(), 'contents');
    await afterTrash.fileOf(trashed).rename(p.join(afterTrash.libraryDir.path, e.storedName));
    final afterRestore = make();
    await afterRestore.load();
    expect(afterRestore.active.single.id, e.id);
    expect(afterRestore.active.single.inTrash, isFalse);
    expect(afterRestore.active.single.favorite, isTrue);
    expect(await afterRestore.fileOf(afterRestore.active.single).readAsString(), 'contents');
  });

  test('wrong-shape JSON, corrupt entries, same-stem files and orphan trash are recovered', () async {
    final active = (await store.add(await temp('valid.pdf', 'active'), name: 'Valid.pdf')).entry;
    final orphan = File(p.join(store.trashDir.path, active.storedName));
    await orphan.writeAsString('different trash contents');
    final secondOrphan = File(p.join(store.libraryDir.path, '${p.basenameWithoutExtension(active.storedName)}.txt'));
    await secondOrphan.writeAsString('other extension');
    await store.indexFile.writeAsString(
      jsonEncode({
        'version': 1,
        'entries': [
          active.toJson(),
          {'id': 42},
          null,
        ],
      }),
    );
    final repaired = make();
    await repaired.load();
    expect(repaired.active, hasLength(2));
    expect(repaired.trash, hasLength(1));
    expect(repaired.all.map((e) => e.id).toSet(), hasLength(3));
    expect(repaired.byId(active.id)!.name, 'Valid.pdf');
    expect(await repaired.fileOf(repaired.trash.single).readAsString(), 'different trash contents');
    expect(await File('${store.indexFile.path}.corrupt').exists(), isTrue);
    await repaired.indexFile.writeAsString('[]');
    final another = make();
    await another.load();
    expect(another.all, hasLength(3));
    expect(await File('${store.indexFile.path}.corrupt').exists(), isTrue);
  });

  test('destination collision preserves both stored files instead of overwriting', () async {
    final a = (await store.add(await temp('physical.pdf', 'active'), name: 'Physical.pdf')).entry;
    final collision = File(p.join(store.trashDir.path, a.storedName));
    await collision.writeAsString('different bytes');
    await expectLater(store.trashItems([a.id]), throwsA(isA<LibraryException>()));
    expect(await collision.readAsString(), 'different bytes');
    expect(await store.fileOf(a).readAsString(), 'active');
  });

  test('trash-only deletion refuses a restored item, deleting no active document', () async {
    final a = (await store.add(await temp('restore.pdf', 'restored'), name: 'Restore.pdf')).entry;
    await store.trashItems([a.id]);
    await store.restore([a.id]);
    await expectLater(store.purge([a.id], trashOnly: true), throwsA(isA<LibraryException>()));
    expect(store.active.single.id, a.id);
    expect(await store.fileOf(store.active.single).readAsString(), 'restored');
  });

  test('bulk move with a stale ID leaves all selected metadata unchanged', () async {
    final a = (await store.add(await temp('move-a.pdf', 'a'), name: 'A.pdf')).entry;
    await expectLater(store.moveToFolder([a.id, 'missing'], 'Work'), throwsA(isA<LibraryException>()));
    expect(store.byId(a.id)!.folder, '');
    expect(store.byId(a.id)!.history.map((h) => h.action), ['Created']);
    final recovered = make();
    await recovered.load();
    expect(recovered.byId(a.id)!.folder, '');
    expect(await recovered.fileOf(recovered.byId(a.id)!).readAsString(), 'a');
  });

  test('failed index write rolls back the entire bulk move and leaves queue usable', () async {
    final a = (await store.add(await temp('move-a.pdf', 'a'), name: 'A.pdf')).entry;
    final b = (await store.add(await temp('move-b.pdf', 'b'), name: 'B.pdf')).entry;
    // Deterministically block the temporary index write without touching either document.
    final blocked = Directory('${store.indexFile.path}.tmp');
    await blocked.create();
    await expectLater(store.moveToFolder([a.id, b.id], 'Work'), throwsA(isA<LibraryException>()));
    expect(store.active.map((e) => e.folder), everyElement(''));
    expect(store.active.map((e) => e.history.length), everyElement(1));
    await blocked.delete();
    final recovered = make();
    await recovered.load();
    expect(recovered.active.map((e) => e.folder), everyElement(''));
    await store.moveToFolder([a.id, b.id], 'Work');
    expect(store.active.map((e) => e.folder), everyElement('Work'));
  });

  test('name helpers', () {
    expect(derivedName('report.pdf', 'compressed'), 'report_compressed.pdf');
    expect(derivedName('photo.jpeg', 'small', extension: 'webp'), 'photo_small.webp');
    expect(uniqueName('a.pdf', ['A.PDF']), 'a (2).pdf');
    expect(uniqueName('a (2).pdf', ['a (2).pdf']), 'a (3).pdf');
    expect(sanitizeFileName('  ..x:y?.pdf'), 'x_y_.pdf');
    expect(sanitizeFileName('file.${List.filled(150, 'x').join()}').length, 120);
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(5 * 1024 * 1024), '5.00 MB');
  });
}
