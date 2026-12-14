import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/theme/app_theme.dart';
import '../../features/editor/services/editor_service.dart';
import '../../features/project/services/project_state.dart';
import '../../features/typst/services/typst_startup_check.dart';
import '../providers/status_providers.dart';

/// Bar along the bottom of the main window: the open file and caret position
/// on the left, compile state and Typst version on the right.
class AppStatusBar extends ConsumerWidget {
  const AppStatusBar({super.key});

  static const double height = 24;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    final projectPath = ref.watch(
      projectTreeProvider.select((s) => s.projectPath),
    );
    final editor = ref.watch(editorProvider);
    final activeIndex = editor.activeTabIndex;
    final activeTab = activeIndex != null && activeIndex < editor.tabs.length
        ? editor.tabs[activeIndex]
        : null;
    final cursor = ref.watch(editorCursorProvider);
    final compile = ref.watch(compileStatusProvider);
    final typst = ref.watch(typstStatusProvider);

    final left = <Widget>[];
    if (activeTab != null) {
      final shownPath =
          projectPath != null && p.isWithin(projectPath, activeTab.filePath)
          ? p.relative(activeTab.filePath, from: projectPath)
          : activeTab.filePath;
      left.add(
        Flexible(
          child: Tooltip(
            message: activeTab.filePath,
            child: Text(
              shownPath,
              style: style,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
        ),
      );
      if (cursor != null && cursor.filePath == activeTab.filePath) {
        left.add(_gap);
        left.add(Text('Ln ${cursor.line}, Col ${cursor.column}', style: style));
        if (cursor.selectedChars > 0) {
          left.add(_gap);
          left.add(Text('${cursor.selectedChars} selected', style: style));
        }
        left.add(_gap);
        left.add(Text('${cursor.lineCount} lines', style: style));
      }
      if (activeTab.isDirty) {
        left.add(_gap);
        left.add(Text('Modified', style: style));
      }
    } else if (projectPath != null) {
      left.add(
        Flexible(
          child: Text(
            p.basename(projectPath),
            style: style,
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
        ),
      );
    } else {
      left.add(Text('No project open', style: style));
    }

    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      child: Row(
        children: [
          Expanded(child: Row(children: left)),
          _gap,
          if (projectPath != null) ..._compileWidgets(context, compile, style),
          _gap,
          Text(_typstLabel(typst), style: style),
        ],
      ),
    );
  }

  static const _gap = SizedBox(width: 16);

  String _typstLabel(TypstStatus typst) {
    if (typst.isChecking) return 'Typst …';
    if (!typst.isInstalled) return 'Typst not installed';
    final version = typst.version;
    return version == null ? 'Typst' : 'Typst $version';
  }

  List<Widget> _compileWidgets(
    BuildContext context,
    CompileStatus compile,
    TextStyle? style,
  ) {
    final lang = compile.languageCode?.toUpperCase();
    final suffix = lang == null ? '' : ' ($lang)';
    switch (compile.phase) {
      case CompilePhase.idle:
        return const [];
      case CompilePhase.compiling:
        return [
          const SizedBox(
            width: 10,
            height: 10,
            child: CircularProgressIndicator(strokeWidth: 1.5),
          ),
          const SizedBox(width: 6),
          Text('Compiling$suffix…', style: style),
        ];
      case CompilePhase.succeeded:
        final at = TimeOfDay.fromDateTime(compile.finishedAt!).format(context);
        return [
          Icon(Icons.check_circle, size: 13, color: AppTheme.success(context)),
          const SizedBox(width: 4),
          Text('Compiled$suffix $at', style: style),
        ];
      case CompilePhase.failed:
        final error = Theme.of(context).colorScheme.error;
        return [
          Icon(Icons.error, size: 13, color: error),
          const SizedBox(width: 4),
          Tooltip(
            message: compile.message ?? '',
            child: Text(
              'Compile failed$suffix',
              style: style?.copyWith(color: error),
            ),
          ),
        ];
    }
  }
}
