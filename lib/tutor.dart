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
    return 'المفتاح غير مقبول. راجع المفاتيح في إعدادات المعلّم (انسخ المفتاح بدقة).';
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

class TutorAllFailed implements Exception {
  final String message;
  const TutorAllFailed(this.message);
}

/// Name of the provider that answered the last turn (shown under the reply).
String lastTutorProvider = '';

class TutorProvider {
  final String id;
  final String name;
  final String hint;
  final Uri keyUrl;
  const TutorProvider(this.id, this.name, this.hint, this.keyUrl);
}

final tutorProviders = <TutorProvider>[
  TutorProvider('gemini', 'Google Gemini', 'AIza...', Uri.parse('https://aistudio.google.com/apikey')),
  TutorProvider('groq', 'Groq', 'gsk_...', Uri.parse('https://console.groq.com/keys')),
  TutorProvider('openrouter', 'OpenRouter', 'sk-or-...', Uri.parse('https://openrouter.ai/settings/keys')),
  TutorProvider('cohere', 'Cohere (تجريبي مجاني)', 'مفتاح Trial', Uri.parse('https://dashboard.cohere.com/api-keys')),
];

final Map<String, DateTime> _cooldown = {};
final Map<String, String> _cooldownKey = {};

String _stripThink(String t) => t.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '').trim();

List<Map<String, String>> _chatMessages(List<Map<String, dynamic>> history, String userText) {
  final out = <Map<String, String>>[
    {'role': 'system', 'content': tutorSystemPrompt}
  ];
  for (final h in history) {
    final parts = h['parts'];
    final text = (parts is List && parts.isNotEmpty && parts.first is Map) ? (parts.first['text'] ?? '').toString() : '';
    if (text.isEmpty) continue;
    out.add({'role': h['role'] == 'model' ? 'assistant' : 'user', 'content': text});
  }
  out.add({'role': 'user', 'content': userText});
  return out;
}

