import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';
import 'package:record/record.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'core.dart';
import 'tutor.dart' show TutorScreen;

/// EXPERIMENTAL: real-time call with the Gemini Live API (preview, free tier).
/// Model is a preview Live model; free-tier quota for it is small and can be
/// exhausted — the screen says so in Arabic when that happens.
const liveModel = 'gemini-3.1-flash-live-preview';
const liveWsBase = 'wss://generativelanguage.googleapis.com/ws/'
    'google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent';

const liveSystemPrompt =
    'You are a friendly English tutor on a live voice call with an Arabic-speaking beginner. '
    'Speak only in simple English. Keep every reply short: one or two sentences, then ask one small question. '
    'If the learner makes a mistake, correct it gently in a few words and move on. '
    'Start the call by greeting the learner and asking their name.';

Map<String, dynamic> liveSetupMessage(String model, String systemPrompt) => {
      'setup': {
        'model': 'models/$model',
        'generationConfig': {
          'responseModalities': ['AUDIO'],
          'speechConfig': {
            'voiceConfig': {
              'prebuiltVoiceConfig': {'voiceName': 'Puck'}
            },
            'languageCode': 'en-US',
          },
        },
        'systemInstruction': {
          'parts': [
            {'text': systemPrompt}
          ]
        },
        'inputAudioTranscription': {},
        'outputAudioTranscription': {},
      }
    };

Map<String, dynamic> liveAudioChunk(String base64Pcm) => {
      'realtimeInput': {
        'mediaChunks': [
          {'mimeType': 'audio/pcm;rate=16000', 'data': base64Pcm}
        ]
      }
    };

/// What one server message means for us. All fields optional; a message with
/// none of them set is a heartbeat/other event we ignore.
class LiveEvent {
  final List<int> audioBytes;
  final String userText;
  final String tutorText;
  final bool turnComplete;
  final bool interrupted;
  final String? error;
  const LiveEvent({
    this.audioBytes = const [],
    this.userText = '',
    this.tutorText = '',
    this.turnComplete = false,
    this.interrupted = false,
    this.error,
  });
}

/// Parses one raw Live API server message. Lenient: unknown shapes are ignored.
LiveEvent parseLiveEvent(String raw) {
  dynamic j;
  try {
    j = jsonDecode(raw);
  } catch (_) {
    return const LiveEvent();
  }
  if (j is! Map) return const LiveEvent();
  if (j['error'] is Map) {
    final e = j['error'] as Map;
    return LiveEvent(error: '${e['code'] ?? ''}: ${e['message'] ?? 'unknown error'}');
  }
  final sc = j['serverContent'];
  if (sc is! Map) return const LiveEvent();
  var bytes = <int>[];
  final mt = sc['modelTurn'];
  if (mt is Map && mt['parts'] is List) {
    for (final p in mt['parts'] as List) {
      if (p is Map && p['inlineData'] is Map) {
        final d = p['inlineData'] as Map;
        if (d['data'] is String) {
          try {
            bytes = [...bytes, ...base64Decode(d['data'] as String)];
          } catch (_) {}
        }
      }
    }
  }
  String tr(Map? m) => (m != null && m['text'] is String) ? m['text'] as String : '';
  return LiveEvent(
    audioBytes: bytes,
    userText: tr(sc['inputTranscription'] is Map ? sc['inputTranscription'] as Map : null),
    tutorText: tr(sc['outputTranscription'] is Map ? sc['outputTranscription'] as Map : null),
    turnComplete: sc['turnComplete'] == true,
    interrupted: sc['interrupted'] == true,
  );
}

enum LivePhase { idle, connecting, active }

class LiveTutorScreen extends StatefulWidget {
  final AppState state;
  const LiveTutorScreen({super.key, required this.state});
  @override
  State<LiveTutorScreen> createState() => _LiveTutorState();
}

