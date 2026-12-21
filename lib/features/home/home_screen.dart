import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/design/widgets.dart';
import '../../core/files/file_kind.dart';
import '../../core/providers.dart';
import '../../core/tooling/inputs.dart';
import '../../core/tooling/tool_scaffold.dart';
import '../files/file_tile.dart';
import '../tools/tool_registry.dart';

const _quick = ['images_to_pdf', 'compress_pdf', 'merge_pdf', 'sign_pdf'];

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  Future<void> _openPdf(BuildContext context, WidgetRef ref) async {
    try {
      final picked = await pickInputs(context, ref, accept: Accept.pdf);
      if (picked.isEmpty || !context.mounted) return;
      final f = picked.first;
      final store = ref.read(libraryStoreProvider);
      final entry = f.libraryId != null
          ? store.byId(f.libraryId!)
          : (await ref.read(libraryProvider.notifier).addImported(f.path, f.name)).entry;
      if (!context.mounted) return;
      if (entry == null) {
        showMessage(context, 'This file is no longer in your library.');
        return;
      }
      openEntry(context, entry);
    } catch (_) {
      if (context.mounted) showMessage(context, 'Could not open this PDF. Try choosing the file again.');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(libraryProvider);
    final store = ref.read(libraryStoreProvider);
    final recent = store.query().take(5).toList();
    final t = Theme.of(context).textTheme;
    final s = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(Gaps.page, Gaps.l, Gaps.page, 0),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const ToneIcon(Icons.description_rounded, size: 36),
                            const SizedBox(width: Gaps.m),
                            Expanded(child: Text('SnapPDF', style: t.headlineSmall)),
                          ],
                        ),
                        const SizedBox(height: Gaps.s),
                        Text('Work with your documents', style: t.bodyMedium!.copyWith(color: s.onSurfaceVariant)),
                        const SizedBox(height: Gaps.l),
                        Material(
                          type: MaterialType.transparency,
                          child: _SearchEntry(onTap: () => context.push('/search')),
                        ),
                        const SizedBox(height: Gaps.l),
                        _AdaptiveActions(
                          minItemWidth: 155,
                          equalHeight: true,
                          children: [
                            FilledButton(
                              onPressed: () => context.push('/tool/scan'),
                              style: FilledButton.styleFrom(padding: const EdgeInsets.all(Gaps.l)),
                              child: const _PrimaryLabel(Icons.document_scanner_outlined, 'Scan document'),
                            ),
                            OutlinedButton(
                              onPressed: () => _openPdf(context, ref),
                              style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(Gaps.l)),
                              child: const _PrimaryLabel(Icons.folder_open_rounded, 'Open a PDF'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SectionHeader('Quick actions')),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: Gaps.page),
                  sliver: SliverToBoxAdapter(
                    child: _AdaptiveActions(
                      minItemWidth: 145,
                      children: [
                        for (final id in _quick)
                          if (toolById(id) case final tool?)
                            ToolTile(
                              icon: tool.icon,
                              title: tool.title,
                              onTap: () => context.push('/tool/${tool.id}'),
                              tone: tool.tone,
                            ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SectionHeader(
                    'Recent files',
                    action: TextButton(onPressed: () => context.go('/files'), child: const Text('See all')),
                  ),
                ),
                if (recent.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Gaps.page),
                      child: Text(
                        'Files you create or open appear here.',
                        style: t.bodyMedium!.copyWith(color: s.onSurfaceVariant),
                      ),
                    ),
                  )
                else
                  SliverList.list(children: [for (final e in recent) LibraryFileTile(entry: e)]),
                const SliverToBoxAdapter(child: SectionHeader('More ways to work')),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: Gaps.page),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      children: [
                        const Divider(),
                        ToolTile(
                          icon: Icons.rule_rounded,
                          title: 'Smart File Fix',
                          subtitle: 'Plan a file conversion or size target, then check the result.',
                          tone: Tone.secondary,
                          onTap: () => context.push('/tool/smart_fix'),
                        ),
                        const Divider(),
                        ToolTile(
                          icon: Icons.photo_size_select_small_rounded,
                          title: 'Compress images',
                          subtitle: 'Resize or reduce file size',
                          tone: Tone.tertiary,
                          onTap: () => context.push('/tool/compress_image'),
                        ),
                        const Divider(),
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: Gaps.s),
                          leading: const Icon(Icons.apps_rounded),
                          title: const Text('Browse all tools'),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => context.go('/tools'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: Gaps.xxl)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PrimaryLabel extends StatelessWidget {
  const _PrimaryLabel(this.icon, this.label);
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 24),
      const SizedBox(width: Gaps.s),
      Expanded(child: Text(label)),
    ],
  );
}

