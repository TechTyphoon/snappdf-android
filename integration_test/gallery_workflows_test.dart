import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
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
import 'package:snappdf/core/settings.dart';
import 'package:snappdf/core/tooling/inputs.dart';

/// Candidate-only actual Flutter Android screen capture. Existing functional
/// integration tests remain unchanged. Inputs are the two synthetic PDFs from
/// the host gallery fixture generator, embedded here so no SAF/ADB picker is
/// needed and no real documents are read. Routing injects the selected library
/// input; all resulting processing is triggered by actual production widgets.
/// Only run with coordinator's installed-candidate/device identity + lock.
const _run = String.fromEnvironment('SNAPPDF_GALLERY_RUN', defaultValue: '');
const _designName = '01_Design_review.pdf';
const _summaryName = '02_Project_summary.pdf';
const _designFixture =
    'JVBERi0xLjQKJc/Pz88KMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9Db3VudCAzIC9LaWRzIFs2IDAgUiA4IDAgUiAxMCAwIFJdID4+CmVuZG9iagozIDAgb2JqCjw8IC9UeXBlIC9Gb250IC9TdWJ0eXBlIC9UeXBlMSAvQmFzZUZvbnQgL0hlbHZldGljYSA+PgplbmRvYmoKNCAwIG9iago8PCAvVHlwZSAvRm9udCAvU3VidHlwZSAvVHlwZTEgL0Jhc2VGb250IC9IZWx2ZXRpY2EtQm9sZCA+PgplbmRvYmoKNSAwIG9iago8PCAgL0xlbmd0aCA5OTIgPj4Kc3RyZWFtCjEgMSAxIHJnIDAgMCA1OTUgODQyIHJlIGYKMC4xNiAwLjI1IDAuNTMgcmcgMCA2NTIgNTk1IDE5MCByZSBmCjEgMSAxIHJnIEJUIC9GQiAxMiBUZiA1NCA3ODcgVGQgKFNUVURJTyAvIERFTU8gRE9DVU1FTlQpIFRqIEVUCjEgMSAxIHJnIEJUIC9GQiA0MyBUZiA1NCA3MDkgVGQgKDAxKSBUaiBFVAoxIDEgMSByZyBCVCAvRkIgMzAgVGYgMTQ0IDcxNiBUZCAoRGVzaWduIGJyaWVmKSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRkIgMTUgVGYgNTQgNjAyIFRkIChQUk9KRUNUIFJFVklFVykgVGogRVQKMC44MSAwLjg0IDAuODkgcmcgNTQgNTgyIDQ4NyAxIHJlIGYKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0ZCIDE3IFRmIDU0IDUzMiBUZCAoR29hbCkgVGogRVQKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0YgMTQgVGYgNTQgNTA2IFRkIChDcmVhdGUgYSBzaW1wbGUsIHJlbGlhYmxlIGRvY3VtZW50IHdvcmtmbG93LikgVGogRVQKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0ZCIDE3IFRmIDU0IDQ1MCBUZCAoRGVsaXZlcmFibGVzKSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRiAxNCBUZiA1NCA0MjQgVGQgKEEgY2xlYXIgcHJvcG9zYWwsIHJldmlldyBub3RlcyBhbmQgZmluYWwgUERGLikgVGogRVQKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0ZCIDE3IFRmIDU0IDM2OCBUZCAoUmV2aWV3IG5vdGVzKSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRiAxNCBUZiA1NCAzNDIgVGQgKENvbmZpcm0gbGF5b3V0IGFuZCBmaWxlIHJlcXVpcmVtZW50cy4pIFRqIEVUCjAuMTIgMC4xNiAwLjIyIHJnIEJUIC9GQiAxNyBUZiA1NCAyODYgVGQgKFN0YXR1cykgVGogRVQKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0YgMTQgVGYgNTQgMjYwIFRkIChEcmFmdCByZWFkeSBmb3IgcmV2aWV3LikgVGogRVQKMC4zNSAwLjQwIDAuNDYgcmcgQlQgL0YgMTEgVGYgNTQgNjQgVGQgKFNZTlRIRVRJQyBTQU1QTEUgLSBOTyBQRVJTT05BTCBJTkZPUk1BVElPTikgVGogRVQKCmVuZHN0cmVhbQplbmRvYmoKNiAwIG9iago8PCAvVHlwZSAvUGFnZSAvUGFyZW50IDIgMCBSIC9NZWRpYUJveCBbMCAwIDU5NSA4NDJdIC9Db250ZW50cyA1IDAgUiAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9GIDMgMCBSIC9GQiA0IDAgUiA+PiA+PiA+PgplbmRvYmoKNyAwIG9iago8PCAgL0xlbmd0aCA5NjIgPj4Kc3RyZWFtCjEgMSAxIHJnIDAgMCA1OTUgODQyIHJlIGYKMC4wOSAwLjQyIDAuNDIgcmcgMCA2NTIgNTk1IDE5MCByZSBmCjEgMSAxIHJnIEJUIC9GQiAxMiBUZiA1NCA3ODcgVGQgKFNUVURJTyAvIERFTU8gRE9DVU1FTlQpIFRqIEVUCjEgMSAxIHJnIEJUIC9GQiA0MyBUZiA1NCA3MDkgVGQgKDAyKSBUaiBFVAoxIDEgMSByZyBCVCAvRkIgMzAgVGYgMTQ0IDcxNiBUZCAoUmV2aWV3IG5vdGVzKSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRkIgMTUgVGYgNTQgNjAyIFRkIChGRUVEQkFDSykgVGogRVQKMC44MSAwLjg0IDAuODkgcmcgNTQgNTgyIDQ4NyAxIHJlIGYKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0ZCIDE3IFRmIDU0IDUzMiBUZCAoUmVhZGFiaWxpdHkpIFRqIEVUCjAuMTIgMC4xNiAwLjIyIHJnIEJUIC9GIDE0IFRmIDU0IDUwNiBUZCAoVXNlIGNvbnNpc3RlbnQgaGVhZGluZ3MgYW5kIG1hcmdpbnMuKSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRkIgMTcgVGYgNTQgNDUwIFRkIChRdWFsaXR5KSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRiAxNCBUZiA1NCA0MjQgVGQgKENoZWNrIG91dHB1dCBiZWZvcmUgc2hhcmluZy4pIFRqIEVUCjAuMTIgMC4xNiAwLjIyIHJnIEJUIC9GQiAxNyBUZiA1NCAzNjggVGQgKEFjdGlvbikgVGogRVQKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0YgMTQgVGYgNTQgMzQyIFRkIChDb25maXJtIHRoZSBzZWNvbmQgcGFnZSBpcyBsZWdpYmxlLikgVGogRVQKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0ZCIDE3IFRmIDU0IDI4NiBUZCAoTmV4dCBzdGVwKSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRiAxNCBUZiA1NCAyNjAgVGQgKFByZXBhcmUgdGhlIGNsaWVudCBoYW5kb2ZmLikgVGogRVQKMC4zNSAwLjQwIDAuNDYgcmcgQlQgL0YgMTEgVGYgNTQgNjQgVGQgKFNZTlRIRVRJQyBTQU1QTEUgLSBOTyBQRVJTT05BTCBJTkZPUk1BVElPTikgVGogRVQKCmVuZHN0cmVhbQplbmRvYmoKOCAwIG9iago8PCAvVHlwZSAvUGFnZSAvUGFyZW50IDIgMCBSIC9NZWRpYUJveCBbMCAwIDU5NSA4NDJdIC9Db250ZW50cyA3IDAgUiAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9GIDMgMCBSIC9GQiA0IDAgUiA+PiA+PiA+PgplbmRvYmoKOSAwIG9iago8PCAgL0xlbmd0aCA5NTAgPj4Kc3RyZWFtCjEgMSAxIHJnIDAgMCA1OTUgODQyIHJlIGYKMC41NiAwLjMwIDAuMTMgcmcgMCA2NTIgNTk1IDE5MCByZSBmCjEgMSAxIHJnIEJUIC9GQiAxMiBUZiA1NCA3ODcgVGQgKFNUVURJTyAvIERFTU8gRE9DVU1FTlQpIFRqIEVUCjEgMSAxIHJnIEJUIC9GQiA0MyBUZiA1NCA3MDkgVGQgKDAzKSBUaiBFVAoxIDEgMSByZyBCVCAvRkIgMzAgVGYgMTQ0IDcxNiBUZCAoSGFuZG9mZikgVGogRVQKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0ZCIDE1IFRmIDU0IDYwMiBUZCAoRklOQUwgQ0hFQ0tMSVNUKSBUaiBFVAowLjgxIDAuODQgMC44OSByZyA1NCA1ODIgNDg3IDEgcmUgZgowLjEyIDAuMTYgMC4yMiByZyBCVCAvRkIgMTcgVGYgNTQgNTMyIFRkIChDaGVjayAwMSkgVGogRVQKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0YgMTQgVGYgNTQgNTA2IFRkIChWZXJpZnkgcGFnZSBvcmRlciBhbmQgdGl0bGVzLikgVGogRVQKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0ZCIDE3IFRmIDU0IDQ1MCBUZCAoQ2hlY2sgMDIpIFRqIEVUCjAuMTIgMC4xNiAwLjIyIHJnIEJUIC9GIDE0IFRmIDU0IDQyNCBUZCAoQ29uZmlybSB0aGUgc2F2ZWQgZG9jdW1lbnQgb3BlbnMuKSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRkIgMTcgVGYgNTQgMzY4IFRkIChDaGVjayAwMykgVGogRVQKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0YgMTQgVGYgNTQgMzQyIFRkIChLZWVwIGEgc2VwYXJhdGUgb3JpZ2luYWwgY29weS4pIFRqIEVUCjAuMTIgMC4xNiAwLjIyIHJnIEJUIC9GQiAxNyBUZiA1NCAyODYgVGQgKFJlYWR5KSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRiAxNCBUZiA1NCAyNjAgVGQgKERlbW8gY2hlY2tsaXN0IGNvbXBsZXRlLikgVGogRVQKMC4zNSAwLjQwIDAuNDYgcmcgQlQgL0YgMTEgVGYgNTQgNjQgVGQgKFNZTlRIRVRJQyBTQU1QTEUgLSBOTyBQRVJTT05BTCBJTkZPUk1BVElPTikgVGogRVQKCmVuZHN0cmVhbQplbmRvYmoKMTAgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFCb3ggWzAgMCA1OTUgODQyXSAvQ29udGVudHMgOSAwIFIgL1Jlc291cmNlcyA8PCAvRm9udCA8PCAvRiAzIDAgUiAvRkIgNCAwIFIgPj4gPj4gPj4KZW5kb2JqCnhyZWYKMCAxMQowMDAwMDAwMDAwIDY1NTM1IGYgCjAwMDAwMDAwMTUgMDAwMDAgbiAKMDAwMDAwMDA2NCAwMDAwMCBuIAowMDAwMDAwMTM0IDAwMDAwIG4gCjAwMDAwMDAyMDQgMDAwMDAgbiAKMDAwMDAwMDI3OSAwMDAwMCBuIAowMDAwMDAxMzIzIDAwMDAwIG4gCjAwMDAwMDE0NTggMDAwMDAgbiAKMDAwMDAwMjQ3MiAwMDAwMCBuIAowMDAwMDAyNjA3IDAwMDAwIG4gCjAwMDAwMDM2MDkgMDAwMDAgbiAKdHJhaWxlcgo8PCAvU2l6ZSAxMSAvUm9vdCAxIDAgUiA+PgpzdGFydHhyZWYKMzc0NQolJUVPRgo=';
