import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/design/widgets.dart';
import '../core/files/library_store.dart';
import '../core/platform/native_api.dart';
import '../core/providers.dart';
import '../core/tooling/tool_scaffold.dart';
import 'router.dart';
import 'theme.dart';

class SnapApp extends ConsumerStatefulWidget {
  const SnapApp({super.key, this.router, this.handleIncoming = true});
  final GoRouter? router;
  final bool handleIncoming;

  @override
  ConsumerState<SnapApp> createState() => _SnapAppState();
}

class _SnapAppState extends ConsumerState<SnapApp> {
  late final GoRouter _router = widget.router ?? buildRouter();
  NativeApi? _incomingApi;
  bool _incomingReady = false;
  bool _takingIncoming = false;
  bool _incomingPending = false;

  @override
  void initState() {
    super.initState();
    if (widget.handleIncoming) {
      final api = ref.read(nativeApiProvider);
      _incomingApi = api;
      api.onIncomingAvailable = _scheduleIncoming;
      api.attachIncomingHandler();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _incomingReady = true;
        _scheduleIncoming();
      });
    }
    unawaited(ref.read(workspaceProvider).cleanWork());
  }

  void _scheduleIncoming() {
    if (!mounted) return;
    _incomingPending = true;
    if (_incomingReady && !_takingIncoming) unawaited(_takeIncoming());
  }

  /// Serializes notifications from the cold-start and warm-intent paths.
  Future<void> _takeIncoming() async {
    _takingIncoming = true;
    try {
      while (_incomingPending && mounted) {
        _incomingPending = false;
        try {
          final result = await _incomingApi!.takeIncoming();
          if (!mounted) return;
          final failures = [...result.errors];
          final entries = <LibraryEntry>[];
          final lib = ref.read(libraryProvider.notifier);
          for (final f in result.files) {
            try {
              entries.add((await lib.addImported(f.path, f.name)).entry);
            } catch (_) {
              failures.add(NativeError.io);
            }
            if (!mounted) return;
          }
          if (entries.isEmpty && failures.isEmpty) continue;
          final ctx = rootNavigatorKey.currentContext;
          if (ctx == null || !ctx.mounted) continue;
          if (failures.isNotEmpty) {
            // Keep successful imports accessible instead of opening a viewer
            // while hiding the failed ones.
            if (entries.isNotEmpty) _router.go('/files');
            final hint = failures.contains(NativeError.tooLarge)
                ? 'A file exceeds the 512 MB import limit. Choose a smaller file.'
                : 'Check file access and free storage, then try again.';
            final added = entries.isEmpty ? '' : 'Added ${entries.length} file(s). ';
            showMessage(ctx, '${added}Could not import ${failures.length} file(s). $hint');
          } else if (entries.length == 1) {
            openEntry(ctx, entries.first);
          } else {
            _router.go('/files');
            showMessage(ctx, 'Added ${entries.length} files');
          }
        } catch (_) {
          if (!mounted) return;
          final ctx = rootNavigatorKey.currentContext;
          if (ctx != null && ctx.mounted) {
            showMessage(ctx, 'Could not receive shared files. Open the source app and share again.');
          }
        }
      }
    } finally {
      _takingIncoming = false;
    }
  }

  @override
  void dispose() {
    _incomingApi?.onIncomingAvailable = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(settingsProvider.select((s) => s.themeMode));
    return MaterialApp.router(
      title: 'SnapPDF',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: mode,
      routerConfig: _router,
    );
  }
}
