import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:snappdf/app/app.dart';
import 'package:snappdf/app/router.dart';
import 'package:snappdf/core/files/library_store.dart';
import 'package:snappdf/core/files/workspace.dart';
import 'package:snappdf/core/platform/native_api.dart';
import 'package:snappdf/core/providers.dart';
import 'package:snappdf/features/tools/tool_registry.dart';

/// This is a route-entry test on the real Android Flutter engine and real
/// native method channel. The only intercepted calls are unexpected external
/// activities or persistent writes: route entry must never perform those.
class _AuditedNativeApi extends NativeApi {
  final List<String> calls = [];
  final List<String> unexpected = [];

  static const explicitOnly = {
    'io.scan',
    'io.camera',
    'io.pickFiles',
    'io.saveAs',
    'io.pickFolder',
    'io.exportToFolder',
    'io.share',
    'io.print',
    'app.sendFeedback',
    'secure.write',
    'secure.delete',
  };

  @override
  Future<T?> call<T>(String method, [Map<String, Object?>? args]) {
    calls.add(method);
    if (explicitOnly.contains(method)) {
      unexpected.add(method);
      return Future<T?>.error(StateError('Route entry unexpectedly invoked $method'));
    }
    return super.call<T>(method, args);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('actual Android route entry: shell and every registered tool', (tester) async {
    await pdfrxFlutterInitialize();
    final root = await (await getApplicationDocumentsDirectory()).createTemp('route-smoke-');
    final cache = await (await getTemporaryDirectory()).createTemp('route-smoke-');
    final ws = Workspace(root: root, cache: cache);
    await ws.ensure();
    final store = LibraryStore(
      libraryDir: ws.libraryDir,
      trashDir: ws.trashDir,
      indexFile: File(p.join(ws.dataDir.path, 'library.json')),
    );
    await store.load();

    final api = _AuditedNativeApi();
    final router = buildRouter();
    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workspaceProvider.overrideWithValue(ws),
            libraryStoreProvider.overrideWithValue(store),
            nativeApiProvider.overrideWithValue(api),
          ],
          child: SnapApp(router: router, handleIncoming: false),
        ),
      );
      await tester.pumpAndSettle();

      for (final (route, marker) in [
        ('/home', 'Quick actions'),
        ('/tools', 'Organize PDF'),
        ('/files', 'No files yet'),
        ('/settings', 'Appearance'),
      ]) {
        router.go(route);
        await tester.pumpAndSettle();
        expect(find.text(marker), findsWidgets, reason: route);
        expect(tester.takeException(), isNull, reason: route);
        debugPrint('SNAPPDF_ROUTE_ENTRY_PASS $route');
      }
      router.go('/home');
      await tester.pumpAndSettle();

      expect(allTools.length, 33);
      expect(allTools.map((tool) => tool.id).toSet().length, 33);
      for (final tool in allTools) {
        final route = '/tool/${tool.id}';
        unawaited(router.push(route));
        await tester.pumpAndSettle();
        expect(router.canPop(), isTrue, reason: route);
        expect(tester.takeException(), isNull, reason: route);
        final bars = tester.widgetList<AppBar>(find.byType(AppBar)).toList();
        expect(bars, isNotEmpty, reason: route);
        final titles = bars.map((bar) => bar.title).whereType<Text>().map((text) => text.data ?? '').toList();
        expect(titles.any((title) => title.trim().isNotEmpty), isTrue, reason: 'missing title on $route');

        if (tool.id == 'scan') {
          // Wait for the real Google Play services module-availability result.
          // Never launch the scanner, camera, or a permission prompt here.
          for (var i = 0; i < 50; i++) {
            if (find.text('Start scanning').evaluate().isNotEmpty ||
                find.text('Scanner not available').evaluate().isNotEmpty) {
              break;
            }
            await tester.pump(const Duration(milliseconds: 200));
          }
          expect(api.calls, contains('io.scannerAvailable'));
          expect(
            find.text('Start scanning').evaluate().isNotEmpty ||
                find.text('Scanner not available').evaluate().isNotEmpty,
            isTrue,
            reason: 'scanner must expose an explicit action or a fallback notice',
          );
          expect(api.calls, isNot(contains('io.scan')));
          expect(api.calls, isNot(contains('io.camera')));
        }
        expect(api.unexpected, isEmpty, reason: 'route $route caused external side effects');
        expect(tester.takeException(), isNull, reason: route);
        debugPrint('SNAPPDF_ROUTE_ENTRY_PASS $route title=${titles.join('|')}');
        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('Quick actions'), findsOneWidget, reason: 'back from $route');
        expect(tester.takeException(), isNull, reason: 'back from $route');
      }

      // Missing payloads are not valid document routes; they must display
      // recoverable error UI rather than crash an externally restored route.
      for (final route in ['/viewer', '/image-viewer', '/text-viewer', '/continue', '/result']) {
        unawaited(router.push(route));
        await tester.pumpAndSettle();
        expect(find.text('Choose a file first'), findsOneWidget, reason: route);
        expect(tester.takeException(), isNull, reason: route);
        router.pop();
        await tester.pumpAndSettle();
        debugPrint('SNAPPDF_ROUTE_NEGATIVE_PASS $route');
      }
      expect(api.unexpected, isEmpty);
      expect(store.all, isEmpty, reason: 'route-only audit must not create documents');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      router.dispose();
      if (await root.exists()) await root.delete(recursive: true);
      if (await cache.exists()) await cache.delete(recursive: true);
    }
  });
}