const _summaryFixture =
    'JVBERi0xLjQKJc/Pz88KMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9Db3VudCAxIC9LaWRzIFs2IDAgUl0gPj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL0ZvbnQgL1N1YnR5cGUgL1R5cGUxIC9CYXNlRm9udCAvSGVsdmV0aWNhID4+CmVuZG9iago0IDAgb2JqCjw8IC9UeXBlIC9Gb250IC9TdWJ0eXBlIC9UeXBlMSAvQmFzZUZvbnQgL0hlbHZldGljYS1Cb2xkID4+CmVuZG9iago1IDAgb2JqCjw8ICAvTGVuZ3RoIDgwMCA+PgpzdHJlYW0KMSAxIDEgcmcgMCAwIDU5NSA4NDIgcmUgZgowLjI0IDAuMjcgMC4zNiByZyAwIDY1MiA1OTUgMTkwIHJlIGYKMSAxIDEgcmcgQlQgL0ZCIDEyIFRmIDU0IDc4NyBUZCAoU1RVRElPIC8gREVNTyBET0NVTUVOVCkgVGogRVQKMSAxIDEgcmcgQlQgL0ZCIDQzIFRmIDU0IDcwOSBUZCAoMDQpIFRqIEVUCjEgMSAxIHJnIEJUIC9GQiAzMCBUZiAxNDQgNzE2IFRkIChTdW1tYXJ5KSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRkIgMTUgVGYgNTQgNjAyIFRkIChQUk9KRUNUIFNVTU1BUlkpIFRqIEVUCjAuODEgMC44NCAwLjg5IHJnIDU0IDU4MiA0ODcgMSByZSBmCjAuMTIgMC4xNiAwLjIyIHJnIEJUIC9GQiAxNyBUZiA1NCA1MzIgVGQgKFNjb3BlKSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRiAxNCBUZiA1NCA1MDYgVGQgKFByZXBhcmUgYSBzaW5nbGUgcmV2aWV3IHBhY2thZ2UuKSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRkIgMTcgVGYgNTQgNDUwIFRkIChPd25lcikgVGogRVQKMC4xMiAwLjE2IDAuMjIgcmcgQlQgL0YgMTQgVGYgNTQgNDI0IFRkIChEZW1vIHRlYW0pIFRqIEVUCjAuMTIgMC4xNiAwLjIyIHJnIEJUIC9GQiAxNyBUZiA1NCAzNjggVGQgKERlbGl2ZXJ5KSBUaiBFVAowLjEyIDAuMTYgMC4yMiByZyBCVCAvRiAxNCBUZiA1NCAzNDIgVGQgKFJldmlldyBhbmQgc2hhcmUgdGhlIGNvbXBsZXRlZCBQREYuKSBUaiBFVAowLjM1IDAuNDAgMC40NiByZyBCVCAvRiAxMSBUZiA1NCA2NCBUZCAoU1lOVEhFVElDIFNBTVBMRSAtIE5PIFBFUlNPTkFMIElORk9STUFUSU9OKSBUaiBFVAoKZW5kc3RyZWFtCmVuZG9iago2IDAgb2JqCjw8IC9UeXBlIC9QYWdlIC9QYXJlbnQgMiAwIFIgL01lZGlhQm94IFswIDAgNTk1IDg0Ml0gL0NvbnRlbnRzIDUgMCBSIC9SZXNvdXJjZXMgPDwgL0ZvbnQgPDwgL0YgMyAwIFIgL0ZCIDQgMCBSID4+ID4+ID4+CmVuZG9iagp4cmVmCjAgNwowMDAwMDAwMDAwIDY1NTM1IGYgCjAwMDAwMDAwMTUgMDAwMDAgbiAKMDAwMDAwMDA2NCAwMDAwMCBuIAowMDAwMDAwMTIxIDAwMDAwIG4gCjAwMDAwMDAxOTEgMDAwMDAgbiAKMDAwMDAwMDI2NiAwMDAwMCBuIAowMDAwMDAxMTE4IDAwMDAwIG4gCnRyYWlsZXIKPDwgL1NpemUgNyAvUm9vdCAxIDAgUiA+PgpzdGFydHhyZWYKMTI1MwolJUVPRgo=';

