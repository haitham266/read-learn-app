import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:url_launcher/url_launcher.dart';

import 'core.dart';
import 'live_tutor.dart';

/// Primary brain for the voice tutor. Free tier on Gemini API (as of Dec 2026).
const tutorModel = 'gemini-3.5-flash-lite';

/// Fallback if the primary model name is not found for the key/project.
const tutorModelFallback = 'gemini-3.1-flash-lite';

/// Where the user creates a free Gemini API key.
final aiStudioKeyUrl = Uri.parse('https://aistudio.google.com/apikey');

Future<void> openAiStudioKeyPage() => launchUrl(aiStudioKeyUrl, mode: LaunchMode.externalApplication);

const tutorSystemPrompt = 'You are a friendly English tutor for an Arabic-speaking beginner. '
    'Keep every English reply short: one to three simple sentences. '
    'Always ask one small follow-up question so the conversation continues. '
    'If the learner made a grammar or word mistake, gently correct it. '
    'Answer in this exact format, two lines only:\n'
    'CORRECTION: <one short Arabic sentence correcting the mistake, or the word none>\n'
    'REPLY: <your short English reply>';

class TutorTurn {
  final String reply; // English text that gets spoken
  final String? correction; // short Arabic correction, shown only
  const TutorTurn({required this.reply, this.correction});
}

/// Parses the model's CORRECTION:/REPLY: format. Lenient: if the markers are
/// missing, the whole text is treated as the spoken reply.
TutorTurn parseTutorReply(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return const TutorTurn(reply: '');
  final rRe = RegExp(r'REPLY\s*:', caseSensitive: false);
  final cRe = RegExp(r'CORRECTION\s*:', caseSensitive: false);
  final rm = rRe.firstMatch(t);
  if (rm == null) return TutorTurn(reply: t);
  final reply = t.substring(rm.end).trim();
  String? corr;
  final cm = cRe.firstMatch(t);
  if (cm != null && cm.start < rm.start) {
    corr = t.substring(cm.end, rm.start).trim();
    final low = corr.toLowerCase();
    if (low == 'none' || low == '-' || low == 'لا يوجد' || corr.isEmpty) corr = null;
  }
  return TutorTurn(reply: reply.isEmpty ? t : reply, correction: corr);
}

/// Friendly Arabic message for a failed Gemini call.
String tutorErrorForStatus(int status) {
  if (status == 429) {
    return 'وصلنا للحد المجاني لهذا اليوم أو لهذه الدقيقة. انتظر قليلاً ثم حاول مرة أخرى؛ الحد اليومي يتجدد كل ليلة بتوقيت المحيط الهادئ.';
  }
  if (status == 400 || status == 401 || status == 403) {
    return 'مفتاح Gemini غير مقبول. راجع المفتاح في إعدادات المعلّم (انسخه من AI Studio بدقة).';
  }
  return 'تعذّر الوصول إلى المعلّم الآن. تحقق من الإنترنت وحاول مرة أخرى.';
}

/// One call to the Gemini API. Returns the reply text, or throws
/// [TutorHttpError] with the HTTP status for mapping by [tutorErrorForStatus].
class TutorHttpError implements Exception {
  final int status;
  const TutorHttpError(this.status);
}

Future<String> _callGemini(String key, String model, List<Map<String, dynamic>> history, String userText) async {
  final uri = Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent');
  final body = jsonEncode({
    'system_instruction': {
      'parts': [
        {'text': tutorSystemPrompt}
      ]
    },
    'contents': [
      ...history,
      {
        'role': 'user',
        'parts': [
          {'text': userText}
        ]
      }
    ],
    'generation_config': {'temperature': 0.7, 'maxOutputTokens': 220},
  });
  final res = await http
      .post(uri, headers: {'Content-Type': 'application/json', 'x-goog-api-key': key}, body: body)
      .timeout(const Duration(seconds: 30));
  if (res.statusCode != 200) throw TutorHttpError(res.statusCode);
  final j = jsonDecode(res.body);
  final candidates = j is Map ? j['candidates'] as List? : null;
  final first = (candidates != null && candidates.isNotEmpty) ? candidates.first : null;
  var parts = const <dynamic>[];
  if (first is Map) {
    final content = first['content'];
    if (content is Map && content['parts'] is List) parts = content['parts'] as List<dynamic>;
  }
  final buf = StringBuffer();
  for (final p in parts) {
    if (p is Map && p['text'] is String) buf.write(p['text']);
  }
  final t = buf.toString().trim();
  if (t.isEmpty) throw const TutorHttpError(0);
  return t;
}

