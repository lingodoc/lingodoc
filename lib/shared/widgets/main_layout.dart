import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:split_view/split_view.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';
import '../providers/app_commands.dart';
import 'app_status_bar.dart';
import '../../features/project/services/chapter_creation_service.dart';
import '../../features/project/widgets/project_tree.dart';
import '../../features/project/widgets/new_project_wizard.dart';
import '../../features/project/services/project_state.dart';
import '../../features/editor/widgets/editor_tabs.dart';
import '../../features/editor/services/editor_service.dart';
import '../../features/preview/widgets/preview_panel.dart';
import '../../features/preview/services/detachable_window_service.dart';
import '../../features/preview/services/auto_refresh_service.dart';
import '../../features/editor/services/search_provider.dart';
import '../../features/settings/widgets/settings_dialog.dart';
import '../../features/settings/services/settings_service.dart';
import '../../features/screens/widgets/screen_picker_dialog.dart';
import '../../features/translation/services/translation_staleness.dart';
import '../../features/translation/services/translation_state_provider.dart';
import '../../features/todo/services/todo_provider.dart';
import '../../features/todo/widgets/tasks_panel.dart';

/// Whether the live PDF preview panel is shown. Turning it off removes the
/// preview from the layout and stops the auto-refresh compile loop — useful for
/// very large chapters where the constant recompile/render is too heavy.
class PreviewEnabledNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void set(bool value) => state = value;
  void toggle() => state = !state;
}

final previewEnabledProvider = NotifierProvider<PreviewEnabledNotifier, bool>(
  PreviewEnabledNotifier.new,
);

/// Whether the translation-staleness panel is shown below the editor.
class TranslationPanelVisibleNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
  void set(bool value) => state = value;
}

final translationPanelVisibleProvider =
    NotifierProvider<TranslationPanelVisibleNotifier, bool>(
      TranslationPanelVisibleNotifier.new,
    );

/// Intent for save action
class SaveIntent extends Intent {
  const SaveIntent();
}

/// Intent for opening the screen picker
class InsertScreenIntent extends Intent {
  const InsertScreenIntent();
}

/// Main application layout with 3-panel split view:
/// - Left: Project tree navigation
/// - Center: Code editor
/// - Right: PDF preview panel
class MainLayout extends ConsumerStatefulWidget {
  const MainLayout({super.key});

  @override
  ConsumerState<MainLayout> createState() => _MainLayoutState();
}

class _MainLayoutState extends ConsumerState<MainLayout> {
  late SplitViewController _splitController;
  bool _lastHidePreview = false;

  /// Focus node above every panel. Window-level shortcuts only fire while
  /// focus is somewhere below it, so it takes focus back whenever focus is
  /// left on nothing (at startup, or after a menu or dialog closes).
  final FocusNode _shortcutFocusNode = FocusNode(
    debugLabel: 'MainLayout shortcuts',
  );

