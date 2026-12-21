import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_test.dart' show GoRouterHelper, Harness, pumpApp, settle, tapAndWait, tapChip;

void main() {
  late Harness h;
  setUp(() async => h = await Harness.create());
  tearDown(() => h.root.deleteSync(recursive: true));

  testWidgets('deleting filtered trash matches keeps hidden documents', (tester) async {
    final (a, b) = (await tester.runAsync(() async {
      final a = await h.seed('Alpha.pdf', 'alpha');
      final b = await h.seed('Beta.pdf', 'beta');
      await h.store.trashItems([a.id, b.id]);
      return (a, b);
    }))!;
    await pumpApp(tester, h, size: const Size(800, 1000));
    GoRouterHelper.of(tester).go('/files');
    await tester.pumpAndSettle();
    await tapChip(tester, 'Trash');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Alpha');
    await tester.pumpAndSettle();
    expect(find.text('Alpha.pdf'), findsOneWidget);
    expect(find.text('Beta.pdf'), findsNothing);
    // Open the dialog in the real event loop too: its asynchronous confirm
    // continuation performs actual disk writes, not just fake-clock tasks.
    await tapAndWait(tester, find.text('Delete matches'));
    expect(find.text('These 1 file(s) will be permanently deleted.'), findsOneWidget);
    await tapAndWait(tester, find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester);
    expect(h.store.trash.map((e) => e.id), [b.id]);
    expect(h.store.byId(a.id), isNull);
    expect(await tester.runAsync(() => h.store.fileOf(a.copyWith(deletedAt: DateTime.now())).exists()), isFalse);
    expect(await tester.runAsync(() => h.store.fileOf(h.store.trash.single).readAsString()), 'beta');
  });
}
