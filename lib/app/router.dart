import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/design/widgets.dart';
import '../core/files/library_store.dart';
import '../core/tooling/inputs.dart';
import '../features/files/files_screen.dart';
import '../features/home/home_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/tools/tool_registry.dart';
import '../features/viewer/pdf_viewer_screen.dart';
import '../features/viewer/simple_viewers.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

GoRouter buildRouter() => GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: '/home',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => AppShell(shell: shell),
      branches: [
        StatefulShellBranch(
          routes: [GoRoute(path: '/home', builder: (_, _) => const HomeScreen())],
        ),
        StatefulShellBranch(
          routes: [GoRoute(path: '/tools', builder: (_, _) => const ToolsScreen())],
        ),
        StatefulShellBranch(
          routes: [GoRoute(path: '/files', builder: (_, _) => const FilesScreen())],
        ),
        StatefulShellBranch(
          routes: [GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen())],
        ),
      ],
    ),
    GoRoute(
      path: '/tool/:id',
      parentNavigatorKey: rootNavigatorKey,
      builder: (context, state) {
        final tool = toolById(state.pathParameters['id']!);
        if (tool == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const EmptyState(icon: Icons.help_outline, title: 'Tool not found'),
          );
        }
        final inputs = state.extra is List<InputFile> ? state.extra as List<InputFile> : const <InputFile>[];
        return tool.build(inputs);
      },
    ),
    GoRoute(path: '/search', parentNavigatorKey: rootNavigatorKey, builder: (_, _) => const SearchScreen()),
    GoRoute(
      path: '/result',
      parentNavigatorKey: rootNavigatorKey,
      builder: (_, state) => state.extra is Widget ? state.extra! as Widget : const _MissingFilePage(),
    ),
    GoRoute(
      path: '/viewer',
      parentNavigatorKey: rootNavigatorKey,
      builder: (_, state) =>
          state.extra is LibraryEntry ? PdfViewerScreen(entry: state.extra! as LibraryEntry) : const _MissingFilePage(),
    ),
    GoRoute(
      path: '/image-viewer',
      parentNavigatorKey: rootNavigatorKey,
      builder: (_, state) => state.extra is LibraryEntry
          ? ImageViewerScreen(entry: state.extra! as LibraryEntry)
          : const _MissingFilePage(),
    ),
    GoRoute(
      path: '/text-viewer',
      parentNavigatorKey: rootNavigatorKey,
      builder: (_, state) => state.extra is LibraryEntry
          ? TextViewerScreen(entry: state.extra! as LibraryEntry)
          : const _MissingFilePage(),
    ),
    GoRoute(
      path: '/continue',
      parentNavigatorKey: rootNavigatorKey,
      builder: (_, state) => state.extra is LibraryEntry
          ? ContinueScreen(entryId: (state.extra! as LibraryEntry).id)
          : const _MissingFilePage(),
    ),
  ],
);

class _MissingFilePage extends StatelessWidget {
  const _MissingFilePage();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Open file')),
    body: EmptyState(
      icon: Icons.folder_open_outlined,
      title: 'Choose a file first',
      message: 'Open a document from your library to continue.',
      action: FilledButton(onPressed: () => context.go('/files'), child: const Text('Go to Files')),
    ),
  );
}

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  static const _destinations = [
    NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Home'),
    NavigationDestination(icon: Icon(Icons.apps_outlined), selectedIcon: Icon(Icons.apps_rounded), label: 'Tools'),
    NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder_rounded), label: 'Files'),
    NavigationDestination(
      icon: Icon(Icons.settings_outlined),
      selectedIcon: Icon(Icons.settings_rounded),
      label: 'Settings',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 840 && size.height >= 480;
    void go(int i) => shell.goBranch(i, initialLocation: i == shell.currentIndex);
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            SafeArea(
              right: false,
              child: NavigationRail(
                selectedIndex: shell.currentIndex,
                onDestinationSelected: go,
                labelType: NavigationRailLabelType.all,
                destinations: [
                  for (final d in _destinations)
                    NavigationRailDestination(icon: d.icon, selectedIcon: d.selectedIcon, label: Text(d.label)),
                ],
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: shell),
          ],
        ),
      );
    }
    final largeLabels = MediaQuery.textScalerOf(context).scale(12) >= 18;
    return Scaffold(
      body: shell,
      bottomNavigationBar: largeLabels
          ? _LargeLabelNavigation(destinations: _destinations, selectedIndex: shell.currentIndex, onSelected: go)
          : NavigationBar(selectedIndex: shell.currentIndex, onDestinationSelected: go, destinations: _destinations),
    );
  }
}

/// A wrapping navigation layout for accessibility font sizes; no truncated
/// destination labels or text-scale overrides on a small display.
class _LargeLabelNavigation extends StatelessWidget {
  const _LargeLabelNavigation({required this.destinations, required this.selectedIndex, required this.onSelected});

  final List<NavigationDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLowest,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final minWidth = MediaQuery.textScalerOf(context).scale(76);
              final columns = constraints.maxWidth / 4 >= minWidth ? 4 : 2;
              final width = (constraints.maxWidth - (columns - 1) * 4) / columns;
              return Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (var i = 0; i < destinations.length; i++)
                    SizedBox(
                      width: width,
                      child: Semantics(
                        selected: i == selectedIndex,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.all(8),
                            backgroundColor: i == selectedIndex ? scheme.secondaryContainer : null,
                            foregroundColor: i == selectedIndex ? scheme.onSecondaryContainer : scheme.onSurface,
                          ),
                          onPressed: () => onSelected(i),
                          child: Row(
                            children: [
                              i == selectedIndex
                                  ? destinations[i].selectedIcon ?? destinations[i].icon
                                  : destinations[i].icon,
                              const SizedBox(width: 4),
                              Expanded(child: Text(destinations[i].label)),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