class _Harness {
  _Harness(this.root, this.cache, this.output, this.ws, this.store, this.api, this.router, this.design, this.summary);
  final Directory root;
  final Directory cache;
  final Directory output;
  final Workspace ws;
  final LibraryStore store;
  final NativeApi api;
  final GoRouter router;
  final LibraryEntry design;
  final LibraryEntry summary;

  static Future<_Harness> create(WidgetTester tester) async {
    expect(Platform.isAndroid, isTrue, reason: 'actual Android capture only');
    expect(
      RegExp(r'^[A-Za-z0-9_-]{1,60}$').hasMatch(_run),
      isTrue,
      reason: 'Pass --dart-define=SNAPPDF_GALLERY_RUN=<unique-run-id>',
    );
    await pdfrxFlutterInitialize();
    final docs = await getApplicationDocumentsDirectory();
    final root = await docs.createTemp('gallery-test-');
    final cache = await (await getTemporaryDirectory()).createTemp('gallery-test-');
    final output = Directory(p.join(docs.path, 'gallery-captures', _run));
    await output.create(recursive: true);
    final ws = Workspace(root: root, cache: cache);
    await ws.ensure();
    final store = LibraryStore(
      libraryDir: ws.libraryDir,
      trashDir: ws.trashDir,
      indexFile: File(p.join(ws.dataDir.path, 'library.json')),
    );
    await store.load();
    final fixtureDir = await ws.newWorkDir();
    Future<LibraryEntry> add(String name, String base64) async {
      final f = File(p.join(fixtureDir.path, name));
      await f.writeAsBytes(base64Decode(base64), flush: true);
      return (await store.add(f, name: name, move: false, action: 'Imported')).entry;
    }

    final design = await add(_designName, _designFixture);
    final summary = await add(_summaryName, _summaryFixture);
    final api = NativeApi();
    final router = buildRouter();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workspaceProvider.overrideWithValue(ws),
          libraryStoreProvider.overrideWithValue(store),
          nativeApiProvider.overrideWithValue(api),
          initialSettingsProvider.overrideWithValue(const AppSettings(themeMode: ThemeMode.light)),
        ],
        child: SnapApp(router: router, handleIncoming: false),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Quick actions'), findsOneWidget);
    return _Harness(root, cache, output, ws, store, api, router, design, summary);
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    router.dispose();
    if (await root.exists()) await root.delete(recursive: true);
    if (await cache.exists()) await cache.delete(recursive: true);
    // Evidence directory is deliberately separate and retained.
  }

  Future<void> unchanged() async {
    final d = await store.fileOf(design).readAsBytes();
    final s = await store.fileOf(summary).readAsBytes();
    expect(d, orderedEquals(base64Decode(_designFixture)));
    expect(s, orderedEquals(base64Decode(_summaryFixture)));
  }

  InputFile input(LibraryEntry e) => InputFile.fromEntry(store, e);

  LibraryEntry result(String name) {
    final matching = store.active.where((e) => e.name == name).toList();
    expect(matching, hasLength(1));
    return matching.single;
  }

  /// Reopen result with independent PDFium, then compare matching actual
  /// text marker on each page and native engine page count.
  Future<Map<String, Object?>> verifyPdf(LibraryEntry entry, List<String> pageMarkers, {String? requiredText}) async {
    final path = store.fileOf(entry).path;
    expect((await api.pdfInfo(path)).pageCount, pageMarkers.length);
    final document = await PdfDocument.openFile(path);
    try {
      expect(document.pages.length, pageMarkers.length);
      for (var i = 0; i < pageMarkers.length; i++) {
        final text = (await document.pages[i].loadStructuredText()).fullText;
        expect(text, contains(pageMarkers[i]), reason: 'Output page ${i + 1}');
        if (i == 0 && requiredText != null) expect(text, contains(requiredText));
      }
    } finally {
      await document.dispose();
    }
    final raw = await File(path).readAsBytes();
    expect(raw.length, entry.size);
    final actualHash = sha256.convert(raw).toString();
    expect(actualHash, entry.sha256);
    await unchanged();
    return {
      'name': entry.name,
      'pages': pageMarkers.length,
      'bytes': raw.length,
      'sha256': actualHash,
      'markers': pageMarkers,
      'annotation': requiredText,
      'original_design_sha256': design.sha256,
      'original_summary_sha256': summary.sha256,
    };
  }

  Future<void> persist(
    String stem,
    List<int> png,
    Map<String, Object?> metadata, {
    LibraryEntry? verifiedResult,
  }) async {
    final bytes = Uint8List.fromList(png);
    expect(bytes.length, greaterThan(24));
    expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    final header = ByteData.sublistView(bytes);
    expect(header.getUint32(16), greaterThan(0));
    expect(header.getUint32(20), greaterThan(0));
    final pngFile = File(p.join(output.path, '$stem.png'));
    final metaFile = File(p.join(output.path, '$stem.json'));
    expect(await pngFile.exists(), isFalse, reason: 'unique screenshot run ID required');
    expect(await metaFile.exists(), isFalse);
    if (verifiedResult != null) {
      final exported = File(p.join(output.path, '$stem-verified.pdf'));
      expect(await exported.exists(), isFalse);
      await store.fileOf(verifiedResult).copy(exported.path);
    }
    await pngFile.writeAsBytes(bytes, flush: true);
    await metaFile.writeAsString(
      jsonEncode({
        ...metadata,
        'screen': stem,
        'screenshot_sha256': sha256.convert(bytes).toString(),
        'width_px': header.getUint32(16),
        'height_px': header.getUint32(20),
        'source': 'actual Android Flutter integration screenshot',
        'input_selection': 'synthetic fixture selected via route input; SAF not exercised',
      }),
      flush: true,
    );
    debugPrint('SNAPPDF_GALLERY_CAPTURE_PASS ${pngFile.path} ${bytes.length} bytes');
  }
}

