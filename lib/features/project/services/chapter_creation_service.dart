import 'dart:io';
import 'package:path/path.dart' as path;
import '../models/models.dart';

/// Result of creating a chapter.
class ChapterCreationResult {
  /// Absolute path of the new chapter file.
  final String filePath;

  /// False when `main.typ` was missing, so no `#include` could be added.
  final bool includeAdded;

  const ChapterCreationResult({
    required this.filePath,
    required this.includeAdded,
  });
}

/// Creates a new multilingual chapter file and wires it into `main.typ`.
class ChapterCreationService {
  static final RegExp _numberPrefix = RegExp(r'^(\d+)');
  static final RegExp _chapterInclude = RegExp(
    r'^\s*#include\s+"chapters/[^"]+"',
  );

  /// File name for a chapter titled [title] given the files already in the
  /// chapters directory, e.g. `03-safety-notes.typ`. The number continues from
  /// the highest existing numeric prefix.
  String suggestFileName(String title, Iterable<String> existingFileNames) {
    var highest = 0;
    for (final name in existingFileNames) {
      final match = _numberPrefix.firstMatch(name);
      if (match == null) continue;
      final number = int.tryParse(match.group(1)!) ?? 0;
      if (number > highest) highest = number;
    }
    final number = (highest + 1).toString().padLeft(2, '0');
    return '$number-${_slug(title)}.typ';
  }

  /// Create `chapters/<NN>-<slug>.typ` in [projectPath] with one content block
  /// per language, and add an `#include` for it to `main.typ`.
  ///
  /// Throws [ArgumentError] for an empty title or language list, and
  /// [FileSystemException] if the target file already exists.
  Future<ChapterCreationResult> createChapter({
    required String projectPath,
    required String title,
    required List<LanguageConfig> languages,
  }) async {
    final trimmedTitle = title.trim();
    if (trimmedTitle.isEmpty) {
      throw ArgumentError('Chapter title must not be empty');
    }
    if (languages.isEmpty) {
      throw ArgumentError('The project has no languages configured');
    }

    final chaptersDir = Directory(path.join(projectPath, 'chapters'));
    await chaptersDir.create(recursive: true);

    final existing = <String>[];
    await for (final entity in chaptersDir.list()) {
      if (entity is File) existing.add(path.basename(entity.path));
    }

    final fileName = suggestFileName(trimmedTitle, existing);
    final file = File(path.join(chaptersDir.path, fileName));
    if (await file.exists()) {
      throw FileSystemException('Chapter already exists', file.path);
    }

    await file.writeAsString(_template(fileName, trimmedTitle, languages));
    final includeAdded = await _addInclude(projectPath, fileName);

    return ChapterCreationResult(
      filePath: file.path,
      includeAdded: includeAdded,
    );
  }

  String _template(
    String fileName,
    String title,
    List<LanguageConfig> languages,
  ) {
    final buffer = StringBuffer();
    buffer.writeln('// $fileName');
    buffer.writeln('// Multilingual chapter: All languages in one file');
    buffer.writeln();
    buffer.writeln('#import "../lang.typ": current-lang');
    buffer.writeln();
    buffer.writeln('#let lang-content = (');
    for (final lang in languages) {
      buffer.writeln('  ${lang.code}: [');
      buffer.writeln('    = $title');
      buffer.writeln();
      buffer.writeln('    // TODO: ${lang.name} content');
      buffer.writeln('  ],');
      buffer.writeln();
    }
    buffer.writeln(')');
    buffer.writeln();
    buffer.writeln(
      '#lang-content.at(current-lang, default: lang-content.${languages.first.code})',
    );
    return buffer.toString();
  }

  /// Add `#include "chapters/<fileName>"` to `main.typ`, after the last
  /// existing chapter include, or at the end of the file when there is none.
  Future<bool> _addInclude(String projectPath, String fileName) async {
    final mainFile = File(path.join(projectPath, 'main.typ'));
    if (!await mainFile.exists()) return false;

    final lines = (await mainFile.readAsString()).split('\n');
    final includeLine = '#include "chapters/$fileName"';

    var lastInclude = -1;
    for (var i = 0; i < lines.length; i++) {
      if (_chapterInclude.hasMatch(lines[i])) lastInclude = i;
    }

    if (lastInclude == -1) {
      while (lines.isNotEmpty && lines.last.trim().isEmpty) {
        lines.removeLast();
      }
      lines.addAll(['', includeLine, '']);
    } else {
      // Keep a `#pagebreak()` that directly follows the previous include with
      // that chapter, and give the new chapter the same separator.
      var insertAt = lastInclude + 1;
      final hasPagebreak =
          insertAt < lines.length && lines[insertAt].trim() == '#pagebreak()';
      if (hasPagebreak) insertAt++;
      lines.insertAll(insertAt, [
        if (!hasPagebreak) '#pagebreak()',
        includeLine,
        if (hasPagebreak) '#pagebreak()',
      ]);
    }

    await mainFile.writeAsString(lines.join('\n'));
    return true;
  }

  String _slug(String title) {
    final slug = title
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return slug.isEmpty ? 'chapter' : slug;
  }
}
