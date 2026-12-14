import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Caret position of the editor that is currently shown, for the status bar.
@immutable
class EditorCursorInfo {
  const EditorCursorInfo({
    required this.filePath,
    required this.line,
    required this.column,
    required this.lineCount,
    this.selectedChars = 0,
  });

  final String filePath;

  /// 1-based.
  final int line;

  /// 1-based.
  final int column;
  final int lineCount;
  final int selectedChars;

  /// Derives the position from the editor's full text and selection offsets.
  factory EditorCursorInfo.fromText({
    required String filePath,
    required String text,
    required int caretOffset,
    int selectedChars = 0,
  }) {
    final offset = caretOffset.clamp(0, text.length);
    var line = 1;
    var lineStart = 0;
    var lineCount = 1;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) != 0x0A) continue;
      lineCount++;
      if (i < offset) {
        line++;
        lineStart = i + 1;
      }
    }
    return EditorCursorInfo(
      filePath: filePath,
      line: line,
      column: offset - lineStart + 1,
      lineCount: lineCount,
      selectedChars: selectedChars,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is EditorCursorInfo &&
      other.filePath == filePath &&
      other.line == line &&
      other.column == column &&
      other.lineCount == lineCount &&
      other.selectedChars == selectedChars;

  @override
  int get hashCode =>
      Object.hash(filePath, line, column, lineCount, selectedChars);
}

class EditorCursorNotifier extends Notifier<EditorCursorInfo?> {
  @override
  EditorCursorInfo? build() => null;

  void update(EditorCursorInfo info) {
    if (state != info) state = info;
  }
}

final editorCursorProvider =
    NotifierProvider<EditorCursorNotifier, EditorCursorInfo?>(
      EditorCursorNotifier.new,
    );

enum CompilePhase { idle, compiling, succeeded, failed }

/// Outcome of the most recent preview compilation, for the status bar.
@immutable
class CompileStatus {
  const CompileStatus({
    this.phase = CompilePhase.idle,
    this.languageCode,
    this.finishedAt,
    this.message,
  });

  final CompilePhase phase;
  final String? languageCode;
  final DateTime? finishedAt;

  /// Short reason when [phase] is [CompilePhase.failed].
  final String? message;
}

class CompileStatusNotifier extends Notifier<CompileStatus> {
  @override
  CompileStatus build() => const CompileStatus();

  void compiling(String languageCode) {
    state = CompileStatus(
      phase: CompilePhase.compiling,
      languageCode: languageCode,
    );
  }

  void succeeded(String? languageCode) {
    state = CompileStatus(
      phase: CompilePhase.succeeded,
      languageCode: languageCode,
      finishedAt: DateTime.now(),
    );
  }

  void failed(String? languageCode, String message) {
    state = CompileStatus(
      phase: CompilePhase.failed,
      languageCode: languageCode,
      finishedAt: DateTime.now(),
      message: message,
    );
  }

  void reset() => state = const CompileStatus();
}

final compileStatusProvider =
    NotifierProvider<CompileStatusNotifier, CompileStatus>(
      CompileStatusNotifier.new,
    );
