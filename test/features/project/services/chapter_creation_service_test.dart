import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingodoc/features/project/models/models.dart';
import 'package:lingodoc/features/project/services/chapter_creation_service.dart';
import 'package:path/path.dart' as p;

void main() {
  const en = LanguageConfig(code: 'en', name: 'English');
  const nl = LanguageConfig(code: 'nl', name: 'Nederlands');
  final service = ChapterCreationService();
  late Directory project;

  setUp(() async {
    project = await Directory.systemTemp.createTemp('lingodoc_chapter_');
  });

  tearDown(() async {
    await project.delete(recursive: true);
  });

  group('suggestFileName', () {
    test('continues from the highest numeric prefix', () {
      expect(
        service.suggestFileName('Safety Notes', [
          '01-introduction.typ',
          '04-screens.typ',
          'appendix.typ',
        ]),
        '05-safety-notes.typ',
      );
    });

    test('starts at 01 and falls back to a generic slug', () {
      expect(service.suggestFileName('Übersicht', []), '01-bersicht.typ');
      expect(service.suggestFileName('???', []), '01-chapter.typ');
    });
  });

  group('createChapter', () {
    test('writes a block per language and includes it in main.typ', () async {
      await Directory(p.join(project.path, 'chapters')).create();
      await File(
        p.join(project.path, 'chapters', '01-introduction.typ'),
      ).writeAsString('');
      await File(p.join(project.path, 'main.typ')).writeAsString(
        '#include "chapters/01-introduction.typ"\n#pagebreak()\n\n// end\n',
      );

      final result = await service.createChapter(
        projectPath: project.path,
        title: 'Getting Started',
        languages: const [en, nl],
      );

      expect(p.basename(result.filePath), '02-getting-started.typ');
      expect(result.includeAdded, isTrue);

      final chapter = await File(result.filePath).readAsString();
      expect(chapter, contains('  en: ['));
      expect(chapter, contains('  nl: ['));
      expect(chapter, contains('= Getting Started'));
      expect(chapter, contains('default: lang-content.en'));

      final main = await File(p.join(project.path, 'main.typ')).readAsString();
      expect(
        main,
        '#include "chapters/01-introduction.typ"\n#pagebreak()\n'
        '#include "chapters/02-getting-started.typ"\n#pagebreak()\n\n// end\n',
      );
    });

    test('appends the include when main.typ has none', () async {
      await File(
        p.join(project.path, 'main.typ'),
      ).writeAsString('#set page(paper: "a4")\n');

      final result = await service.createChapter(
        projectPath: project.path,
        title: 'Intro',
        languages: const [en],
      );

      expect(result.includeAdded, isTrue);
      expect(
        await File(p.join(project.path, 'main.typ')).readAsString(),
        '#set page(paper: "a4")\n\n#include "chapters/01-intro.typ"\n',
      );
    });

    test('reports a missing main.typ and still creates the file', () async {
      final result = await service.createChapter(
        projectPath: project.path,
        title: 'Intro',
        languages: const [en],
      );

      expect(result.includeAdded, isFalse);
      expect(await File(result.filePath).exists(), isTrue);
    });

    test('rejects an empty title or no languages', () async {
      expect(
        () => service.createChapter(
          projectPath: project.path,
          title: '  ',
          languages: const [en],
        ),
        throwsArgumentError,
      );
      expect(
        () => service.createChapter(
          projectPath: project.path,
          title: 'Intro',
          languages: const [],
        ),
        throwsArgumentError,
      );
    });
  });
}