/// Asks the tutor, trying [tutorModel] first and [tutorModelFallback] on 404.
Future<TutorTurn> askTutor(String key, List<Map<String, dynamic>> history, String userText) async {
  String raw;
  try {
    raw = await _callGemini(key, tutorModel, history, userText);
  } on TutorHttpError catch (e) {
    if (e.status == 404) {
      raw = await _callGemini(key, tutorModelFallback, history, userText);
    } else {
      rethrow;
    }
  }
  return parseTutorReply(raw);
}

enum TutorPhase { idle, listening, thinking, speaking }

class TutorScreen extends StatefulWidget {
  final AppState state;
  const TutorScreen({super.key, required this.state});
  @override
  State<TutorScreen> createState() => _TutorState();
}

class _Msg {
  final bool user;
  final String text;
  final String? correction;
  const _Msg(this.user, this.text, {this.correction});
}

class _TutorState extends State<TutorScreen> {
  final stt.SpeechToText _stt = stt.SpeechToText();
  final Speaker _speaker = Speaker();
  final List<_Msg> msgs = [];
  final List<Map<String, dynamic>> history = [];
  final ScrollController scroll = ScrollController();
  TutorPhase phase = TutorPhase.idle;
  String live = '';
  String? error;
  bool handsFree = true;
  bool sttReady = false;
  bool _disposed = false;
  String _localeId = 'en_US';

  String get key => widget.state.geminiKey;

  @override
  void initState() {
    super.initState();
    _speaker.onDone = () {
      if (_disposed) return;
      if (phase == TutorPhase.speaking) {
        setState(() => phase = TutorPhase.idle);
        if (handsFree) _listen();
      }
    };
    if (key.isNotEmpty) _initStt();
  }

  @override
  void dispose() {
    _disposed = true;
    _stt.stop();
    _speaker.stop();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _initStt() async {
    try {
      final ok = await _stt.initialize(onError: _onSttError);
      if (ok) {
        try {
          final locs = await _stt.locales();
          final ids = locs.map((l) => l.localeId).toList();
          if (ids.contains('en_US')) {
            _localeId = 'en_US';
          } else {
            final en = ids.where((i) => i.toLowerCase().startsWith('en')).toList();
            if (en.isNotEmpty) _localeId = en.first;
          }
        } catch (_) {}
      }
      if (mounted) setState(() => sttReady = ok);
    } catch (_) {
      if (mounted) setState(() => sttReady = false);
    }
  }

  void _onSttError(dynamic e) {
    if (_disposed) return;
    final m = (e is Object ? e.toString() : '').toLowerCase();
    String msg;
    if (m.contains('permission')) {
      msg = 'الميكروفون غير مسموح. اسمح له من إعدادات التطبيق ثم حاول مرة أخرى.';
    } else if (m.contains('network')) {
      msg = 'التعرّف على الكلام يحتاج إنترنت. تحقق من الاتصال وحاول مرة أخرى.';
    } else if (m.contains('language')) {
      msg = 'هذا الهاتف لا يدعم التعرّف على الإنجليزية. حدّث تطبيق Google من متجر Play.';
    } else if (m.contains('no_match') || m.contains('speech_timeout')) {
      msg = 'ما سمعت شي واضح. اضغط المايك وحاول مرة أخرى.';
    } else {
      msg = 'توقف التعرّف على الكلام. اضغط المايك وحاول مرة أخرى.';
    }
    if (phase == TutorPhase.listening) {
      setState(() {
        phase = TutorPhase.idle;
        error = msg;
      });
    }
  }

  void _onSttStatus(String status) {
    if (_disposed || phase != TutorPhase.listening) return;
    if (status == 'notListening' || status == 'done') {
      final said = live.trim();
      if (said.isNotEmpty) {
        _send(said);
      } else {
        setState(() {
          phase = TutorPhase.idle;
          error = 'ما سمعت شي واضح. اضغط المايك وتكلم بصوت واضح.';
        });
      }
    }
  }

  Future<void> _listen() async {
    if (phase == TutorPhase.listening || phase == TutorPhase.thinking || phase == TutorPhase.speaking) return;
    if (!sttReady) await _initStt();
    if (!sttReady) {
      setState(() => error = 'التعرّف على الكلام غير متاح على هذا الهاتف. حدّث أو ثبّت تطبيق Google من متجر Play ثم أعد المحاولة.');
      return;
    }
    setState(() {
      phase = TutorPhase.listening;
      live = '';
      error = null;
    });
    await _stt.listen(
      localeId: _localeId,
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 4),
      onStatus: _onSttStatus,
      onResult: (r) {
        if (!mounted) return;
        setState(() => live = r.recognizedWords);
        if (r.finalResult && r.recognizedWords.trim().isNotEmpty) {
          _send(r.recognizedWords.trim());
        }
      },
    );
  }

