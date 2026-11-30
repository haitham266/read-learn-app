import 'package:flutter_test/flutter_test.dart';
import 'package:readlearn/core.dart';

void main() {
  test('cleaner keeps paragraphs and drops page numbers', () {
    final raw = 'Chapter One Basics\n\nThis is a long enough sentence for the reader to keep it here.\n12\n\f${'x ' * 3}\n';
    final r = cleanText(raw);
    expect(r.any((p) => p.contains('long enough sentence')), true);
    expect(r.contains('12'), false);
  });
}
