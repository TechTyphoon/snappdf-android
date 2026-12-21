import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/design/widgets.dart';
import '../../core/files/file_kind.dart';
import '../../core/platform/native_api.dart';
import '../../core/providers.dart';
import '../pdf/convert_tools.dart';

final _storageProvider = FutureProvider.autoDispose<({int library, int trash, int temp})>((ref) async {
  ref.watch(libraryProvider);
  final ws = ref.watch(workspaceProvider);
  return (
    library: await ws.directorySize(ws.libraryDir),
    trash: await ws.directorySize(ws.trashDir),
    temp: await ws.directorySize(ws.cache),
  );
});

/// Where "Send feedback" goes. Same address as the Play Console feedback channel.
const feedbackEmail = 'techtyphoon.html@gmail.com';

final _versionProvider = FutureProvider.autoDispose<String?>((ref) async {
  try {
    final v = await ref.watch(nativeApiProvider).appVersion();
    if (v == null || v.name.isEmpty) return null;
    return v.name;
  } catch (_) {
    return null;
  }
});

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final ctrl = ref.read(settingsProvider.notifier);
    final storage = ref.watch(_storageProvider);
    final version = ref.watch(_versionProvider).value;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: ListView(
              children: [
                const SectionHeader('Appearance', padding: EdgeInsets.fromLTRB(Gaps.page, Gaps.s, Gaps.page, Gaps.s)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Gaps.page),
                  child: Wrap(
                    spacing: Gaps.s,
                    runSpacing: Gaps.xs,
                    children: [
                      for (final (mode, label, icon) in [
                        (ThemeMode.system, 'System', Icons.brightness_auto_outlined),
                        (ThemeMode.light, 'Light', Icons.light_mode_outlined),
                        (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
                      ])
                        ChoiceChip(
                          avatar: Icon(icon, size: 20),
                          label: Text(label),
                          selected: settings.themeMode == mode,
                          onSelected: (selected) {
                            if (selected) ctrl.setThemeMode(mode);
                          },
                        ),
                    ],
                  ),
                ),
                const SectionHeader('Defaults'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Gaps.page),
                  child: LabeledSlider(
                    label: 'Default photo quality',
                    value: settings.defaultJpegQuality.toDouble(),
                    min: 10,
                    max: 100,
                    divisions: 10,
                    onChanged: (v) => ctrl.update((s) => s.copyWith(defaultJpegQuality: v.round())),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Gaps.page, Gaps.m, Gaps.page, Gaps.s),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Text recognition language', style: t.titleSmall),
                      RadioGroup<String>(
                        groupValue: ocrScripts.containsKey(settings.ocrScript) ? settings.ocrScript : 'latin',
                        onChanged: (v) {
                          if (v != null) ctrl.update((s) => s.copyWith(ocrScript: v));
                        },
                        child: Column(
                          children: [
                            for (final entry in ocrScripts.entries)
                              RadioListTile<String>(
                                contentPadding: EdgeInsets.zero,
                                value: entry.key,
                                title: Text(entry.value),
                              ),
                          ],
                        ),
                      ),
                      Text('Telugu OCR is not supported.', style: t.bodySmall),
                    ],
                  ),
                ),
                SwitchListTile(
                  value: settings.stripPdfMetadata,
                  onChanged: (v) => ctrl.update((s) => s.copyWith(stripPdfMetadata: v)),
                  title: const Text('Remove PDF metadata when compressing'),
                ),
                ListTile(
                  title: const Text('Author name for comments'),
                  subtitle: Text(settings.authorName.isEmpty ? 'Not set' : settings.authorName),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () async {
                    final c = TextEditingController(text: settings.authorName);
                    final v = await showDialog<String>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('Author name'),
                        content: TextField(
                          controller: c,
                          autofocus: true,
                          decoration: const InputDecoration(labelText: 'Name (optional)'),
                        ),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, c.text.trim()),
                            child: const Text('Save'),
                          ),
                        ],
                      ),
                    );
                    if (v != null) await ctrl.update((s) => s.copyWith(authorName: v));
                  },
                ),
                const SectionHeader('Storage'),
                storage.when(
                  loading: () => const ListTile(title: Text('Calculating…')),
                  error: (e, _) => ListTile(title: Text('Could not calculate: $e')),
                  data: (s) => Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.inventory_2_outlined),
                        title: const Text('Your files'),
                        subtitle: Text(formatBytes(s.library)),
                      ),
                      ListTile(
                        leading: const Icon(Icons.delete_outline_rounded),
                        title: const Text('Trash'),
                        subtitle: Text(formatBytes(s.trash)),
                      ),
                      ListTile(
                        leading: const Icon(Icons.cleaning_services_outlined),
                        title: const Text('Temporary files'),
                        subtitle: Text('Intermediate files from processing · ${formatBytes(s.temp)}'),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(Gaps.page, 0, Gaps.page, Gaps.s),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () async {
                              try {
                                await ref.read(workspaceProvider).cleanWork(maxAge: const Duration(hours: 24));
                                await ref.read(nativeApiProvider).cleanTemp(maxAge: const Duration(hours: 24));
                                ref.invalidate(_storageProvider);
                                if (context.mounted) showMessage(context, 'Old temporary file cleanup finished');
                              } catch (_) {
                                ref.invalidate(_storageProvider);
                                if (context.mounted) showMessage(context, 'Could not clear every temporary file.');
                              }
                            },
                            child: const Text('Clear temporary files'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SectionHeader('Privacy'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Gaps.page),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(Gaps.l),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Your documents stay on this device', style: t.titleSmall),
                          const SizedBox(height: Gaps.s),
                          Text(
                            '• PDF editing, compression, OCR and background removal use on-device processing.\n'
                            '• The release app does not request internet permission. Google Play services and ML Kit may communicate separately for their own services.\n'
                            '• Files are stored in the app’s private storage and excluded from cloud backups.\n'
                            '• Saved signatures are encrypted with a key kept in the Android Keystore.\n'
                            '• Save, Share and Print send files to the destination you choose.\n'
                            '• The document scanner requires Google Play services; you can select images instead if unavailable.',
                            style: t.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SectionHeader('About'),
                ListTile(
                  leading: const Icon(Icons.feedback_outlined),
                  title: const Text('Send feedback'),
                  subtitle: const Text('Report a problem or suggest an idea by email'),
                  onTap: () async {
                    final api = ref.read(nativeApiProvider);
                    try {
                      await api.sendFeedback(
                        email: feedbackEmail,
                        subject: 'SnapPDF feedback',
                        body: 'What happened, or what would you like SnapPDF to do?\n\n',
                      );
                    } on NativeError catch (e) {
                      if (context.mounted) showMessage(context, e.message);
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: const Text('SnapPDF'),
                  subtitle: version == null ? null : Text('Version $version'),
                  onTap: () =>
                      showAboutDialog(context: context, applicationName: 'SnapPDF', applicationVersion: version),
                ),
                ListTile(
                  leading: const Icon(Icons.gavel_outlined),
                  title: const Text('Open-source licences'),
                  onTap: () => showLicensePage(context: context, applicationName: 'SnapPDF'),
                ),
                const SizedBox(height: Gaps.xxl),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
