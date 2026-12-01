import 'package:flutter_test/flutter_test.dart';
import 'package:readlearn/screens.dart';
import 'package:readlearn/core.dart';
import 'package:readlearn/tutor.dart' show parseTutorReply, tutorErrorForStatus, tutorModel, tutorModelFallback;

void main() {
  test('cleaner keeps paragraphs and drops page numbers', () {
    final raw = 'Chapter One Basics\n\nThis is a long enough sentence for the reader to keep it here.\n12\n\f${'x ' * 3}\n';
    final r = cleanText(raw);
    expect(r.any((p) => p.contains('long enough sentence')), true);
    expect(r.contains('12'), false);
  });

  test('sentence splitter covers text, keeps decimals and long sentences bounded', () {
    const txt = 'Introduction to Professional Communications by Melissa Ashman is licensed under a Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International License, except where otherwise noted. Adaptation statement. Part 1: Communication Foundations. ' + 'This is a very long sentence with commas, and more words, and more words again, and again and again, and still more words follow here, until it must be cut somewhere sensible, because it never ends, really.';
    final r = splitSentences(txt);
    expect(r.first[0], 0);
    expect(r.last[1], txt.length);
    for (var i = 1; i < r.length; i++) { expect(r[i][0], r[i - 1][1]); }
    for (final p in r) { expect(p[1] - p[0] <= 200, true); }
    expect(txt.substring(r[0][0], r[0][1]).contains('4.0 International'), true);
    expect(r.length >= 4, true);
  });

  tutorTests();
}


void tutorTests() {
  test('tutor reply parser reads CORRECTION/REPLY format', () {
    final t = parseTutorReply('CORRECTION: قل "I went" وليس "I goed"\nREPLY: Good job! What did you do yesterday?');
    expect(t.reply, 'Good job! What did you do yesterday?');
    expect(t.correction, contains('I went'));
  });

  test('tutor reply parser drops "none" corrections and tolerates missing markers', () {
    final t = parseTutorReply('CORRECTION: none\nREPLY: Nice! Do you like reading?');
    expect(t.correction, isNull);
    expect(t.reply, 'Nice! Do you like reading?');
    final plain = parseTutorReply('Hello! How are you today?');
    expect(plain.reply, 'Hello! How are you today?');
    expect(plain.correction, isNull);
  });

  test('tutor error messages map status codes to Arabic guidance', () {
    expect(tutorErrorForStatus(429), contains('الحد المجاني'));
    expect(tutorErrorForStatus(400), contains('مفتاح'));
    expect(tutorErrorForStatus(403), contains('مفتاح'));
    expect(tutorErrorForStatus(500), contains('الإنترنت'));
    expect(tutorModel, isNot(tutorModelFallback));
  });
}
