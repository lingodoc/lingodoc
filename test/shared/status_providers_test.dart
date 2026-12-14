import 'package:flutter_test/flutter_test.dart';
import 'package:lingodoc/shared/providers/status_providers.dart';

void main() {
  EditorCursorInfo at(String text, int offset) => EditorCursorInfo.fromText(
    filePath: 'a.typ',
    text: text,
    caretOffset: offset,
  );

  test('caret position is 1-based line and column', () {
    const text = 'ab\ncde\n';
    expect((at(text, 0).line, at(text, 0).column), (1, 1));
    expect((at(text, 2).line, at(text, 2).column), (1, 3));
    expect((at(text, 3).line, at(text, 3).column), (2, 1));
    expect((at(text, 5).line, at(text, 5).column), (2, 3));
    expect((at(text, 7).line, at(text, 7).column), (3, 1));
    expect(at(text, 0).lineCount, 3);
  });

  test('empty text and out-of-range offsets are clamped', () {
    expect((at('', 0).line, at('', 0).column, at('', 0).lineCount), (1, 1, 1));
    expect((at('abc', 99).line, at('abc', 99).column), (1, 4));
    expect((at('abc', -1).line, at('abc', -1).column), (1, 1));
  });
}
