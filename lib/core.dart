import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class C {
  static const paper = Color(0xFFF6EFDF);
  static const card = Color(0xFFFFFBF1);
  static const ink = Color(0xFF1E2A32);
  static const teal = Color(0xFF1F5C5B);
  static const tealDark = Color(0xFF143F3F);
  static const gold = Color(0xFFC98A2B);
  static const goldSoft = Color(0xFFF4D9A6);
  static const line = Color(0xFFE2D6BA);
  static const muted = Color(0xFF6B756F);
}

ThemeData buildTheme() => ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: C.paper,
      colorScheme: ColorScheme.fromSeed(seedColor: C.teal, primary: C.teal, surface: C.card),
      fontFamily: 'NotoSansArabic',
      fontFamilyFallback: const ['NotoSans'],
      appBarTheme: const AppBarTheme(
          backgroundColor: C.paper, foregroundColor: C.ink, elevation: 0, centerTitle: false),
    );

class Book {
  final String id, title, author, category, categoryEn, license, licenseUrl, source;
  final int words;
  final bool upload;
  final String? path;
  Book(this.id, this.title, this.author, this.category, this.categoryEn, this.license,
      this.licenseUrl, this.source, this.words, this.upload, this.path);
  factory Book.fromJson(Map<String, dynamic> j) => Book(
      j['id'], j['title'], j['author'] ?? '', j['category'] ?? 'كتبي', j['categoryEn'] ?? '',
      j['license'] ?? '', j['licenseUrl'] ?? '', j['source'] ?? '', j['words'] ?? 0,
      j['upload'] == true, j['path']);
  Map<String, dynamic> toJson() => {
        'id': id, 'title': title, 'author': author, 'category': category,
        'categoryEn': categoryEn, 'license': license, 'licenseUrl': licenseUrl,
        'source': source, 'words': words, 'upload': upload, 'path': path
      };
}

final wordRe = RegExp(r"[A-Za-z][A-Za-z'’\-]*");

String normWord(String w) {
  var s = w.toLowerCase().replaceAll('’', "'");
  s = s.replaceAll(RegExp(r"^[\-']+|[\-']+$"), '');
  return s;
}

/// Port of the book cleaner, used for uploaded PDFs.
List<String> cleanText(String raw) {
  final pages = raw.split('\f').map((p) => p.split('\n').map((l) => l.trimRight()).toList()).toList();
  String norm(String l) => l.trim().toLowerCase().replaceAll(RegExp(r'\d+'), '#');
  final cnt = <String, int>{};
  for (final p in pages) {
    final ne = p.where((l) => l.trim().isNotEmpty).toList();
    final edge = <String>[...ne.take(2), ...(ne.length > 2 ? ne.sublist(ne.length - 2) : [])];
    for (final l in edge) { cnt[norm(l)] = (cnt[norm(l)] ?? 0) + 1; }
  }
  final thr = pages.length * 0.2 > 4 ? pages.length * 0.2 : 4;
  final bad = cnt.entries.where((e) => e.value >= thr).map((e) => e.key).toSet();
  final out = <String>[];
  var cur = <String>[];
  void flush() { if (cur.isNotEmpty) { out.add(cur.join(' ')); cur = []; } }
  for (final p in pages) {
    for (final l in p) {
      var s = l.trim();
      if (s.isEmpty) { flush(); continue; }
      if (bad.contains(norm(s))) continue;
      if (RegExp(r'^[\divxlcIVXLC\-–. ]{1,8}$').hasMatch(s)) continue;
      if (RegExp(r'\.{4,}|(\. ){4,}').hasMatch(s)) { flush(); continue; }
      s = s.replaceAll('\u00ad', '').replaceAll('\ufb01', 'fi').replaceAll('\ufb02', 'fl');
      if (cur.isNotEmpty && cur.last.endsWith('-') && RegExp(r'^[a-z]').hasMatch(s)) {
        cur[cur.length - 1] = cur.last.substring(0, cur.last.length - 1) + s;
      } else { cur.add(s); }
    }
  }
  flush();
  final merged = <String>[];
  for (final t in out) {
    if (merged.isNotEmpty && !RegExp(r'[.!?:;"”)\]]$').hasMatch(merged.last) &&
        RegExp(r'^[a-z]').hasMatch(t) && merged.last.length > 60) {
      merged[merged.length - 1] = '${merged.last} $t';
    } else { merged.add(t); }
  }
  final res = <String>[];
  for (var t in merged) {
    t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    final w = t.split(' ').where((x) => x.isNotEmpty).toList();
    if (w.isEmpty) continue;
    var sym = 0;
    for (final ch in t.split('')) { if ('{}[]();=<>_\$\\|@#'.contains(ch)) sym++; }
    if (w.length >= 3 && sym / t.length > 0.06) continue;
    if (w.length <= 9 && !RegExp(r'[.!?,;:]$').hasMatch(t) && t.length < 80) {
      if (w.length >= 2 && RegExp(r'^[A-Z]').hasMatch(t)) res.add('# $t');
    } else if (w.length >= 5) {
      res.addAll(chunk(t));
    }
  }
  return res;
}