Future<String> _callOpenAiStyle(String url, String key, Map<String, dynamic> extra, List<Map<String, dynamic>> history, String userText) async {
  final body = jsonEncode({'temperature': 0.7, ...extra, 'messages': _chatMessages(history, userText)});
  final res = await http
      .post(Uri.parse(url), headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $key'}, body: body)
      .timeout(const Duration(seconds: 25));
  if (res.statusCode != 200) throw TutorHttpError(res.statusCode);
  final j = jsonDecode(utf8.decode(res.bodyBytes));
  final choices = j is Map ? j['choices'] as List? : null;
  final msg = (choices != null && choices.isNotEmpty && choices.first is Map) ? choices.first['message'] : null;
  final t = _stripThink(msg is Map ? (msg['content'] ?? '').toString() : '');
  if (t.isEmpty) throw const TutorHttpError(0);
  return t;
}

Future<String> _callCohere(String key, String model, List<Map<String, dynamic>> history, String userText) async {
  final body = jsonEncode({'model': model, 'temperature': 0.7, 'max_tokens': 300, 'messages': _chatMessages(history, userText)});
  final res = await http
      .post(Uri.parse('https://api.cohere.com/v2/chat'), headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $key'}, body: body)
      .timeout(const Duration(seconds: 25));
  if (res.statusCode != 200) throw TutorHttpError(res.statusCode);
  final j = jsonDecode(utf8.decode(res.bodyBytes));
  final content = (j is Map && j['message'] is Map) ? j['message']['content'] : null;
  final buf = StringBuffer();
  if (content is List) {
    for (final c in content) {
      if (c is Map && c['type'] == 'text' && c['text'] is String) buf.write(c['text']);
    }
  }
  final t = _stripThink(buf.toString());
  if (t.isEmpty) throw const TutorHttpError(0);
  return t;
}

/// Runs one provider, trying its own model fallbacks on 400/404.
Future<String> _runProvider(String id, String key, List<Map<String, dynamic>> history, String userText) async {
  Future<String> tryModels(List<Future<String> Function()> calls) async {
    Object? last;
    for (final c in calls) {
      try {
        return await c();
      } on TutorHttpError catch (e) {
        last = e;
        if (e.status != 404 && e.status != 400) rethrow;
      }
    }
    throw last ?? const TutorHttpError(0);
  }

  switch (id) {
    case 'gemini':
      return tryModels([
        () => _callGemini(key, tutorModel, history, userText),
        () => _callGemini(key, tutorModelFallback, history, userText),
      ]);
    case 'groq':
      return tryModels([
        () => _callOpenAiStyle('https://api.groq.com/openai/v1/chat/completions', key, {'model': 'openai/gpt-oss-20b', 'max_tokens': 700, 'reasoning_effort': 'low'}, history, userText),
        () => _callOpenAiStyle('https://api.groq.com/openai/v1/chat/completions', key, {'model': 'openai/gpt-oss-120b', 'max_tokens': 700, 'reasoning_effort': 'low'}, history, userText),
      ]);
    case 'openrouter':
      return tryModels([
        () => _callOpenAiStyle('https://openrouter.ai/api/v1/chat/completions', key, {'model': 'openrouter/free', 'max_tokens': 400}, history, userText),
      ]);
    case 'cohere':
      return tryModels([
        () => _callCohere(key, 'command-a-plus-05-2026', history, userText),
        () => _callCohere(key, 'command-a-03-2025', history, userText),
      ]);
  }
  throw const TutorHttpError(0);
}

/// Asks the tutor. Tries every provider that has a key, in order, and moves
/// straight to the next one on any failure (bad key, quota, network, empty reply).
Future<TutorTurn> askTutor(AppState st, List<Map<String, dynamic>> history, String userText) async {
  final keys = <String, String>{'gemini': st.geminiKey, ...st.provKeys};
  final order = tutorProviders.where((p) => (keys[p.id] ?? '').isNotEmpty).toList();
  // Providers that failed recently go last, so a dead one does not slow every turn.
  final now = DateTime.now();
  bool cooling(TutorProvider p) => _cooldown[p.id] != null && _cooldown[p.id]!.isAfter(now) && _cooldownKey[p.id] == keys[p.id];
  final ready = order.where((p) => !cooling(p)).toList();
  final waiting = order.where(cooling).toList();
  final tryOrder = [...ready, ...waiting];
  Object? lastErr;
  var tried = 0;
  for (final p in tryOrder) {
    tried++;
    try {
      final raw = await _runProvider(p.id, keys[p.id]!, history, userText);
      _cooldown.remove(p.id);
      lastTutorProvider = p.name;
      return parseTutorReply(raw);
    } catch (e) {
      lastErr = e;
      final st2 = e is TutorHttpError ? e.status : -1;
      final mins = (st2 == 401 || st2 == 403 || st2 == 400) ? 60 : (st2 == 429 || st2 == 402) ? 10 : 1;
      _cooldown[p.id] = DateTime.now().add(Duration(minutes: mins));
      _cooldownKey[p.id] = keys[p.id] ?? '';
    }
  }
  if (tried == 0) throw const TutorAllFailed('أضف مفتاحاً واحداً على الأقل في إعدادات المعلّم.');
  if (tried == 1 && lastErr is TutorHttpError) throw lastErr;
  throw const TutorAllFailed('كل المفاتيح المحفوظة فشلت الآن (حد يومي أو مفتاح غير صحيح أو لا يوجد إنترنت). أضف مفتاح مزوّد آخر أو حاول بعد قليل.');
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

  bool get hasKey => widget.state.hasTutorKey;

  DateTime _echoGuardUntil = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastReply = '';
  bool get _guarded => DateTime.now().isBefore(_echoGuardUntil);

  void _relistenSoon() {
    if (!handsFree) return;
    Future.delayed(const Duration(milliseconds: 850), () {
      if (!_disposed && mounted && handsFree && phase == TutorPhase.idle) _listen();
    });
  }

  static List<String> _words(String t) =>
      RegExp(r"[a-z']+").allMatches(t.toLowerCase()).map((m) => m.group(0)!).toList();

  /// True when what the mic heard is (nearly) the tutor's own last reply.
  bool _looksLikeEcho(String said) {
    if (_lastReply.isEmpty) return false;
    final sw = _words(said);
    if (sw.length < 3) return false;
    final rw = _words(_lastReply).toSet();
    final hit = sw.where(rw.contains).length;
    return hit / sw.length >= 0.8;
  }

  @override
  void initState() {
    super.initState();
    _speaker.onDone = () {
      if (_disposed) return;
      if (phase == TutorPhase.speaking) {
        // Keep the mic closed a little after the voice ends so its tail is not heard.
        _echoGuardUntil = DateTime.now().add(const Duration(milliseconds: 800));
        setState(() => phase = TutorPhase.idle);
        _relistenSoon();
      }
    };
    if (hasKey) _initStt();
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
      final ok = await _stt.initialize(onError: _onSttError, onStatus: _onSttStatus);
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
    if (_disposed || phase != TutorPhase.listening || _guarded) return;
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
    _echoGuardUntil = DateTime.fromMillisecondsSinceEpoch(0);
    setState(() {
      phase = TutorPhase.listening;
      live = '';
      error = null;
    });
    await _stt.listen(
      localeId: _localeId,
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 4),
      onResult: (r) {
        if (!mounted || _guarded) return;
        setState(() => live = r.recognizedWords);
        if (r.finalResult && r.recognizedWords.trim().isNotEmpty) {
          _send(r.recognizedWords.trim());
        }
      },
    );
  }

  Future<void> _stopAll() async {
    _echoGuardUntil = DateTime.fromMillisecondsSinceEpoch(0);
    await _stt.stop();
    await _speaker.stop();
    if (mounted) setState(() => phase = TutorPhase.idle);
  }

  Future<void> _send(String text) async {
    await _stt.stop();
    if (_looksLikeEcho(text)) {
      // The mic picked up the tutor's own voice: ignore it and listen again.
      if (mounted) setState(() { phase = TutorPhase.idle; live = ''; });
      _echoGuardUntil = DateTime.now().add(const Duration(milliseconds: 500));
      _relistenSoon();
      return;
    }
    setState(() {
      msgs.add(_Msg(true, text));
      phase = TutorPhase.thinking;
      live = '';
    });
    _scrollDown();
    try {
      final turn = await askTutor(widget.state, history, text);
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
      _lastReply = turn.reply;
      _echoGuardUntil = DateTime.now().add(const Duration(minutes: 5));
      await _speaker.speak(turn.reply, 1.0);
    } on TutorAllFailed catch (e) {
      if (!mounted) return;
      setState(() {
        error = e.message;
        phase = TutorPhase.idle;
      });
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
          if (hasKey)
            IconButton(
              tooltip: 'مفاتيح المعلّم',
              icon: const Icon(Icons.key),
              onPressed: () => _showKeySheet(),
            ),
        ],
      ),
      body: !hasKey ? _keySetup() : _chat(),
    );
  }

  Map<String, TextEditingController> _keyControllers() {
    final st = widget.state;
    return {
      for (final p in tutorProviders) p.id: TextEditingController(text: p.id == 'gemini' ? st.geminiKey : (st.provKeys[p.id] ?? '')),
    };
  }

  void _saveKeys(Map<String, TextEditingController> cs) {
    final st = widget.state;
    for (final p in tutorProviders) {
      final v = cs[p.id]!.text.trim();
      if (p.id == 'gemini') {
        st.setGeminiKey(v);
      } else {
        st.setProviderKey(p.id, v);
      }
    }
    if (hasKey) _initStt();
  }

  List<Widget> _keyFields(Map<String, TextEditingController> cs) {
    return [
      for (final p in tutorProviders) ...[
        Row(children: [
          Expanded(child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
          TextButton.icon(
            icon: const Icon(Icons.open_in_new, size: 18),
            label: const Text('احصل على مفتاح مجاني'),
            onPressed: () => launchUrl(p.keyUrl, mode: LaunchMode.externalApplication),
          ),
        ]),
        TextField(
          controller: cs[p.id],
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(hintText: p.hint, border: const OutlineInputBorder(), isDense: true),
        ),
        const SizedBox(height: 12),
      ],
      const Text(
        'يكفي مفتاح واحد. إذا حطيت أكثر من مفتاح، ينتقل المعلّم فوراً للمفتاح التالي لو انتهى حد الأول أو فشل، وتستمر المحادثة بدون توقف. المكالمة الحية (زر الهاتف) تعمل بمفتاح Google Gemini فقط. المفاتيح تبقى محفوظة على هاتفك فقط. الحدود المجانية تتغير وقد تستخدم الخدمات المجانية محادثاتك لتحسين نماذجها.',
        style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.6),
      ),
    ];
  }

  Future<void> _showKeySheet() async {
    final cs = _keyControllers();
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('مفاتيح المعلّم', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
              const SizedBox(height: 10),
              ..._keyFields(cs),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  _saveKeys(cs);
                  Navigator.pop(ctx);
                  setState(() {});
                },
                child: const Text('حفظ'),
              ),
            ]),
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _keySetup() {
    final cs = _keyControllers();
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Icon(Icons.record_voice_over, size: 64, color: C.teal),
      const SizedBox(height: 12),
      const Text('تحدث بالإنجليزية مع معلّم ذكي', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
      const SizedBox(height: 10),
      const Text(
        'يتكلم معك بالإنجليزية، يصحح أخطاءك بلطف، ويسألك أسئلة بسيطة. مجاني، لكن يحتاج مفتاحاً مجانياً خاصاً بك من أحد المزوّدين أدناه (يبقى محفوظاً على هاتفك فقط).',
        style: TextStyle(height: 1.6),
      ),
      const SizedBox(height: 14),
      ..._keyFields(cs),
      const SizedBox(height: 12),
      FilledButton.icon(
        icon: const Icon(Icons.mic),
        label: const Text('حفظ وابدأ المحادثة'),
        onPressed: () {
          _saveKeys(cs);
          setState(() {});
        },
      ),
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