class _LiveTutorState extends State<LiveTutorScreen> {
  final AudioRecorder _rec = AudioRecorder();
  WebSocketChannel? _ws;
  StreamSubscription? _micSub;
  StreamSubscription? _wsSub;
  LivePhase phase = LivePhase.idle;
  String status = '';
  String? error;
  bool tutorTalking = false;
  DateTime _micMuteUntil = DateTime.fromMillisecondsSinceEpoch(0);
  final List<String> lines = []; // interleaved transcript: "أنت: ..." / "المعلّم: ..."
  String _userLine = '';
  String _tutorLine = '';
  bool _disposed = false;

  String get key => widget.state.geminiKey;

  @override
  void dispose() {
    _disposed = true;
    _endCall(silent: true);
    super.dispose();
  }

  Future<void> _startCall() async {
    setState(() {
      phase = LivePhase.connecting;
      error = null;
      status = 'جارٍ الاتصال…';
    });
    try {
      final ok = await _rec.hasPermission();
      if (!ok) {
        setState(() {
          phase = LivePhase.idle;
          error = 'الميكروفون غير مسموح. اسمح له من إعدادات التطبيق ثم حاول مرة أخرى.';
        });
        return;
      }
      final ws = WebSocketChannel.connect(Uri.parse('$liveWsBase?key=$key'));
      _ws = ws;
      ws.sink.add(jsonEncode(liveSetupMessage(liveModel, liveSystemPrompt)));
      _wsSub = ws.stream.listen(_onWsData, onError: (_) => _onWsClosed(true), onDone: () => _onWsClosed(false));
      await FlutterPcmSound.setup(sampleRate: 24000, channelCount: 1);
      final stream = await _rec.startStream(const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1, echoCancel: true, noiseSuppress: true, autoGain: true));
      _micSub = stream.listen((chunk) {
        // Do not send the mic while the tutor's voice plays (stops the tutor hearing itself).
        if (tutorTalking || DateTime.now().isBefore(_micMuteUntil)) return;
        try {
          _ws?.sink.add(jsonEncode(liveAudioChunk(base64Encode(chunk))));
        } catch (_) {}
      });
      if (mounted) {
        setState(() {
          phase = LivePhase.active;
          status = 'المكالمة شغالة — تكلم بالإنجليزية متى ما تبي';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          phase = LivePhase.idle;
          error = 'تعذّر بدء المكالمة. تحقق من الإنترنت وحاول مرة أخرى.';
        });
      }
      await _endCall(silent: true);
    }
  }

  void _onWsData(dynamic data) {
    if (_disposed || data is! String) return;
    final ev = parseLiveEvent(data);
    if (ev.error != null) {
      final quota = ev.error!.contains('429') || ev.error!.toLowerCase().contains('quota');
      setState(() {
        error = quota
            ? 'انتهى الحد المجاني للمكالمات الحية اليوم (النسخة التجريبية محدودة). جرّب المحادثة العادية أو حاول بكرة.'
            : 'خطأ من الخادم: ${ev.error}';
      });
      _endCall();
      return;
    }
    var changed = false;
    if (ev.audioBytes.isNotEmpty) {
      try {
        FlutterPcmSound.feed(PcmArrayInt16(bytes: Uint8List.fromList(ev.audioBytes).buffer.asByteData()));
      } catch (_) {}
      if (!tutorTalking) {
        tutorTalking = true;
        changed = true;
      }
    }
    if (ev.userText.isNotEmpty) {
      _userLine += ev.userText;
      changed = true;
    }
    if (ev.tutorText.isNotEmpty) {
      _tutorLine += ev.tutorText;
      changed = true;
    }
    if (ev.interrupted) {
      _micMuteUntil = DateTime.now().add(const Duration(milliseconds: 900));
      tutorTalking = false;
      changed = true;
    }
    if (ev.turnComplete) {
      _micMuteUntil = DateTime.now().add(const Duration(milliseconds: 1200));
      if (_userLine.trim().isNotEmpty) lines.add('أنت: ${_userLine.trim()}');
      if (_tutorLine.trim().isNotEmpty) lines.add('المعلّم: ${_tutorLine.trim()}');
      _userLine = '';
      _tutorLine = '';
      tutorTalking = false;
      changed = true;
    }
    if (changed && mounted) setState(() {});
  }

  void _onWsClosed(bool withError) {
    if (_disposed) return;
    final wasActive = phase == LivePhase.active;
    _endCall();
    if (mounted && wasActive) {
      setState(() => error = withError
          ? 'انقطع الاتصال. تحقق من الإنترنت وحاول مرة أخرى.'
          : 'انتهت الجلسة (الحد الأقصى للمكالمة الحية حوالي ١٥ دقيقة). ابدأ مكالمة جديدة.');
    }
  }

  Future<void> _endCall({bool silent = false}) async {
    await _micSub?.cancel();
    _micSub = null;
    try {
      await _rec.stop();
    } catch (_) {}
    try {
      await _wsSub?.cancel();
    } catch (_) {}
    _wsSub = null;
    try {
      await _ws?.sink.close();
    } catch (_) {}
    _ws = null;
    tutorTalking = false;
    if (!silent && mounted) {
      setState(() {
        phase = LivePhase.idle;
        status = '';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('مكالمة حية (تجريبية)', style: TextStyle(fontWeight: FontWeight.bold))),
      body: key.isEmpty ? _needKey() : _callUi(),
    );
  }

  Widget _needKey() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('أنشئ مفتاح Gemini المجاني أولاً من شاشة المعلّم، ثم ارجع هنا.', textAlign: TextAlign.center, style: TextStyle(fontSize: 17, height: 1.7)),
          const SizedBox(height: 16),
          FilledButton.icon(
            icon: const Icon(Icons.key),
            label: const Text('فتح إعداد المفتاح'),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => TutorScreen(state: widget.state)));
              if (mounted) setState(() {});
            },
          ),
        ]),
      ),
    );
  }

  Widget _callUi() {
    return Column(children: [
      Container(
        width: double.infinity,
        color: const Color(0xFFFFF4E0),
        padding: const EdgeInsets.all(10),
        child: const Text('نسخة تجريبية: مكالمة صوتية مباشرة. الحد المجاني قليل والمكالمة حوالي ١٥ دقيقة كحد أقصى.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: Color(0xFF8A5A00), height: 1.5)),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (lines.isEmpty && _userLine.isEmpty && _tutorLine.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 40),
                child: Text('اضغط زر الاتصال وابدأ الكلام بالإنجليزية، مثل مكالمة هاتفية حقيقية.',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.grey, fontSize: 16, height: 1.8)),
              ),
            for (final l in lines)
              Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text(l, style: const TextStyle(fontSize: 15, height: 1.5))),
            if (_userLine.isNotEmpty)
              Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text('أنت: $_userLine', style: const TextStyle(fontSize: 15, color: Colors.grey))),
            if (_tutorLine.isNotEmpty)
              Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text('المعلّم: $_tutorLine', style: const TextStyle(fontSize: 15, color: Colors.grey))),
          ],
        ),
      ),
      if (error != null)
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4), child: Text(error!, style: const TextStyle(color: Colors.red, height: 1.5))),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 22),
        child: Row(children: [
          Expanded(
            child: Text(
              phase == LivePhase.connecting
                  ? status
                  : phase == LivePhase.active
                      ? (tutorTalking ? 'المعلّم يتكلم…' : 'يستمع إليك… تكلم')
                      : (status.isEmpty ? 'جاهز للاتصال' : status),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          FloatingActionButton.large(
            backgroundColor: phase == LivePhase.active ? Colors.red : C.teal,
            onPressed: phase == LivePhase.connecting
                ? null
                : phase == LivePhase.active
                    ? () => _endCall()
                    : _startCall,
            child: Icon(phase == LivePhase.active ? Icons.call_end : Icons.call, size: 34),
          ),
        ]),
      ),
    ]);
  }
}