List<String> chunk(String t, [int mx = 420]) {
  final sents = t.split(RegExp(r'(?<=[.!?])\s+(?=[A-Z“"(•])'));
  final o = <String>[];
  var cur = '';
  for (final s in sents) {
    if (cur.isNotEmpty && cur.length + s.length > mx) { o.add(cur); cur = s; }
    else { cur = (cur.isEmpty ? s : '$cur $s'); }
  }
  if (cur.isNotEmpty) o.add(cur);
  return o;
}

class WordEntry {
  String word, ipa, meaning, status; // status: learning | known
  WordEntry(this.word, this.ipa, this.meaning, this.status);
  Map<String, dynamic> toJson() => {'w': word, 'i': ipa, 'm': meaning, 's': status};
  factory WordEntry.fromJson(Map<String, dynamic> j) => WordEntry(j['w'], j['i'] ?? '', j['m'] ?? '', j['s']);
}

class AppState extends ChangeNotifier {
  late SharedPreferences prefs;
  List<Book> books = [];
  Map<String, int> positions = {};
  Map<String, WordEntry> words = {};
  Map<String, String> ipa = {};
  Map<String, String> cache = {};
  String? lastBook;
  double speed = 0.85;
  double fontSize = 19;
  double cal = 18; // speech weight-units per second at speed 1.0, learned from the real voice
  bool showTr = false;
  bool ready = false;
  String geminiKey = '';
  /// Keys for the other free tutor providers (openrouter, groq, cohere). Phone only.
  final Map<String, String> provKeys = {};

  Future<void> init() async {
    prefs = await SharedPreferences.getInstance();
    final cat = jsonDecode(await rootBundle.loadString('assets/catalog.json')) as List;
    books = cat.map((e) => Book.fromJson(e as Map<String, dynamic>)).toList();
    for (final s in prefs.getStringList('uploads') ?? []) {
      books.add(Book.fromJson(jsonDecode(s)));
    }
    positions = Map<String, int>.from(jsonDecode(prefs.getString('pos') ?? '{}'));
    final ws = jsonDecode(prefs.getString('words') ?? '[]') as List;
    for (final w in ws) { final e = WordEntry.fromJson(w); words[e.word] = e; }
    cache = Map<String, String>.from(jsonDecode(prefs.getString('cache') ?? '{}'));
    lastBook = prefs.getString('last');
    speed = prefs.getDouble('speed3') ?? 0.85;
    fontSize = prefs.getDouble('fs') ?? 19;
    cal = prefs.getDouble('cal') ?? 18;
    showTr = prefs.getBool('showtr') ?? false;
    geminiKey = prefs.getString('gemini_key') ?? '';
    for (final id in const ['openrouter', 'groq', 'cohere']) {
      provKeys[id] = prefs.getString('key_$id') ?? '';
    }
    ready = true;
    notifyListeners();
    _loadIpa();
  }

  Future<void> _loadIpa() async {
    try {
      final d = await rootBundle.load('assets/ipa.txt.gz');
      final txt = utf8.decode(gzip.decode(d.buffer.asUint8List()));
      final m = <String, String>{};
      for (final l in txt.split('\n')) {
        final i = l.indexOf('\t');
        if (i > 0) m[l.substring(0, i)] = l.substring(i + 1);
      }
      ipa = m;
      notifyListeners();
    } catch (_) {}
  }

  String ipaOf(String w) {
    final k = normWord(w);
    final v = ipa[k];
    if (v != null) return '/$v/';
    for (final suf in ['s', 'es', 'ed', 'd', 'ing']) {
      if (k.endsWith(suf) && k.length > suf.length + 2) {
        final b = ipa[k.substring(0, k.length - suf.length)];
        if (b != null) return '/$b/';
      }
    }
    return '';
  }