  @override
  void initState() {
    super.initState();

    // Initialize controller with 3-panel layout (default)
    _splitController = SplitViewController(
      weights: [0.2, 0.4, 0.4],
      limits: [
        WeightLimit(min: 0.15, max: 0.30),
        WeightLimit(min: 0.30, max: 0.50),
        WeightLimit(min: 0.30, max: 0.50),
      ],
    );

    FocusManager.instance.addListener(_reclaimFocus);

    // Restore last opened project (or fall back to sample project)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoRestoreProject();
    });
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_reclaimFocus);
    _shortcutFocusNode.dispose();
    _splitController.dispose();
    super.dispose();
  }

  void _reclaimFocus() {
    if (!mounted || _shortcutFocusNode.hasFocus) return;
    // Leave focus alone while a menu or dialog is on top of this screen.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _shortcutFocusNode.requestFocus();
  }

  /// Restore the last opened project on startup, falling back to the sample project.
  Future<void> _autoRestoreProject() async {
    try {
      // Try to restore the last opened project
      final prefs = await ref.read(userPreferencesProvider.future);
      final lastPath = prefs.lastProjectPath;

      if (lastPath != null && await Directory(lastPath).exists()) {
        await ref.read(projectTreeProvider.notifier).loadProject(lastPath);
        return;
      }

      // Fall back to the bundled sample project
      final sampleProjectPath = p.join(
        Directory.current.path,
        'sample-project',
      );
      if (await Directory(sampleProjectPath).exists()) {
        await ref
            .read(projectTreeProvider.notifier)
            .loadProject(sampleProjectPath);

        await Future.delayed(const Duration(milliseconds: 500));

        final chapter04Path = p.join(
          sampleProjectPath,
          'chapters',
          '04-master-clock-screens.typ',
        );
        if (await File(chapter04Path).exists()) {
          await ref.read(editorProvider.notifier).openFile(chapter04Path);
        }
      }
    } catch (e) {
      // Failed to restore project - ignore silently
    }
  }

  /// Save the given project path as the last used project.
  Future<void> _saveLastProjectPath(String path) async {
    try {
      final prefs = await ref.read(userPreferencesProvider.future);
      await ref
          .read(userPreferencesProvider.notifier)
          .updatePreferences(prefs.copyWith(lastProjectPath: path));
    } catch (e) {
      // Non-critical, ignore
    }
  }

  @override
  Widget build(BuildContext context) {
    // Hide the preview panel when it is detached to its own window or the user
    // has switched it off manually.
    final isPreviewDetached = ref.watch(
      detachableWindowProvider.select((state) => state.isDetached),
    );
    final previewEnabled = ref.watch(previewEnabledProvider);
    final hidePreview = isPreviewDetached || !previewEnabled;

    // Update controller when the visible panel count changes
    if (hidePreview != _lastHidePreview) {
      _lastHidePreview = hidePreview;

      // Dispose old controller and create new one with correct panel count
      _splitController.dispose();

      if (hidePreview) {
        // 2-panel layout: recalculate weights to maintain proportions
        // When going from 3 panels to 2, redistribute the preview space to editor
        _splitController = SplitViewController(
          weights: [0.25, 0.75], // 25% tree, 75% editor
          limits: [
            WeightLimit(min: 0.15, max: 0.35), // Tree: 15-35%
            WeightLimit(min: 0.65, max: 0.85), // Editor: 65-85%
          ],
        );
      } else {
        // 3-panel layout: restore original distribution
        _splitController = SplitViewController(
          weights: [0.2, 0.4, 0.4], // 20% tree, 40% editor, 40% preview
          limits: [
            WeightLimit(min: 0.15, max: 0.30), // Tree: 15-30%
            WeightLimit(min: 0.30, max: 0.50), // Editor: 30-50%
            WeightLimit(min: 0.30, max: 0.50), // Preview: 30-50%
          ],
        );
      }
    }

    return Shortcuts(
      shortcuts: <LogicalKeySet, Intent>{
        LogicalKeySet(LogicalKeyboardKey.control, LogicalKeyboardKey.keyS):
            const SaveIntent(),
        LogicalKeySet(
          LogicalKeyboardKey.control,
          LogicalKeyboardKey.shift,
          LogicalKeyboardKey.keyS,
        ): const InsertScreenIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          SaveIntent: CallbackAction<SaveIntent>(
            onInvoke: (_) {
              _handleSave();
              return null;
            },
          ),
          InsertScreenIntent: CallbackAction<InsertScreenIntent>(
            onInvoke: (_) {
              _showScreenPicker(context);
              return null;
            },
          ),
        },
        child: CallbackShortcuts(
          bindings: _globalShortcuts(context),
          child: Focus(
            focusNode: _shortcutFocusNode,
            autofocus: true,
            child: Scaffold(
              appBar: _buildMenuBar(context),
              bottomNavigationBar: const AppStatusBar(),
              body: SplitView(
                key: ValueKey(
                  'split-view-${hidePreview ? "2-panel" : "3-panel"}',
                ),
                viewMode: SplitViewMode.Horizontal,
                gripSize: 5,
                gripColor: Theme.of(context).colorScheme.outlineVariant,
                gripColorActive: Theme.of(context).colorScheme.primary,
                // The grip itself is the handle; no dotted indicator on top.
                indicator: const SizedBox.shrink(),
                activeIndicator: const SizedBox.shrink(),
                controller: _splitController,
                children: hidePreview
                    ? [
                        // 2-panel layout: Tree + Editor only
                        _buildProjectPanel(),
                        _buildEditorPanel(),
                      ]
                    : [
                        // 3-panel layout: Tree + Editor + Preview
                        _buildProjectPanel(),
                        _buildEditorPanel(),
                        _buildPreviewPanel(),
                      ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Window-level keyboard shortcuts, matching the hints shown in the menus.
  /// (Save and Insert Screen are bound through [Shortcuts]/[Actions] above;
  /// Undo/Redo are handled by the focused text field.)
  Map<ShortcutActivator, VoidCallback> _globalShortcuts(BuildContext context) {
    return {
      const SingleActivator(
        LogicalKeyboardKey.keyN,
        control: true,
        shift: true,
      ): _handleNewProject,
      const SingleActivator(LogicalKeyboardKey.keyO, control: true):
          _handleOpenProject,
      const SingleActivator(LogicalKeyboardKey.keyN, control: true):
          _handleNewChapter,
      const SingleActivator(LogicalKeyboardKey.keyQ, control: true):
          _handleExit,
      const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
          _showFind(replace: false),
      const SingleActivator(LogicalKeyboardKey.keyH, control: true): () =>
          _showFind(replace: true),
      const SingleActivator(LogicalKeyboardKey.comma, control: true): () =>
          _showSettingsDialog(context),
      const SingleActivator(LogicalKeyboardKey.f5): _handleCompile,
      const SingleActivator(LogicalKeyboardKey.keyD, control: true): () =>
          detachableWindowService.openDetachedWindow(
            context: context,
            ref: ref,
          ),
    };
  }

  /// Menu bar with File, Edit, View, Help menus
  PreferredSizeWidget _buildMenuBar(BuildContext context) {
    final previewEnabled = ref.watch(previewEnabledProvider);
    return PreferredSize(
      preferredSize: const Size.fromHeight(40),
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          border: Border(
            bottom: BorderSide(color: Theme.of(context).dividerColor, width: 1),
          ),
        ),
        child: Row(
          children: [
            _MenuBarItem(
              label: 'File',
              items: [
                _MenuItem(
                  label: 'New Project...',
                  icon: Icons.create_new_folder,
                  shortcut: 'Ctrl+Shift+N',
                  onTap: () => _handleNewProject(),
                ),
                _MenuItem(
                  label: 'Open Project...',
                  icon: Icons.folder_open,
                  shortcut: 'Ctrl+O',
                  onTap: () => _handleOpenProject(),
                ),
                const _MenuDivider(),
                _MenuItem(
                  label: 'New Chapter...',
                  icon: Icons.note_add,
                  shortcut: 'Ctrl+N',
                  onTap: _handleNewChapter,
                ),
                _MenuItem(
                  label: 'Save',
                  icon: Icons.save,
                  shortcut: 'Ctrl+S',
                  onTap: _handleSave,
                ),
                const _MenuDivider(),
                _MenuItem(
                  label: 'Exit',
                  icon: Icons.exit_to_app,
                  shortcut: 'Ctrl+Q',
                  onTap: () => _handleExit(),
                ),
              ],
            ),
            _MenuBarItem(
              label: 'Edit',
              items: [
                _MenuItem(
                  label: 'Undo',
                  icon: Icons.undo,
                  shortcut: 'Ctrl+Z',
                  onTap: () => _sendEditorCommand(AppCommand.undo),
                ),
                _MenuItem(
                  label: 'Redo',
                  icon: Icons.redo,
                  shortcut: 'Ctrl+Y',
                  onTap: () => _sendEditorCommand(AppCommand.redo),
                ),
                const _MenuDivider(),
                _MenuItem(
                  label: 'Find...',
                  icon: Icons.search,
                  shortcut: 'Ctrl+F',
                  onTap: () => _showFind(replace: false),
                ),
                _MenuItem(
                  label: 'Replace...',
                  icon: Icons.find_replace,
                  shortcut: 'Ctrl+H',
                  onTap: () => _showFind(replace: true),
                ),
                const _MenuDivider(),
                _MenuItem(
                  label: 'Settings...',
                  icon: Icons.settings,
                  shortcut: 'Ctrl+,',
                  onTap: () => _showSettingsDialog(context),
                ),
              ],
            ),
            _MenuBarItem(
              label: 'Insert',
              items: [
                _MenuItem(
                  label: 'Screen…',
                  icon: Icons.screenshot_monitor,
                  shortcut: 'Ctrl+Shift+S',
                  onTap: () => _showScreenPicker(context),
                ),
              ],
            ),
            _MenuBarItem(
              label: 'View',
              items: [
                _MenuItem(
                  label: 'Compile & Preview',
                  icon: Icons.play_arrow,
                  shortcut: 'F5',
                  onTap: _handleCompile,
                ),
                const _MenuDivider(),
                _MenuItem(
                  label: 'Detach Preview',
                  icon: Icons.open_in_new,
                  shortcut: 'Ctrl+D',
                  onTap: () => detachableWindowService.openDetachedWindow(
                    context: context,
                    ref: ref,
                  ),
                ),
              ],
            ),
            _MenuBarItem(
              label: 'Help',
              items: [
                _MenuItem(
                  label: 'Documentation',
                  icon: Icons.help_outline,
                  onTap: _openDocumentation,
                ),
                _MenuItem(
                  label: 'About LingoDoc',
                  icon: Icons.info_outline,
                  onTap: () => _showAboutDialog(context),
                ),
              ],
            ),
            const Spacer(),
            // Manual preview on/off — switch the live preview off to make the
            // editor responsive on very large chapters.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: IconButton(
                icon: Icon(
                  previewEnabled ? Icons.visibility : Icons.visibility_off,
                  size: 18,
                ),
                tooltip: previewEnabled
                    ? 'Hide preview (stops auto-compile)'
                    : 'Show preview',
                onPressed: () {
                  final next = !previewEnabled;
                  ref.read(previewEnabledProvider.notifier).set(next);
                  if (!next) {
                    // Stop the compile loop immediately; the panel also stops it
                    // on dispose, but do it eagerly so nothing recompiles.
                    ref.read(autoRefreshServiceProvider).stop();
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProjectPanel() {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Project',
            icon: Icons.folder,
            actions: [
              IconButton(
                icon: const Icon(Icons.refresh, size: 18),
                tooltip: 'Refresh',
                onPressed: () => _handleRefreshProject(),
              ),
            ],
          ),
          const Expanded(child: ProjectTree()),
        ],
      ),
    );
  }

  Widget _buildEditorPanel() {
    final panelVisible = ref.watch(translationPanelVisibleProvider);
    // Combined task count (stale translations + TODO markers) for the badge.
    final translation = ref.watch(translationStateProvider);
    var totalStale = 0;
    for (final file in translation.files.values) {
      totalStale += totalStaleForFile(file);
    }
    var totalTodos = 0;
    for (final todos in ref.watch(todoProvider).values) {
      totalTodos += todos.length;
    }
    final totalTasks = totalStale + totalTodos;

    return Container(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Editor',
            icon: Icons.edit,
            actions: [
              IconButton(
                icon: _StaleBadgeIcon(count: totalTasks, active: panelVisible),
                tooltip: totalTasks > 0 ? '$totalTasks open task(s)' : 'Tasks',
                onPressed: () =>
                    ref.read(translationPanelVisibleProvider.notifier).toggle(),
              ),
              IconButton(
                icon: const Icon(Icons.settings, size: 18),
                tooltip: 'Editor Settings',
                onPressed: () => _showSettingsDialog(context, initialTab: 1),
              ),
            ],
          ),
          const Expanded(child: EditorTabs()),
          if (panelVisible)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: TasksPanel(
                onClose: () => ref
                    .read(translationPanelVisibleProvider.notifier)
                    .set(false),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPreviewPanel() {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Preview',
            icon: Icons.preview,
            actions: [
              IconButton(
                icon: const Icon(Icons.open_in_new, size: 18),
                tooltip: 'Detach Window',
                onPressed: () => detachableWindowService.openDetachedWindow(
                  context: context,
                  ref: ref,
                ),
              ),
            ],
          ),
          const Expanded(child: PreviewPanel()),
        ],
      ),
    );
  }

  Future<void> _handleNewProject() async {
    final projectPath = await showDialog<String>(
      context: context,
      builder: (context) => const NewProjectWizard(),
    );

    if (projectPath != null && mounted) {
      await ref.read(projectTreeProvider.notifier).loadProject(projectPath);
      await _saveLastProjectPath(projectPath);
    }
  }

  Future<void> _handleOpenProject() async {
    final result = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select LingoDoc Project Folder',
    );

    if (result != null && mounted) {
      await ref.read(projectTreeProvider.notifier).loadProject(result);
      await _saveLastProjectPath(result);
    }
  }

  void _handleRefreshProject() {
    ref.read(projectTreeProvider.notifier).refresh();
  }

  Future<void> _handleSave() async {
    final editorState = ref.read(editorProvider);
    final activeIndex = editorState.activeTabIndex;

    if (activeIndex != null) {
      await ref.read(editorProvider.notifier).saveTab(activeIndex);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Ask for a title and create the next numbered chapter in the open project.
  Future<void> _handleNewChapter() async {
    final projectPath = ref.read(projectTreeProvider).projectPath;
    if (projectPath == null) {
      _showMessage('Open a project before adding a chapter.');
      return;
    }
    final config = await ref.read(projectConfigProvider.future);
    if (!mounted) return;
    if (config == null || config.languages.isEmpty) {
      _showMessage(
        'This project has no languages in config.toml, so a multilingual '
        'chapter cannot be created.',
      );
      return;
    }

    final title = await showDialog<String>(
      context: context,
      builder: (context) => const _NewChapterDialog(),
    );
    if (title == null || !mounted) return;

    try {
      final result = await ChapterCreationService().createChapter(
        projectPath: projectPath,
        title: title,
        languages: config.languages,
      );
      await ref.read(projectTreeProvider.notifier).refresh();
      ref.read(projectTreeProvider.notifier).selectFile(result.filePath);
      await ref.read(editorProvider.notifier).openFile(result.filePath);
      _showMessage(
        result.includeAdded
            ? 'Created ${p.basename(result.filePath)} and added it to main.typ'
            : 'Created ${p.basename(result.filePath)}. main.typ was not '
                  'found — add the #include yourself.',
      );
    } catch (e) {
      _showMessage('Could not create chapter: $e');
    }
  }

  /// Undo / redo in the active editor tab.
  void _sendEditorCommand(AppCommand command) {
    if (ref.read(editorProvider).activeTab == null) {
      _showMessage('Open a file first.');
      return;
    }
    ref.read(appCommandProvider.notifier).send(command);
  }

  /// Show the find bar (optionally with the replace row) in the active editor.
  void _showFind({required bool replace}) {
    if (ref.read(editorProvider).activeTab == null) {
      _showMessage('Open a file first.');
      return;
    }
    ref.read(replaceVisibleProvider.notifier).set(replace);
    ref.read(searchProvider.notifier).show();
  }

  /// Compile the preview for the selected language.
  void _handleCompile() {
    if (ref.read(detachableWindowProvider).isDetached) {
      _showMessage(
        'The preview is in its own window — use Compile there, or close '
        'that window to bring the preview back.',
      );
      return;
    }
    if (!ref.read(previewEnabledProvider)) {
      // Showing the panel compiles as part of its first load.
      ref.read(previewEnabledProvider.notifier).set(true);
      return;
    }
    ref.read(appCommandProvider.notifier).send(AppCommand.compile);
  }

  Future<void> _openDocumentation() async {
    const url = 'https://github.com/lingodoc/lingodoc#readme';
    try {
      if (Platform.isWindows) {
        await Process.start('cmd', ['/c', 'start', '', url]);
      } else if (Platform.isMacOS) {
        await Process.start('open', [url]);
      } else {
        await Process.start('xdg-open', [url]);
      }
    } catch (e) {
      _showMessage('Documentation: $url');
    }
  }

  /// Quit, offering to save modified files first.
  Future<void> _handleExit() async {
    final dirtyCount = ref
        .read(editorProvider)
        .tabs
        .where((tab) => tab.isDirty)
        .length;

    if (dirtyCount > 0) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Unsaved Changes'),
          content: Text(
            dirtyCount == 1
                ? '1 file has unsaved changes.'
                : '$dirtyCount files have unsaved changes.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop('discard'),
              child: const Text('Exit Without Saving'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop('save'),
              child: const Text('Save All and Exit'),
            ),
          ],
        ),
      );
      if (choice == null) return;
      if (choice == 'save') {
        await ref.read(editorProvider.notifier).saveAll();
      }
    }

    await detachableWindowService.closeDetachedWindow();
    await windowManager.destroy();
  }

  void _showAboutDialog(BuildContext context) {
    showAboutDialog(
      context: context,
      applicationName: 'LingoDoc',
      applicationVersion: '0.1.0',
      applicationIcon: const Icon(Icons.description, size: 48),
      children: [
        const Text(
          'A cross-platform desktop application for authoring '
          'multilingual technical documentation using Typst.',
        ),
      ],
    );
  }

  void _showSettingsDialog(BuildContext context, {int initialTab = 0}) {
    showDialog(
      context: context,
      builder: (context) => SettingsDialog(initialTab: initialTab),
    );
  }

  void _showScreenPicker(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => const ScreenPickerDialog(),
    );
  }
}

/// Asks for the title of a new chapter; pops with the trimmed title.
class _NewChapterDialog extends StatefulWidget {
  const _NewChapterDialog();

  @override
  State<_NewChapterDialog> createState() => _NewChapterDialogState();
}

class _NewChapterDialogState extends State<_NewChapterDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _controller.text.trim();
    if (title.isNotEmpty) Navigator.of(context).pop(title);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New Chapter'),
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: _controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Chapter title',
            helperText:
                'Creates the next numbered file in chapters/ and adds it '
                'to main.typ',
            helperMaxLines: 2,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _controller.text.trim().isEmpty ? null : _submit,
          child: const Text('Create'),
        ),
      ],
    );
  }
}

