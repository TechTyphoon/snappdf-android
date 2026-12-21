import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snappdf/core/files/workspace.dart';
import 'package:snappdf/core/settings.dart';

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('snappdf_recovery');
  });
  tearDown(() => root.delete(recursive: true));

  test('concurrent setting writes retain the newest snapshot after reload', () async {
    final file = File(p.join(root.path, 'settings.json'));
    final store = JsonFileStore(file);
    final pending = <Future<void>>[];
    for (var i = 10; i <= 100; i += 5) {
      pending.add(store.write({'defaultJpegQuality': i, 'onboarded': true}));
    }
    await Future.wait(pending);
    final settings = AppSettings.fromJson((await JsonFileStore(file).read())!);
    expect(settings.defaultJpegQuality, 100);
    expect(settings.onboarded, isTrue);
  });

  test('damaged settings fallback safely without discarding valid fields', () async {
    final file = File(p.join(root.path, 'settings.json'));
    final store = JsonFileStore(file);
    await file.writeAsString('[]');
    expect(await store.read(), isNull);
    final settings = AppSettings.fromJson({
      'themeMode': 'dark',
      'defaultJpegQuality': 'bad',
      'authorName': 42,
      'ocrScript': 'unsupported',
      'stripPdfMetadata': null,
      'onboarded': true,
    });
    expect(settings.themeMode, ThemeMode.dark);
    expect(settings.defaultJpegQuality, 88);
    expect(settings.authorName, '');
    expect(settings.ocrScript, 'latin');
    expect(settings.stripPdfMetadata, isTrue);
    expect(settings.onboarded, isTrue);
  });

  test('temporary cleanup keeps work created in this session', () async {
    final cache = Directory(p.join(root.path, 'cache'));
    final ws = Workspace(root: Directory(p.join(root.path, 'documents')), cache: cache);
    await ws.ensure();
    final current = await ws.newWorkFile('open-input.pdf');
    await File(current).writeAsString('current');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await ws.cleanWork(maxAge: Duration.zero);
    expect(await File(current).readAsString(), 'current');
  });
}