  Future<List<String>> loadParas(Book b) async {
    if (b.upload) {
      final t = await File(b.path!).readAsString();
      return t.split('\n').where((s) => s.trim().isNotEmpty).toList();
    }
    final d = await rootBundle.load('assets/books/${b.id}.gz');
    final t = utf8.decode(gzip.decode(d.buffer.asUint8List()));
    return t.split('\n').where((s) => s.trim().isNotEmpty).toList();
  }

  int posOf(String id) => positions[id] ?? 0;
  void setPos(String id, int p) {
    positions[id] = p;
    lastBook = id;
    prefs.setString('pos', jsonEncode(positions));
    prefs.setString('last', id);
  }

  void setSpeed(double s) { speed = s; prefs.setDouble('speed3', s); notifyListeners(); }
  void setShowTr(bool v) { showTr = v; prefs.setBool('showtr', v); notifyListeners(); }
  void setCal(double v) { cal = v.clamp(8, 40).toDouble(); prefs.setDouble('cal', cal); }
  void setFont(double s) { fontSize = s; prefs.setDouble('fs', s); notifyListeners(); }

  /// Gemini API key for the voice tutor. Stored on the phone only.
  void setGeminiKey(String k) { geminiKey = k; prefs.setString('gemini_key', k); notifyListeners(); }
  void setProviderKey(String id, String k) { provKeys[id] = k; prefs.setString('key_$id', k); notifyListeners(); }
  bool get hasTutorKey => geminiKey.isNotEmpty || provKeys.values.any((v) => v.isNotEmpty);

  void _saveWords() => prefs.setString('words', jsonEncode(words.values.map((e) => e.toJson()).toList()));
  void mark(String word, String ipaS, String meaning, String status) {
    words[word] = WordEntry(word, ipaS, meaning, status);
    _saveWords();
    notifyListeners();
  }
  void removeWord(String w) { words.remove(w); _saveWords(); notifyListeners(); }
  bool isKnown(String w) => words[normWord(w)]?.status == 'known';
  List<WordEntry> byStatus(String s) => words.values.where((e) => e.status == s).toList();

  String lastError = '';
  String _clean(String t) => t.replaceAll(RegExp(r'[\u200e\u200f\u202a-\u202e]'), '').trim();