  Future<void> _stopAll() async {
    await _stt.stop();
    await _speaker.stop();
    if (mounted) setState(() => phase = TutorPhase.idle);
  }

  Future<void> _send(String text) async {
    await _stt.stop();
    setState(() {
      msgs.add(_Msg(true, text));
      phase = TutorPhase.thinking;
      live = '';
    });
    _scrollDown();
    try {
      final turn = await askTutor(key, history, text);
      if (!mounted) return;
      history.add({
        'role': 'user',
        'parts': [
          {'text': text}
        ]
      });
      history.add({
        'role': 'model',
        'parts': [
          {'text': turn.reply}
        ]
      });
      if (history.length > 12) history.removeRange(0, history.length - 12);
      setState(() {
        msgs.add(_Msg(false, turn.reply, correction: turn.correction));
        phase = TutorPhase.speaking;
      });
      _scrollDown();
      await _speaker.speak(turn.reply, 1.0);
    } on TutorHttpError catch (e) {
      if (!mounted) return;
      setState(() {
        error = e.status == 0 ? 'ردّ المعلّم كان فارغاً. حاول مرة أخرى.' : tutorErrorForStatus(e.status);
        phase = TutorPhase.idle;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        error = 'تعذّر الوصول إلى المعلّم الآن. تحقق من الإنترنت وحاول مرة أخرى.';
        phase = TutorPhase.idle;
      });
    }
  }

