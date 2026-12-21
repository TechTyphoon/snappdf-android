import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snappdf/app/app.dart';
import 'package:snappdf/core/files/library_store.dart';
import 'package:snappdf/core/files/workspace.dart';
import 'package:snappdf/core/platform/native_api.dart';
import 'package:snappdf/core/providers.dart';

class _IncomingApi extends NativeApi {
  _IncomingApi(this.values);
  List<Object?> values;

  @override
  void attachIncomingHandler() {}

  @override
  Future<T?> call<T>(String method, [Map<String, Object?>? args]) async {
    if (method != 'app.takeIncoming') return null;
    final batch = values;
    values = [];
    return batch as T;
  }
}

Map<String, Object?> _picked(String path, String name) => {
  'path': path,
  'name': name,
  'size': 13,
  'mime': 'application/pdf',
};

void main() {
  test('incoming bridge decoding preserves valid files and all failure outcomes', () async {
    final api = _IncomingApi([
      {'error': NativeError.tooLarge},
      _picked('/tmp/synthetic.pdf', 'sample.pdf'),
      {'path': '/tmp/malformed-only'},
      null,
      {'error': NativeError.io},
    ]);
    final outcome = await api.takeIncoming();
    expect(outcome.files.single.name, 'sample.pdf');
    expect(outcome.errors, [NativeError.tooLarge, NativeError.io, NativeError.io, NativeError.io]);
    final drained = await api.takeIncoming();
    expect(drained.files, isEmpty);
    expect(drained.errors, isEmpty);
  });

  testWidgets('incoming share keeps successful imports when another source fails', (tester) async {
    final root = Directory.systemTemp.createTempSync('snappdf_incoming');
    addTearDown(() => root.deleteSync(recursive: true));
    final ws = Workspace(root: Directory(p.join(root.path, 'docs')), cache: Directory(p.join(root.path, 'cache')));
    late LibraryStore store;
    late _IncomingApi api;
    await tester.runAsync(() async {
      await ws.ensure();
      store = LibraryStore(
        libraryDir: ws.libraryDir,
        trashDir: ws.trashDir,
        indexFile: File(p.join(ws.dataDir.path, 'index.json')),
      );
      await store.load();
      final fixture = File(p.join(root.path, 'fixture.pdf'))..writeAsStringSync('%PDF synthetic');
      api = _IncomingApi([
        {'error': NativeError.tooLarge},
        _picked(p.join(root.path, 'missing.pdf'), 'missing.pdf'),
        _picked(fixture.path, 'fixture.pdf'),
      ]);
    });
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workspaceProvider.overrideWithValue(ws),
            libraryStoreProvider.overrideWithValue(store),
            nativeApiProvider.overrideWithValue(api),
          ],
          child: const SnapApp(),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    for (var i = 0; i < 20 && store.active.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(store.active.single.name, 'fixture.pdf');
    expect(find.text('fixture.pdf'), findsWidgets);
    expect(find.textContaining('Could not import 2 file(s)'), findsOneWidget);
    expect(find.textContaining('512 MB import limit'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Warm share: no success still surfaces the failure while preserving the
    // previously imported library document.
    api.values = [
      {'error': NativeError.io},
    ];
    // The warm batch contains no disk I/O. Invoke it in the test's fake-async
    // zone so the previous snackbar's dismiss future and animation are drained
    // before the messenger is torn down.
    api.onIncomingAvailable?.call();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not import 1 file(s)'), findsOneWidget);
    expect(store.active.single.name, 'fixture.pdf');
    expect(tester.takeException(), isNull);
    tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first).removeCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