  /// Returns "main\nalt1 • alt2" or null when every source failed.
  Future<String?> translate(String word) async {
    final k = normWord(word);
    if (cache.containsKey(k) && cache[k]!.isNotEmpty && !cache[k]!.contains('تعذّر')) return cache[k]!;
    final q = Uri.encodeQueryComponent(k);
    final errs = <String>[];
    String? res;
    // 1) Google (dictionary: main meaning + alternatives)
    try {
      final r = await http
          .get(Uri.parse('https://translate.googleapis.com/translate_a/single?client=gtx&sl=en&tl=ar&dt=t&dt=bd&q=$q'),
              headers: {'User-Agent': 'Mozilla/5.0'})
          .timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) throw 'HTTP ${r.statusCode}';
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as List;
      var main = '';
      for (final seg in (j[0] as List)) { main += (seg[0] ?? '').toString(); }
      main = _clean(main);
      final alts = <String>[];
      if (j.length > 1 && j[1] is List) {
        for (final pos in (j[1] as List)) {
          for (final w in (pos[1] as List)) {
            final a = _clean(w.toString());
            if (a.isNotEmpty && a != main && !alts.contains(a) && alts.length < 4) alts.add(a);
          }
        }
      }
      if (main.isNotEmpty) res = alts.isEmpty ? main : '$main\n${alts.join(' • ')}';
    } catch (e) { errs.add('g1:$e'); }
    // 2) Google (second endpoint)
    if (res == null) {
      try {
        final r = await http
            .get(Uri.parse('https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=en&tl=ar&q=$q'))
            .timeout(const Duration(seconds: 10));
        if (r.statusCode != 200) throw 'HTTP ${r.statusCode}';
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        final t = _clean((j is List ? (j[0] is List ? j[0][0] : j[0]) : '').toString());
        if (t.isNotEmpty) res = t;
      } catch (e) { errs.add('g2:$e'); }
    }
    // 3) MyMemory
    if (res == null) {
      try {
        final r = await http
            .get(Uri.parse('https://api.mymemory.translated.net/get?q=$q&langpair=en|ar'))
            .timeout(const Duration(seconds: 10));
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        final t = _clean((j['responseData']['translatedText'] ?? '').toString());
        if (t.isNotEmpty) res = t;
      } catch (e) { errs.add('mm:$e'); }
    }
    if (res == null) {
      lastError = errs.join(' | ');
      return null;
    }
    cache[k] = res;
    prefs.setString('cache', jsonEncode(cache));
    return res;
  }

  final Map<String, String> _sentCache = {};
  /// Arabic translation of a whole sentence (Google, then MyMemory). null on failure.
  Future<String?> translateText(String text) async {
    final q0 = text.trim();
    if (q0.isEmpty) return '';
    if (_sentCache.containsKey(q0)) return _sentCache[q0];
    final q = Uri.encodeQueryComponent(q0);
    String? res;
    try {
      final r = await http
          .get(Uri.parse('https://translate.googleapis.com/translate_a/single?client=gtx&sl=en&tl=ar&dt=t&q=$q'),
              headers: {'User-Agent': 'Mozilla/5.0'})
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 200) {
        final j = jsonDecode(utf8.decode(r.bodyBytes)) as List;
        var m = '';
        for (final seg in (j[0] as List)) { m += (seg[0] ?? '').toString(); }
        m = _clean(m);
        if (m.isNotEmpty) res = m;
      }
    } catch (_) {}
    if (res == null) {
      try {
        final r = await http
            .get(Uri.parse('https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=en&tl=ar&q=$q'))
            .timeout(const Duration(seconds: 10));
        if (r.statusCode == 200) {
          final j = jsonDecode(utf8.decode(r.bodyBytes));
          final t = _clean((j is List ? (j[0] is List ? j[0][0] : j[0]) : '').toString());
          if (t.isNotEmpty) res = t;
        }
      } catch (_) {}
    }
    if (res == null && q0.length <= 480) {
      try {
        final r = await http
            .get(Uri.parse('https://api.mymemory.translated.net/get?q=$q&langpair=en|ar'))
            .timeout(const Duration(seconds: 10));
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        final t = _clean((j['responseData']['translatedText'] ?? '').toString());
        if (t.isNotEmpty) res = t;
      } catch (_) {}
    }
    if (res != null) _sentCache[q0] = res;
    return res;
  }

  final Map<String, List<List<String>>> _exCache = {};
  /// Up to 3 example sentences [english, arabic]. Tatoeba (human translated, CC BY 2.0 FR),
  /// then sentences from the open book itself (translated on the fly).
  Future<List<List<String>>> examples(String word, List<String> paras) async {
    final k = normWord(word);
    if (_exCache.containsKey(k)) return _exCache[k]!;
    final out = <List<String>>[];
    try {
      final r = await http
          .get(Uri.parse('https://tatoeba.org/en/api_v0/search?from=eng&to=ara&query=${Uri.encodeQueryComponent(k)}&orphans=no&unapproved=no&sort=relevance'))
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 200) {
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        final cand = <List<String>>[];
        for (final e in (j['results'] as List)) {
          final en = (e['text'] ?? '').toString();
          String ar = '';
          for (final g in (e['translations'] as List? ?? [])) {
            for (final t in (g is List ? g : [g])) {
              if (ar.isEmpty && t is Map && t['lang'] == 'ara') ar = (t['text'] ?? '').toString();
            }
          }
          if (en.isNotEmpty && ar.isNotEmpty && RegExp('\\b${RegExp.escape(k)}', caseSensitive: false).hasMatch(en)) cand.add([en, ar]);
        }
        cand.sort((a, b) => a[0].length.compareTo(b[0].length));
        final short = cand.where((x) => x[0].length <= 90).toList();
        out.addAll((short.length >= 3 ? short : cand).take(3));
      }
    } catch (_) {}
    if (out.length < 3) {
      final re = RegExp('\\b${RegExp.escape(k)}\\b', caseSensitive: false);
      final have = out.map((x) => x[0]).toSet();
      final found = <String>[];
      for (final p in paras) {
        if (found.length >= 3 - out.length) break;
        if (!re.hasMatch(p)) continue;
        final t = p.startsWith('# ') ? p.substring(2) : p;
        for (final sMatch in t.split(RegExp(r'(?<=[.!?])\s+'))) {
          if (re.hasMatch(sMatch) && sMatch.length >= 25 && sMatch.length <= 170 && !have.contains(sMatch)) {
            found.add(sMatch);
            break;
          }
        }
      }
      for (final f in found) {
        final ar = await translateText(f) ?? '';
        out.add([f, ar]);
      }
    }
    _exCache[k] = out;
    return out;
  }

  static const ch = MethodChannel('readlearn/pdf');
  Future<String> importPdf(String path, String name) async {
    final dir = await getApplicationDocumentsDirectory();
    final id = 'u${DateTime.now().millisecondsSinceEpoch}';
    final raw = '${dir.path}/$id.raw';
    await ch.invokeMethod('extract', {'path': path, 'out': raw});
    final paras = cleanText(await File(raw).readAsString());
    await File(raw).delete();
    final n = paras.where((p) => !p.startsWith('# ')).fold<int>(0, (a, p) => a + p.split(' ').length);
    if (n < 150) throw 'هذا الملف لا يحتوي نصاً قابلاً للقراءة (ربما صور ممسوحة). جرّب PDF نصي.';
    final f = '${dir.path}/$id.txt';
    await File(f).writeAsString(paras.join('\n'));
    final title = name.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
    final b = Book(id, title, 'ملفي', 'كتبي', 'My books', '', '', 'مرفوع من الجهاز', n, true, f);
    books.insert(0, b);
    prefs.setStringList('uploads', books.where((x) => x.upload).map((x) => jsonEncode(x.toJson())).toList());
    notifyListeners();
    return id;
  }

  void deleteUpload(Book b) {
    books.remove(b);
    try { File(b.path!).deleteSync(); } catch (_) {}
    prefs.setStringList('uploads', books.where((x) => x.upload).map((x) => jsonEncode(x.toJson())).toList());
    notifyListeners();
  }
}