  void _scrollDown() {
    Future.delayed(const Duration(milliseconds: 200), () {
      if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('المعلّم الصوتي', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: 'مكالمة حية (تجريبية)',
            icon: const Icon(Icons.call),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => LiveTutorScreen(state: widget.state))),
          ),
          if (key.isNotEmpty)
            IconButton(
              tooltip: 'تغيير مفتاح Gemini',
              icon: const Icon(Icons.key),
              onPressed: () => _showKeySheet(),
            ),
        ],
      ),
      body: key.isEmpty ? _keySetup() : _chat(),
    );
  }

  Future<void> _showKeySheet() async {
    final c = TextEditingController(text: key);
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('مفتاح Gemini (AI Studio)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          const SizedBox(height: 8),
          TextField(
            controller: c,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(hintText: 'AIza...', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.open_in_new),
            label: const Text('احصل على مفتاح مجاني'),
            onPressed: openAiStudioKeyPage,
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () {
              widget.state.setGeminiKey(c.text.trim());
              if (key.isNotEmpty) _initStt();
              Navigator.pop(ctx);
              setState(() {});
            },
            child: const Text('حفظ'),
          ),
        ]),
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _keySetup() {
    final c = TextEditingController();
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Icon(Icons.record_voice_over, size: 64, color: C.teal),
      const SizedBox(height: 12),
      const Text('تحدث بالإنجليزية مع معلّم ذكي', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
      const SizedBox(height: 10),
      const Text(
        'يتكلم معك بالإنجليزية، يصحح أخطاءك بلطف، ويسألك أسئلة بسيطة. مجاني عبر Google Gemini، لكن يحتاج مفتاحاً مجانياً خاصاً بك (يبقى محفوظاً على هاتفك فقط).',
        style: TextStyle(height: 1.6),
      ),
      const SizedBox(height: 10),
      const Text('الخطوات:', style: TextStyle(fontWeight: FontWeight.bold)),
      const Text('١) اضغط زر "احصل على مفتاح مجاني" وسجّل دخولك بحساب Google.\n٢) اضغط "Create API key" وانسخ المفتاح.\n٣) ارجع هنا والصقه.', style: TextStyle(height: 1.6)),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        icon: const Icon(Icons.open_in_new),
        label: const Text('احصل على مفتاح مجاني'),
        onPressed: openAiStudioKeyPage,
      ),
      const SizedBox(height: 14),
      TextField(
        controller: c,
        textDirection: TextDirection.ltr,
        decoration: const InputDecoration(labelText: 'مفتاح Gemini', hintText: 'AIza...', border: OutlineInputBorder()),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        icon: const Icon(Icons.mic),
        label: const Text('حفظ وابدأ المحادثة'),
        onPressed: () {
          widget.state.setGeminiKey(c.text.trim());
          if (key.isNotEmpty) _initStt();
          setState(() {});
        },
      ),
      const SizedBox(height: 10),
      const Text('ملاحظة: الحد المجاني يومي ويظهر رقمه في حسابك على AI Studio، وقد تستخدم Google المحادثات المجانية لتحسين خدماتها.', style: TextStyle(fontSize: 12, color: Colors.grey)),
    ]);
  }

  Widget _chat() {
    return Column(children: [
      Expanded(
        child: msgs.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('اضغط المايك وتكلم بالإنجليزية.\nمثال: "Hello, I want to practice English"',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 16, height: 1.8, color: Colors.grey)),
                ),
              )
            : ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.all(12),
                itemCount: msgs.length,
                itemBuilder: (_, i) {
                  final m = msgs[i];
                  return Align(
                    alignment: m.user ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.all(12),
                      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
                      decoration: BoxDecoration(
                        color: m.user ? C.teal : const Color(0xFFEAF4F2),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(m.text,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(color: m.user ? Colors.white : Colors.black87, fontSize: 16, height: 1.4)),
                        if (m.correction != null) ...[
                          const SizedBox(height: 6),
                          Text('تصحيح: ${m.correction}', style: TextStyle(color: m.user ? Colors.white70 : C.gold, fontSize: 13, height: 1.4)),
                        ],
                      ]),
                    ),
                  );
                },
              ),
      ),
      if (live.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(live, textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.grey, fontStyle: FontStyle.italic)),
          ),
        ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Text(error!, style: const TextStyle(color: Colors.red, height: 1.4)),
        ),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                phase == TutorPhase.listening
                    ? 'أستمع إليك… تكلم الآن'
                    : phase == TutorPhase.thinking
                        ? 'المعلّم يفكر…'
                        : phase == TutorPhase.speaking
                            ? 'المعلّم يتكلم…'
                            : 'اضغط المايك وتكلم',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Row(children: [
                const Text('محادثة مستمرة', style: TextStyle(fontSize: 12)),
                Switch(
                  value: handsFree,
                  onChanged: (v) {
                    setState(() => handsFree = v);
                    if (!v) _stopAll();
                  },
                ),
              ]),
            ]),
          ),
          if (phase != TutorPhase.idle)
            IconButton(icon: const Icon(Icons.stop_circle, size: 44, color: Colors.red), onPressed: _stopAll),
          FloatingActionButton.large(
            backgroundColor: phase == TutorPhase.listening ? Colors.red : C.teal,
            onPressed: phase == TutorPhase.idle ? _listen : null,
            child: Icon(phase == TutorPhase.listening ? Icons.mic : Icons.mic_none, size: 36),
          ),
        ]),
      ),
    ]);
  }
}
