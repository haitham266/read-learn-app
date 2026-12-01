import 'package:flutter_test/flutter_test.dart';
import 'package:readlearn/screens.dart';
import 'package:readlearn/core.dart';
import 'package:readlearn/tutor.dart' show parseTutorReply, tutorErrorForStatus, tutorModel, tutorModelFallback;
import 'package:readlearn/live_tutor.dart' show liveSetupMessage, liveAudioChunk, parseLiveEvent, liveModel;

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
  liveTests();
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


void liveTests() {
  test('live setup message targets the model and asks for audio', () {
    final m = liveSetupMessage(liveModel, 'SYS');
    final s = m['setup'] as Map;
    expect(s['model'], 'models/$liveModel');
    expect((s['generationConfig'] as Map)['responseModalities'], ['AUDIO']);
    expect(((s['systemInstruction'] as Map)['parts'] as List).first['text'], 'SYS');
  });

  test('live audio chunk wraps pcm base64', () {
    final m = liveAudioChunk('QUJD');
    final c = ((m['realtimeInput'] as Map)['mediaChunks'] as List).first as Map;
    expect(c['mimeType'], contains('audio/pcm'));
    expect(c['data'], 'QUJD');
  });

  test('live event parser reads audio, transcripts and errors', () {
    final audio = parseLiveEvent('{"serverContent":{"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"QUJD"}}]},"outputTranscription":{"text":"Hi "},"inputTranscription":{"text":"hello"},"turnComplete":false}}');
    expect(audio.audioBytes, [65, 66, 67]);
    expect(audio.tutorText, 'Hi ');
    expect(audio.userText, 'hello');
    expect(audio.turnComplete, false);
    final err = parseLiveEvent('{"error":{"code":429,"message":"quota exceeded"}}');
    expect(err.error, contains('429'));
    final junk = parseLiveEvent('not json');
    expect(junk.error, isNull);
    expect(junk.audioBytes, isEmpty);
  });
}