class Speaker {
  final FlutterTts tts = FlutterTts();
  void Function(int start, int end)? onWord;
  VoidCallback? onDone;
  VoidCallback? onStart;
  bool _inited = false;
  int base = 0;
  Future<void> init() async {
    if (_inited) return;
    _inited = true;
    try {
      final engines = await tts.getEngines;
      if (engines is List && engines.contains('com.google.android.tts')) {
        await tts.setEngine('com.google.android.tts');
      }
    } catch (_) {}
    await tts.setLanguage('en-US');
    try {
      final p = await SharedPreferences.getInstance();
      final n = p.getString('voice_name');
      final l = p.getString('voice_locale');
      if (n != null && l != null) await tts.setVoice({'name': n, 'locale': l});
    } catch (_) {}
    await tts.setPitch(1.0);
    try { await tts.setQueueMode(1); } catch (_) {}
    tts.setStartHandler(() { onStart?.call(); });
    tts.setCompletionHandler(() { onDone?.call(); });
    tts.setErrorHandler((m) {});
  }

  /// English voices installed on the phone, best first (network/high quality first).
  Future<List<Map<String, String>>> voices() async {
    await init();
    final out = <Map<String, String>>[];
    try {
      final v = await tts.getVoices;
      if (v is List) {
        for (final e in v) {
          if (e is! Map) continue;
          final name = (e['name'] ?? '').toString();
          final loc = (e['locale'] ?? '').toString();
          if (!loc.toLowerCase().startsWith('en')) continue;
          out.add({'name': name, 'locale': loc, 'features': (e['features'] ?? '').toString(), 'quality': (e['quality'] ?? '').toString()});
        }
      }
    } catch (_) {}
    int score(Map<String, String> m) {
      final n = m['name']!.toLowerCase();
      var s = 0;
      if (n.contains('network')) s += 100;
      if (n.contains('neural') || n.contains('wavenet')) s += 50;
      if (m['locale']!.toLowerCase().replaceAll('_', '-') == 'en-us') s += 20;
      if (m['locale']!.toLowerCase().replaceAll('_', '-') == 'en-gb') s += 10;
      if (n.contains('local')) s -= 5;
      return s;
    }
    out.sort((a, b) => score(b).compareTo(score(a)));
    return out;
  }

  Future<void> setVoice(String name, String locale) async {
    await init();
    await tts.setVoice({'name': name, 'locale': locale});
    final p = await SharedPreferences.getInstance();
    await p.setString('voice_name', name);
    await p.setString('voice_locale', locale);
  }

  /// Speaks [t] starting at character [from]. speed 1.0 = normal voice speed.
  Future<void> speak(String t, double speed, {int from = 0}) async {
    await init();
    base = from.clamp(0, t.length);
    await tts.setSpeechRate((0.5 * speed).clamp(0.15, 0.9));
    await tts.speak(t.substring(base));
  }
  /// Sets the rate once, then queues each text (played back to back, no gaps).
  Future<void> setRate(double speed) async {
    await init();
    await tts.setSpeechRate((0.5 * speed).clamp(0.15, 0.9));
  }
  Future<void> enqueue(String t) async { await tts.speak(t); }
  Future<void> stop() async { await tts.stop(); }
}