/// Panel header with title and action buttons
class _PanelHeader extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> actions;

  const _PanelHeader({
    required this.title,
    required this.icon,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor, width: 1),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const Spacer(),
          ...actions,
        ],
      ),
    );
  }
}

/// Menu bar item with dropdown menu
class _MenuBarItem extends StatefulWidget {
  final String label;
  final List<Widget> items;

  const _MenuBarItem({required this.label, required this.items});

  @override
  State<_MenuBarItem> createState() => _MenuBarItemState();
}

class _MenuBarItemState extends State<_MenuBarItem> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<void>(
      offset: const Offset(0, 40),
      itemBuilder: (context) => widget.items
          .map(
            (item) => PopupMenuItem<void>(
              height: item is _MenuDivider ? 8 : 40,
              padding: EdgeInsets.zero,
              child: item,
            ),
          )
          .toList(),
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: _isHovered
              ? Theme.of(context).colorScheme.surfaceContainerHigh
              : Colors.transparent,
          child: Text(
            widget.label,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ),
    );
  }
}

/// Menu item with icon, label, and keyboard shortcut
class _MenuItem extends StatelessWidget {
  final String label;
  final IconData? icon;
  final String? shortcut;
  final VoidCallback onTap;

  const _MenuItem({
    required this.label,
    this.icon,
    this.shortcut,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        Navigator.of(context).pop();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18),
              const SizedBox(width: 12),
            ],
            Text(label),
            const Spacer(),
            if (shortcut != null)
              Text(
                shortcut!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Menu divider
class _MenuDivider extends StatelessWidget {
  const _MenuDivider();

  @override
  Widget build(BuildContext context) {
    return const Divider(height: 1);
  }
}

/// A translate icon with a small count badge when translations are out of date.
class _StaleBadgeIcon extends StatelessWidget {
  final int count;
  final bool active;

  const _StaleBadgeIcon({required this.count, required this.active});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = Icon(
      Icons.checklist,
      size: 18,
      color: active ? theme.colorScheme.primary : null,
    );
    if (count == 0) return icon;
    return Badge(
      label: Text('$count'),
      backgroundColor: theme.colorScheme.tertiary,
      child: icon,
    );
  }
}