/// Fit labels at their actual text scale and use available content width,
/// including when the shell's navigation rail reduces the tablet workspace.
class _AdaptiveActions extends StatelessWidget {
  const _AdaptiveActions({required this.children, required this.minItemWidth, this.equalHeight = false});
  final List<Widget> children;
  final double minItemWidth;
  final bool equalHeight;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final textScale = (MediaQuery.textScalerOf(context).scale(16) / 16).clamp(1.0, 3.0);
      final pairWidth = (constraints.maxWidth - Gaps.s) / 2;
      final twoColumns = pairWidth >= minItemWidth * textScale;
      if (equalHeight && twoColumns && children.length == 2) {
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: children[0]),
              const SizedBox(width: Gaps.s),
              Expanded(child: children[1]),
            ],
          ),
        );
      }
      return Wrap(
        spacing: Gaps.s,
        runSpacing: Gaps.s,
        children: [
          for (final child in children) SizedBox(width: twoColumns ? pairWidth : constraints.maxWidth, child: child),
        ],
      );
    },
  );
}

class ToolsScreen extends StatelessWidget {
  const ToolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tools'),
        actions: [
          IconButton(
            tooltip: 'Search tools',
            icon: const Icon(Icons.search_rounded),
            onPressed: () => context.push('/search'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: CustomScrollView(
              slivers: [
                for (final cat in ToolCategory.values) ...[
                  SliverToBoxAdapter(
                    child: SectionHeader(
                      cat.label,
                      padding: const EdgeInsets.fromLTRB(Gaps.page, Gaps.l, Gaps.page, Gaps.s),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: Gaps.page),
                    sliver: SliverToBoxAdapter(
                      child: _AdaptiveActions(
                        minItemWidth: 330,
                        children: [
                          for (final tool in allTools.where((t) => t.category == cat))
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Divider(),
                                ToolTile(
                                  icon: tool.icon,
                                  title: tool.title,
                                  subtitle: tool.subtitle,
                                  tone: tool.tone,
                                  onTap: () => context.push('/tool/${tool.id}'),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: Gaps.xxl)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Global search over tools and library files.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    ref.watch(libraryProvider);
    final store = ref.read(libraryStoreProvider);
    final tools = searchTools(_q);
    final files = _q.trim().isEmpty ? const [] : store.query(text: _q).take(20).toList();
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: Gaps.l),
          child: Material(
            type: MaterialType.transparency,
            child: SearchBar(
              autoFocus: true,
              hintText: 'Search tools and files',
              leading: const Icon(Icons.search_rounded),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
        ),
      ),
      body: ListView(
        children: [
          if (tools.isEmpty && files.isEmpty)
            EmptyState(
              icon: Icons.search_off_rounded,
              title: 'Nothing found',
              message: 'Try “compress”, “sign”, “jpg” or a file name.',
            ),
          if (tools.isNotEmpty)
            SectionHeader(
              'Tools (${tools.length})',
              padding: const EdgeInsets.fromLTRB(Gaps.page, Gaps.m, Gaps.page, Gaps.s),
            ),
          for (final tool in tools)
            ListTile(
              leading: ToneIcon(tool.icon, tone: tool.tone, size: 40),
              title: Text(tool.title),
              subtitle: Text(tool.subtitle),
              onTap: () => context.push('/tool/${tool.id}'),
            ),
          if (files.isNotEmpty) ...[
            SectionHeader('Files (${files.length})'),
            for (final e in files) LibraryFileTile(entry: e),
          ],
          if (_q.isEmpty)
            Padding(
              padding: const EdgeInsets.all(Gaps.page),
              child: Text('Tip: search by task, e.g. “reduce size”, “password”, “passport”.', style: t.bodySmall),
            ),
        ],
      ),
    );
  }
}

/// "Continue with…" — tools that accept a given file.
class ContinueScreen extends ConsumerWidget {
  const ContinueScreen({super.key, required this.entryId});
  final String entryId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.read(libraryStoreProvider);
    final entry = store.byId(entryId);
    if (entry == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(icon: Icons.help_outline, title: 'File not found'),
      );
    }
    final tools = allTools.where((t) => t.accepts.contains(entry.kind)).toList();
    return Scaffold(
      appBar: AppBar(title: Text('Continue with ${entry.name}', maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: ListView(
        children: [
          if (entry.kind == FileKind.pdf || entry.kind == FileKind.image || entry.kind == FileKind.text)
            ListTile(
              leading: const ToneIcon(Icons.visibility_outlined, tone: Tone.neutral, size: 40),
              title: const Text('Open'),
              onTap: () => openEntry(context, entry),
            ),
          for (final tool in tools)
            ListTile(
              leading: ToneIcon(tool.icon, tone: tool.tone, size: 40),
              title: Text(tool.title),
              subtitle: Text(tool.subtitle),
              onTap: () => context.push('/tool/${tool.id}', extra: [InputFile.fromEntry(store, entry)]),
            ),
        ],
      ),
    );
  }
}

/// Looks like a search field but is a button that opens the search page,
/// so it has one clear, full-size tap target for accessibility services.
class _SearchEntry extends StatelessWidget {
  const _SearchEntry({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: 'Search tools and files',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: s.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Radii.xl),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.xl),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Gaps.m),
              child: Row(
                children: [
                  const SizedBox(width: Gaps.l),
                  Icon(Icons.search_rounded, color: s.onSurface),
                  const SizedBox(width: Gaps.l),
                  Expanded(
                    child: Text('Search tools and files', style: t.bodyLarge!.copyWith(color: s.onSurfaceVariant)),
                  ),
                  const SizedBox(width: Gaps.l),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
