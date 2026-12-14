import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingodoc/features/editor/widgets/highlighted_code_editor.dart';

void main() {
  testWidgets('reports a change only when the text is edited', (tester) async {
    final changes = <String>[];

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: HighlightedCodeEditor(
              initialContent: 'first line\nsecond line\n',
              filePath: '/project/chapters/01-intro.typ',
              onChanged: changes.add,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Opening the file, focusing it and moving the caret are not edits.
    await tester.tap(find.byType(TextField));
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    field.controller!.selection = const TextSelection.collapsed(offset: 3);
    await tester.pump();
    await tester.pump();
    expect(changes, isEmpty);

    // Typing is.
    await tester.enterText(find.byType(TextField), 'first line\nedited\n');
    await tester.pump();
    await tester.pump();
    expect(changes, isNotEmpty);
    expect(changes.last, contains('edited'));

    // Dispose the editor so its timers are cancelled before the test ends.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