Future<void> waitFor(WidgetTester tester, Finder finder, {int seconds = 45}) async {
  final elapsed = Stopwatch()..start();
  while (finder.evaluate().isEmpty && elapsed.elapsed < Duration(seconds: seconds)) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(tester.takeException(), isNull);
  expect(finder, findsWidgets);
}

Future<void> click(WidgetTester tester, Finder finder) async {
  await waitFor(tester, finder);
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> enableCapture(IntegrationTestWidgetsFlutterBinding binding, WidgetTester tester) async {
  // Android screenshot callback retains converted surface until test teardown,
  // so invoke exactly once per testWidgets, not once per screenshot.
  await binding.convertFlutterSurfaceToImage();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Gallery capture requires an explicit unique run ID and a dedicated device.
  // Standard CI integration runs should not create screenshot artifacts.
  if (_run.isEmpty) {
    testWidgets('gallery capture (opt-in via SNAPPDF_GALLERY_RUN)', (tester) async {}, skip: true);
    return;
  }

  testWidgets('gallery viewer: real PDF search and 1 -> 2 -> 1 navigation', (tester) async {
    final h = await _Harness.create(tester);
    try {
      unawaited(h.router.push('/viewer', extra: h.design));
      await waitFor(tester, find.text('Page 1 of 3'));
      await click(tester, find.byTooltip('Next page'));
      await waitFor(tester, find.text('Page 2 of 3'));
      await click(tester, find.byTooltip('Previous page'));
      await waitFor(tester, find.text('Page 1 of 3'));
      final enabledSearch = find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == 'Search' && w.onPressed != null,
      );
      await click(tester, enabledSearch);
      final field = find.byType(TextField);
      await waitFor(tester, field);
      await tester.enterText(field, 'workflow');
      await waitFor(tester, find.text('1/1'));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump(const Duration(milliseconds: 400));
      final metadata = await h.verifyPdf(h.design, ['PROJECT REVIEW', 'FEEDBACK', 'FINAL CHECKLIST']);
      await enableCapture(binding, tester);
      expect(find.text('1/1'), findsOneWidget);
      expect(find.text('Page 1 of 3'), findsOneWidget);
      final png = await binding.takeScreenshot('08-viewer');
      await h.persist('08-viewer', png, {...metadata, 'search': 'workflow 1/1', 'page_navigation': '1 -> 2 -> 1'});
    } finally {
      await h.dispose(tester);
    }
  });

  testWidgets('gallery merge: real merge UI and independently verified saved PDF', (tester) async {
    final h = await _Harness.create(tester);
    try {
      unawaited(h.router.push('/tool/merge_pdf', extra: [h.input(h.design), h.input(h.summary)]));
      await waitFor(tester, find.text('4 pages in total'));
      await click(tester, find.text('Merge 2 files'));
      await waitFor(tester, find.text('Merged 2 PDFs'), seconds: 90);
      expect(find.text('Output opens as a valid PDF'), findsOneWidget);
      expect(find.text('4 pages (found 4)'), findsOneWidget);
      final result = h.result('Merged.pdf');
      final metadata = await h.verifyPdf(result, ['PROJECT REVIEW', 'FEEDBACK', 'FINAL CHECKLIST', 'PROJECT SUMMARY']);
      await enableCapture(binding, tester);
      expect(find.text('Merged 2 PDFs'), findsOneWidget);
      final png = await binding.takeScreenshot('04-merge');
      await h.persist('04-merge', png, metadata, verifiedResult: result);
    } finally {
      await h.dispose(tester);
    }
  });

  testWidgets('gallery annotation: real stamp and extracted APPROVED text in saved PDF', (tester) async {
    final h = await _Harness.create(tester);
    try {
      unawaited(h.router.push('/tool/edit_pdf', extra: [h.input(h.design)]));
      await waitFor(tester, find.text('Page 1 of 3'));
      final toolbar = find.byWidgetPredicate(
        (w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.horizontal,
      );
      expect(toolbar, findsOneWidget);
      final stamp = find.text('Stamp');
      await tester.scrollUntilVisible(stamp, 140, scrollable: toolbar, maxScrolls: 20);
      await click(tester, stamp);
      await waitFor(tester, find.text('Add stamp'));
      await click(tester, find.text('APPROVED'));
      final save = find.byWidgetPredicate(
        (w) => w is FilledButton && w.onPressed != null && w.child is Text && (w.child! as Text).data == 'Save',
      );
      await waitFor(tester, save);
      await enableCapture(binding, tester);
      final editPng = await binding.takeScreenshot('03-annotate');
      await click(tester, save);
      await waitFor(tester, find.text('Changes saved'), seconds: 90);
      expect(find.text('Output opens as a valid PDF'), findsOneWidget);
      expect(find.text('3 pages (found 3)'), findsOneWidget);
      final result = h.result('01_Design_review_edited.pdf');
      final metadata = await h.verifyPdf(result, [
        'PROJECT REVIEW',
        'FEEDBACK',
        'FINAL CHECKLIST',
      ], requiredText: 'APPROVED');
      final resultPng = await binding.takeScreenshot('03-annotate-result');
      // Save the earlier active editor screenshot only after the actual
      // output was independently reopened, verified and original hashes checked.
      await h.persist('03-annotate', editPng, metadata);
      await h.persist('03-annotate-result', resultPng, metadata, verifiedResult: result);
    } finally {
      await h.dispose(tester);
    }
  });
}
