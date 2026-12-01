import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:url_launcher/url_launcher.dart';
import 'core.dart';
import 'tutor.dart';

const _enFont = 'NotoSerif';

Color _coverColor(String id) {
  const cs = [Color(0xFF1F5C5B), Color(0xFF8A4B2A), Color(0xFF3C4F76), Color(0xFF6B3F5E), Color(0xFF55703A), Color(0xFF9A6B1E)];
  return cs[id.codeUnits.fold<int>(0, (a, b) => a + b) % cs.length];
}

class LibraryScreen extends StatefulWidget {
  final AppState state;
  const LibraryScreen({super.key, required this.state});
  @override
  State<LibraryScreen> createState() => _LibraryState();
}

class _LibraryState extends State<LibraryScreen> {
  String cat = 'الكل';
  bool busy = false;
  AppState get s => widget.state;

  @override
  void initState() { super.initState(); s.addListener(_r); }
  @override
  void dispose() { s.removeListener(_r); super.dispose(); }
  void _r() { if (mounted) setState(() {}); }

  void open(Book b) => Navigator.push(context, MaterialPageRoute(builder: (_) => ReaderScreen(state: s, book: b)));

  Future<void> addPdf() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
    if (r == null || r.files.isEmpty || r.files.first.path == null) return;
    setState(() => busy = true);
    try {
      final f = r.files.first;
      final id = await s.importPdf(f.path!, f.name);
      if (!mounted) return;
      open(s.books.firstWhere((b) => b.id == id));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is String ? e : 'تعذّر فتح الملف')));
      }
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final cats = ['الكل', ...{...s.books.map((b) => b.category)}];
    final list = s.books.where((b) => cat == 'الكل' || b.category == cat).toList();
    Book? last;
    for (final b in s.books) { if (b.id == s.lastBook) last = b; }
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: busy ? null : addPdf,
        backgroundColor: C.gold,
        foregroundColor: Colors.white,
        icon: busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.upload_file),
        label: Text(busy ? 'جارٍ التحضير…' : 'أضف كتابك (PDF)'),
      ),
      body: SafeArea(
        child: CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [C.teal, C.tealDark]),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Expanded(child: Text('اقرأ وتعلّم', style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold))),
                  IconButton(icon: const Icon(Icons.info_outline, color: Colors.white), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AboutScreen(state: s)))),
                ]),
                const SizedBox(height: 4),
                const Text('يقرأ لك الكتاب بالإنجليزية، واضغط أي كلمة لترى نطقها ومعناها بالعربي.', style: TextStyle(color: Color(0xFFE6F0EE), height: 1.5)),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  _pill('كلماتي (${s.words.length})', Icons.bookmark_outline, () => Navigator.push(context, MaterialPageRoute(builder: (_) => WordsScreen(state: s)))),
                  _pill('تحدث مع المعلّم', Icons.mic, () => Navigator.push(context, MaterialPageRoute(builder: (_) => TutorScreen(state: s)))),
                ]),
              ]),
            ),
          ),
          if (last != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: InkWell(
                  onTap: () => open(last!),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: C.goldSoft, borderRadius: BorderRadius.circular(16)),
                    child: Row(children: [
                      const Icon(Icons.play_circle_fill, color: C.tealDark, size: 34),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('تابع القراءة', style: TextStyle(fontSize: 12, color: C.muted)),
                        Text(last.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, color: C.ink)),
                      ])),
                    ]),
                  ),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 52,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                children: [
                  for (final c in cats)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(
                        label: Text(c),
                        selected: cat == c,
                        selectedColor: C.teal,
                        backgroundColor: C.card,
                        side: const BorderSide(color: C.line),
                        labelStyle: TextStyle(color: cat == c ? Colors.white : C.ink),
                        showCheckmark: false,
                        onSelected: (_) => setState(() => cat = c),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SliverList(
            delegate: SliverChildBuilderDelegate((ctx, i) => _bookCard(list[i]), childCount: list.length),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 90)),
        ]),
      ),
    );
  }

  Widget _pill(String t, IconData i, VoidCallback f) => InkWell(
        onTap: f,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(color: const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(i, color: Colors.white, size: 18), const SizedBox(width: 6),
            Text(t, style: const TextStyle(color: Colors.white)),
          ]),
        ),
      );

  Widget _bookCard(Book b) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        child: InkWell(
          onTap: () => open(b),
          onLongPress: b.upload
              ? () => showDialog(
                  context: context,
                  builder: (_) => AlertDialog(
                        title: const Text('حذف الكتاب؟'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
                          TextButton(onPressed: () { s.deleteUpload(b); Navigator.pop(context); }, child: const Text('حذف')),
                        ],
                      ))
              : null,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(18), border: Border.all(color: C.line)),
            child: Row(children: [
              Container(
                width: 58, height: 78,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: _coverColor(b.id), borderRadius: BorderRadius.circular(8)),
                alignment: Alignment.center,
                child: Text(b.title, maxLines: 4, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 9, fontFamily: _enFont, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(b.title, maxLines: 2, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr,
                    style: const TextStyle(fontFamily: _enFont, fontWeight: FontWeight.bold, color: C.ink, fontSize: 15)),
                const SizedBox(height: 4),
                Text(b.category, style: const TextStyle(color: C.gold, fontSize: 12, fontWeight: FontWeight.bold)),
                const SizedBox(height: 2),
                Text('${b.words ~/ 1000} ألف كلمة${s.posOf(b.id) > 0 ? ' • بدأت' : ''}', style: const TextStyle(color: C.muted, fontSize: 12)),
              ])),
              const Icon(Icons.chevron_left, color: C.muted),
            ]),
          ),
        ),
      );
}

class ReaderScreen extends StatefulWidget {
  final AppState state;
  final Book book;
  const ReaderScreen({super.key, required this.state, required this.book});
  @override
  State<ReaderScreen> createState() => _ReaderState();
}

class _Unit {
  final int p, from, to;
  final String text;
  final double weight;
  _Unit(this.p, this.from, this.to, this.text, this.weight);
}

class _Tok {
  final int s, e;
  final double c0, c1;
  _Tok(this.s, this.e, this.c0, this.c1);
}

/// Splits paragraph text into sentence-sized ranges [start,end).
List<List<int>> splitSentences(String t) {
  final pieces = <List<int>>[];
  final re = RegExp(r'(?<=[.!?])["”)\]]*\s+(?=[A-Z0-9"“(•])');
  var a = 0;
  final cuts = <int>[];
  for (final m in re.allMatches(t)) { cuts.add(m.end); }
  cuts.add(t.length);
  for (final e in cuts) {
    if (e > a) { pieces.add([a, e]); a = e; }
  }
  // split very long sentences at commas / semicolons / colons
  final out = <List<int>>[];
  for (final p in pieces) {
    var a2 = p[0];
    final b = p[1];
    while (b - a2 > 190) {
      var cut = -1;
      for (var k = a2 + 90; k < a2 + 170 && k < b - 20; k++) {
        if (t[k] == ',' || t[k] == ';' || t[k] == ':') { cut = k + 1; }
      }
      if (cut < 0) {
        final sp = t.lastIndexOf(' ', a2 + 150);
        cut = sp > a2 + 40 ? sp + 1 : a2 + 150;
      }
      out.add([a2, cut]);
      a2 = cut;
    }
    out.add([a2, b]);
  }
  // merge pieces with no letters/digits into the previous one
  final res = <List<int>>[];
  for (final p in out) {
    if (!RegExp(r'[A-Za-z0-9]').hasMatch(t.substring(p[0], p[1]))) {
      if (res.isNotEmpty) { res.last[1] = p[1]; }
      continue;
    }
    res.add([p[0], p[1]]);
  }
  return res;
}

double _wordWeight(String t, int s, int e) {
  var w = 0.0;
  for (var k = s; k < e; k++) {
    final ch = t.codeUnitAt(k);
    w += (ch >= 48 && ch <= 57) ? 3.0 : 1.0;
  }
  // trailing punctuation adds a pause
  if (e < t.length) {
    final p = t[e];
    if (p == ',') { w += 4; }
    else if (p == '.' || p == '!' || p == '?') { w += 8; }
    else if (p == ':' || p == ';') { w += 5; }
  }
  return w;
}

class _ReaderState extends State<ReaderScreen> {
  AppState get s => widget.state;
  List<String> paras = [];
  int idx = 0;
  bool playing = false;
  bool loaded = false;
  int hs = -1, he = -1; // current word (offsets in the displayed paragraph)
  int ss = -1, se = -1; // current sentence
  final sp = Speaker();
  final ctl = ItemScrollController();
  int resumeAt = 0;

  // playback queue
  List<_Unit> units = [];
  int startedCount = 0, doneCount = 0;
  int nextPara = 0;
  DateTime? segT0;
  double segDur = 1;
  List<_Tok> toks = [];
  Timer? tick;
  String trFor = '', trText = '';

  @override
  void initState() {
    super.initState();
    s.addListener(_r);
    sp.onStart = _onStart;
    sp.onDone = _onDone;
    _load();
  }

  void _r() { if (mounted) setState(() {}); }

  Future<void> _load() async {
    final p = await s.loadParas(widget.book);
    if (!mounted) return;
    setState(() { paras = p; idx = s.posOf(widget.book.id).clamp(0, p.isEmpty ? 0 : p.length - 1); loaded = true; });
    WidgetsBinding.instance.addPostFrameCallback((_) { if (ctl.isAttached) ctl.jumpTo(index: idx); });
    play();
  }

  String _plain(String t) => t.startsWith('# ') ? t.substring(2) : t;

  String _curSentence() {
    if (paras.isEmpty) return '';
    final t = _plain(paras[idx]);
    final rs = splitSentences(t);
    if (rs.isEmpty) return t;
    final cur = ss >= 0 ? ss : resumeAt;
    var k = 0;
    for (var i = 0; i < rs.length; i++) { if (cur >= rs[i][0]) k = i; }
    return t.substring(rs[k][0], rs[k][1]).trim();
  }

  void _updateTr() {
    if (!mounted || !s.showTr) return;
    final txt = _curSentence();
    if (txt.isEmpty || txt == trFor) return;
    trFor = txt;
    setState(() => trText = '');
    s.translateText(txt).then((r) {
      if (!mounted || trFor != txt) return;
      setState(() => trText = r ?? 'تعذّرت ترجمة الجملة، تأكد من الإنترنت');
    });
  }

  void jumpSentence(int dir) {
    if (paras.isEmpty) return;
    final t = _plain(paras[idx]);
    final rs = splitSentences(t);
    final cur = ss >= 0 ? ss : resumeAt;
    var k = 0;
    for (var i = 0; i < rs.length; i++) { if (cur >= rs[i][0]) k = i; }
    var np = idx;
    var from = 0;
    final nk = k + dir;
    if (nk < 0) {
      if (idx == 0) { from = 0; }
      else {
        np = idx - 1;
        final r2 = splitSentences(_plain(paras[np]));
        from = r2.isEmpty ? 0 : r2.last[0];
      }
    } else if (nk >= rs.length) {
      if (idx + 1 >= paras.length) return;
      np = idx + 1;
      from = 0;
    } else {
      from = rs[nk][0];
    }
    resumeAt = from;
    final rr = splitSentences(_plain(paras[np]));
    var a = -1, b = -1;
    for (final r in rr) { if (from >= r[0] && from < r[1]) { a = r[0]; b = r[1]; } }
    setState(() { idx = np; hs = -1; he = -1; ss = a; se = b; });
    s.setPos(widget.book.id, np);
    if (ctl.isAttached) ctl.scrollTo(index: np, duration: const Duration(milliseconds: 300), alignment: 0.05);
    if (playing) { play(); } else { _updateTr(); }
  }

  void _fill() {
    // keep about 6 sentences queued ahead so the voice never pauses between paragraphs
    while (playing && units.length - startedCount < 6 && nextPara < paras.length) {
      final p = nextPara++;
      final t = _plain(paras[p]);
      final first = units.isEmpty;
      final from0 = first ? resumeAt.clamp(0, t.length).toInt() : 0;
      for (final r in splitSentences(t)) {
        if (r[1] <= from0) continue;
        final a = r[0] < from0 ? from0 : r[0];
        final txt = t.substring(a, r[1]);
        final u = _Unit(p, a, r[1], txt, _wordWeight(txt, 0, txt.length) + 6);
        units.add(u);
        sp.enqueue(txt);
      }
    }
  }

  Future<void> play() async {
    if (paras.isEmpty) return;
    tick?.cancel();
    await sp.stop();
    units = [];
    startedCount = 0; doneCount = 0;
    nextPara = idx;
    segT0 = null;
    final t = _plain(paras[idx]);
    if (resumeAt >= t.length) resumeAt = 0;
    setState(() { playing = true; hs = -1; he = -1; ss = -1; se = -1; });
    await sp.setRate(s.speed);
    _fill();
    _updateTr();
    tick = Timer.periodic(const Duration(milliseconds: 90), (_) => _tick());
  }

  void _onStart() {
    if (!mounted || !playing || startedCount >= units.length) return;
    final u = units[startedCount++];
    final t = _plain(paras[u.p]);
    final ws = <_Tok>[];
    final ms = wordRe.allMatches(t.substring(u.from, u.to)).toList();
    var total = 0.0;
    final wts = ms.map((m) => _wordWeight(u.text, m.start, m.end)).toList();
    for (final w in wts) { total += w; }
    var acc = 0.0;
    for (var k = 0; k < ms.length; k++) {
      ws.add(_Tok(u.from + ms[k].start, u.from + ms[k].end, acc / (total + 6), (acc + wts[k]) / (total + 6)));
      acc += wts[k];
    }
    toks = ws;
    segT0 = DateTime.now();
    segDur = (u.weight) / (s.cal * s.speed);
    if (u.p != idx) {
      s.setPos(widget.book.id, u.p);
      if (ctl.isAttached) ctl.scrollTo(index: u.p, duration: const Duration(milliseconds: 350), alignment: 0.05);
    }
    setState(() {
      idx = u.p;
      ss = u.from; se = u.to;
      hs = toks.isEmpty ? -1 : toks.first.s;
      he = toks.isEmpty ? -1 : toks.first.e;
    });
    _fill();
    _updateTr();
  }

  void _onDone() {
    if (!mounted || !playing || doneCount >= units.length) return;
    final u = units[doneCount++];
    final t0 = segT0;
    if (t0 != null && doneCount == startedCount && u.weight > 30) {
      final actual = DateTime.now().difference(t0).inMilliseconds / 1000.0;
      if (actual > 1.0) {
        final measured = u.weight / (actual * s.speed);
        s.setCal(s.cal * 0.7 + measured * 0.3);
      }
    }
    if (doneCount >= units.length && nextPara >= paras.length) {
      tick?.cancel();
      setState(() { playing = false; hs = -1; he = -1; ss = -1; se = -1; });
    }
  }

  void _tick() {
    if (!mounted || !playing || segT0 == null || toks.isEmpty) return;
    final el = DateTime.now().difference(segT0!).inMilliseconds / 1000.0 - 0.12;
    final f = el / segDur;
    _Tok cur = toks.first;
    for (final k in toks) { if (f >= k.c0) { cur = k; } else { break; } }
    if (cur.s != hs) setState(() { hs = cur.s; he = cur.e; });
  }

  Future<void> pause() async {
    tick?.cancel();
    if (hs >= 0) resumeAt = hs;
    setState(() => playing = false);
    await sp.stop();
  }

  void goTo(int i, {bool speak = false}) {
    if (i < 0 || i >= paras.length) return;
    resumeAt = 0;
    setState(() { idx = i; hs = -1; he = -1; ss = -1; se = -1; });
    s.setPos(widget.book.id, i);
    if (ctl.isAttached) ctl.scrollTo(index: i, duration: const Duration(milliseconds: 350), alignment: 0.05);
    if (speak || playing) play();
  }

  @override
  void dispose() {
    tick?.cancel();
    s.removeListener(_r);
    sp.onDone = null; sp.onStart = null;
    sp.stop();
    super.dispose();
  }

  Future<void> onWord(String w) async {
    final was = playing;
    if (was) await pause();
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      backgroundColor: C.card,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (_) => Directionality(textDirection: TextDirection.rtl, child: WordCard(state: s, word: w, speaker: sp, paras: paras)),
    );
    if (was && mounted) play();
  }

  Future<void> _pickVoice() async {
    final was = playing;
    if (was) await pause();
    final vs = await sp.voices();
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      backgroundColor: C.card,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 18, 20, 6),
              child: Text('اختر صوت القراءة', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: C.tealDark)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('اضغط على صوت لتجربته. الأصوات التي فيها network أوضح وأطبع عادة. إذا القائمة قصيرة: إعدادات الجوال > تحويل النص إلى كلام > نزّل أصوات إنجليزية.', style: TextStyle(fontSize: 12, color: C.muted)),
            ),
            if (vs.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: Text('ما لقيت أصوات إنجليزية مثبتة. ثبّت Speech Services by Google.', textAlign: TextAlign.center))
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: vs.length,
                  itemBuilder: (c, i) {
                    final v = vs[i];
                    return ListTile(
                      title: Directionality(textDirection: TextDirection.ltr, child: Text(v['name']!, style: const TextStyle(fontSize: 14))),
                      subtitle: Directionality(textDirection: TextDirection.ltr, child: Text(v['locale']!, style: const TextStyle(fontSize: 12))),
                      trailing: const Icon(Icons.play_circle_outline, color: C.teal),
                      onTap: () async {
                        await sp.stop();
                        await sp.setVoice(v['name']!, v['locale']!);
                        await sp.speak('Good morning. This is how I will read your book, clearly and naturally.', s.speed);
                      },
                    );
                  },
                ),
              ),
          ]),
        ),
      ),
    );
    await sp.stop();
    if (was && mounted) play();
  }

  int get newCount {
    if (paras.isEmpty) return 0;
    final seen = <String>{};
    for (final m in wordRe.allMatches(paras[idx])) {
      final w = normWord(m.group(0)!);
      if (w.length >= 4 && !s.isKnown(w)) seen.add(w);
    }
    return seen.length;
  }

  @override
  Widget build(BuildContext context) {
    final speeds = [0.6, 0.7, 0.8, 0.85, 0.9, 1.0, 1.1];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.book.title, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: const TextStyle(fontFamily: _enFont, fontSize: 15, fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: 'ترجمة الجملة',
            icon: Icon(Icons.translate, color: s.showTr ? C.gold : null),
            onPressed: () { s.setShowTr(!s.showTr); _updateTr(); },
          ),
          IconButton(tooltip: 'الصوت', icon: const Icon(Icons.record_voice_over_outlined), onPressed: _pickVoice),
          IconButton(icon: const Icon(Icons.text_decrease), onPressed: () => s.setFont((s.fontSize - 1).clamp(14, 30))),
          IconButton(icon: const Icon(Icons.text_increase), onPressed: () => s.setFont((s.fontSize + 1).clamp(14, 30))),
        ],
      ),
      body: !loaded
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Row(children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(color: C.goldSoft, borderRadius: BorderRadius.circular(14)),
                    child: Text('$newCount+ كلمة جديدة', style: const TextStyle(color: C.tealDark, fontWeight: FontWeight.bold, fontSize: 12)),
                  ),
                  const Spacer(),
                  Text('${idx + 1} / ${paras.length}', style: const TextStyle(color: C.muted, fontSize: 12)),
                ]),
              ),
              LinearProgressIndicator(value: paras.isEmpty ? 0 : (idx + 1) / paras.length, color: C.gold, backgroundColor: C.line, minHeight: 3),
              Expanded(
                child: ScrollablePositionedList.builder(
                  itemScrollController: ctl,
                  itemCount: paras.length,
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
                  itemBuilder: (c, i) => ParaView(
                    key: ValueKey('$i-${s.fontSize}-${i == idx ? '$hs-$ss' : ''}-${s.words.length}'),
                    text: paras[i],
                    current: i == idx,
                    hs: i == idx ? hs : -1,
                    he: i == idx ? he : -1,
                    ss: i == idx ? ss : -1,
                    se: i == idx ? se : -1,
                    fontSize: s.fontSize,
                    state: s,
                    onWord: onWord,
                    onTapPara: () => goTo(i, speak: playing),
                  ),
                ),
              ),
              if (s.showTr)
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 130),
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  decoration: const BoxDecoration(color: C.goldSoft),
                  child: SingleChildScrollView(
                    child: trText.isEmpty
                        ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                        : Text(trText, textAlign: TextAlign.right, style: const TextStyle(fontSize: 17, height: 1.6, color: C.tealDark, fontWeight: FontWeight.w600)),
                  ),
                ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: const BoxDecoration(color: C.card, border: Border(top: BorderSide(color: C.line))),
                child: SafeArea(
                  top: false,
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                    PopupMenuButton<double>(
                      tooltip: 'سرعة القراءة',
                      initialValue: s.speed,
                      onSelected: (v) {
                        s.setSpeed(v);
                        if (playing) { if (hs >= 0) resumeAt = hs; play(); }
                      },
                      itemBuilder: (_) => speeds.map((v) => PopupMenuItem(value: v, child: Text(v == 1.0 ? 'عادية (1.0×)' : '${v}×', style: TextStyle(fontWeight: v == s.speed ? FontWeight.bold : FontWeight.normal)))).toList(),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(border: Border.all(color: C.line), borderRadius: BorderRadius.circular(12)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.speed, color: C.teal, size: 20),
                          const SizedBox(width: 4),
                          Text('${s.speed}×', style: const TextStyle(fontWeight: FontWeight.bold, color: C.teal)),
                        ]),
                      ),
                    ),
                    IconButton(
                      tooltip: 'إعادة الفقرة من البداية',
                      icon: const Icon(Icons.replay, size: 28),
                      color: C.teal,
                      onPressed: () { resumeAt = 0; play(); },
                    ),
                    IconButton(icon: const Icon(Icons.skip_next, size: 30), color: C.teal, tooltip: 'الجملة التالية', onPressed: () => jumpSentence(1)),
                    InkWell(
                      onTap: () => playing ? pause() : play(),
                      child: Container(
                        width: 60, height: 60,
                        decoration: const BoxDecoration(color: C.teal, shape: BoxShape.circle),
                        child: Icon(playing ? Icons.pause : Icons.play_arrow, color: Colors.white, size: 34),
                      ),
                    ),
                    IconButton(icon: const Icon(Icons.skip_previous, size: 30), color: C.teal, tooltip: 'الجملة السابقة', onPressed: () => jumpSentence(-1)),
                    IconButton(icon: const Icon(Icons.bookmark_outline), color: C.teal, onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => WordsScreen(state: s)))),
                  ]),
                ),
              ),
            ]),
    );
  }
}

class ParaView extends StatefulWidget {
  final String text;
  final bool current;
  final int hs, he, ss, se;
  final double fontSize;
  final AppState state;
  final void Function(String) onWord;
  final VoidCallback onTapPara;
  const ParaView({super.key, required this.text, required this.current, required this.hs, required this.he, this.ss = -1, this.se = -1, required this.fontSize, required this.state, required this.onWord, required this.onTapPara});
  @override
  State<ParaView> createState() => _ParaViewState();
}

class _ParaViewState extends State<ParaView> {
  final recs = <TapGestureRecognizer>[];
  @override
  void dispose() { for (final r in recs) { r.dispose(); } super.dispose(); }

  @override
  Widget build(BuildContext context) {
    for (final r in recs) { r.dispose(); }
    recs.clear();
    final head = widget.text.startsWith('# ');
    final t = head ? widget.text.substring(2) : widget.text;
    final spans = <InlineSpan>[];
    var last = 0;
    final base = TextStyle(
      fontFamily: _enFont, color: C.ink, height: 1.7,
      fontSize: head ? widget.fontSize + 3 : widget.fontSize,
      fontWeight: head ? FontWeight.bold : FontWeight.normal,
    );
    for (final m in wordRe.allMatches(t)) {
      if (m.start > last) spans.add(TextSpan(text: t.substring(last, m.start)));
      final w = m.group(0)!;
      final hl = widget.hs >= 0 && m.start == widget.hs;
      final inS = widget.ss >= 0 && m.start >= widget.ss && m.start < widget.se;
      final e = widget.state.words[normWord(w)];
      final rec = TapGestureRecognizer()..onTap = () => widget.onWord(w);
      recs.add(rec);
      spans.add(TextSpan(
        text: w,
        recognizer: rec,
        style: TextStyle(
          backgroundColor: hl ? C.goldSoft : (inS ? const Color(0x1A1F5C5B) : (e != null && e.status == 'learning' ? const Color(0x33C98A2B) : null)),
          decoration: e != null && e.status == 'learning' ? TextDecoration.underline : null,
          decorationColor: C.gold,
          color: e != null && e.status == 'known' ? C.muted : null,
        ),
      ));
      last = m.end;
    }
    if (last < t.length) spans.add(TextSpan(text: t.substring(last)));
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: widget.current ? C.card : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: widget.current ? C.line : Colors.transparent),
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Text.rich(TextSpan(style: base, children: spans), textAlign: TextAlign.left),
      ),
    );
  }
}

class WordCard extends StatefulWidget {
  final AppState state;
  final String word;
  final Speaker speaker;
  final List<String> paras;
  const WordCard({super.key, required this.state, required this.word, required this.speaker, this.paras = const []});
  @override
  State<WordCard> createState() => _WordCardState();
}

class _WordCardState extends State<WordCard> {
  String meaning = '';
  bool loading = true;
  bool failed = false;
  List<List<String>>? exs;
  late final String w = normWord(widget.word);

  @override
  void initState() {
    super.initState();
    final e = widget.state.words[w];
    if (e != null && e.meaning.isNotEmpty) { meaning = e.meaning; loading = false; }
    else { _fetch(); }
    widget.state.examples(w, widget.paras).then((x) { if (mounted) setState(() => exs = x); });
  }

  void _fetch() {
    setState(() { loading = true; failed = false; });
    widget.state.translate(w).then((t) {
      if (!mounted) return;
      setState(() { loading = false; failed = t == null; meaning = t ?? ''; });
    });
  }

  void _mark(String st) {
    widget.state.mark(w, widget.state.ipaOf(w), meaning.split('\n').first, st);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final ipa = widget.state.ipaOf(w);
    return SafeArea(child: SingleChildScrollView(child: Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 28),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 44, height: 4, decoration: BoxDecoration(color: C.line, borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 18),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Directionality(textDirection: TextDirection.ltr, child: Text(w, style: const TextStyle(fontFamily: _enFont, fontSize: 32, fontWeight: FontWeight.bold, color: C.ink))),
          const SizedBox(width: 10),
          IconButton(
            icon: const Icon(Icons.volume_up, color: C.teal, size: 28),
            onPressed: () => widget.speaker.speak(w, 0.8),
          ),
        ]),
        if (ipa.isNotEmpty)
          Directionality(textDirection: TextDirection.ltr, child: Text(ipa, style: const TextStyle(fontFamily: 'NotoSans', fontSize: 18, color: C.gold))),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: C.paper, borderRadius: BorderRadius.circular(16)),
          child: loading
              ? const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
              : failed
                  ? Column(children: [
                      const Text('تعذّرت الترجمة', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: C.tealDark)),
                      const SizedBox(height: 4),
                      Text(widget.state.lastError, maxLines: 3, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 10, color: C.muted)),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(onPressed: _fetch, icon: const Icon(Icons.refresh), label: const Text('إعادة المحاولة')),
                    ])
                  : Column(children: [
                      Text(meaning.split('\n').first, textAlign: TextAlign.center, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: C.tealDark)),
                      if (meaning.contains('\n')) ...[
                        const SizedBox(height: 8),
                        Text(meaning.split('\n').sublist(1).join(' '), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, color: C.muted)),
                      ],
                    ]),
        ),
        const SizedBox(height: 14),
        Align(alignment: Alignment.centerRight, child: Text('أمثلة', style: TextStyle(fontWeight: FontWeight.bold, color: C.teal, fontSize: 15))),
        const SizedBox(height: 6),
        if (exs == null)
          const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
        else if (exs!.isEmpty)
          const Align(alignment: Alignment.centerRight, child: Text('ما لقيت أمثلة لهذه الكلمة.', style: TextStyle(color: C.muted)))
        else
          for (final e in exs!)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: C.paper, borderRadius: BorderRadius.circular(12)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Directionality(textDirection: TextDirection.ltr, child: Text(e[0], style: const TextStyle(fontFamily: _enFont, fontSize: 15, color: C.ink, height: 1.5))),
                if (e[1].isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Align(alignment: Alignment.centerRight, child: Text(e[1], textAlign: TextAlign.right, style: const TextStyle(fontSize: 14, color: C.muted, height: 1.5))),
                ],
              ]),
            ),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: C.teal, padding: const EdgeInsets.symmetric(vertical: 14)),
            onPressed: (loading || failed) ? null : () => _mark('known'),
            child: const Text('أعرف', style: TextStyle(fontSize: 16)),
          )),
          const SizedBox(width: 12),
          Expanded(child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: C.gold, padding: const EdgeInsets.symmetric(vertical: 14)),
            onPressed: (loading || failed) ? null : () => _mark('learning'),
            child: const Text('أتعلم', style: TextStyle(fontSize: 16)),
          )),
        ]),
      ]),
    )));
  }
}

class WordsScreen extends StatefulWidget {
  final AppState state;
  const WordsScreen({super.key, required this.state});
  @override
  State<WordsScreen> createState() => _WordsState();
}

class _WordsState extends State<WordsScreen> {
  AppState get s => widget.state;
  @override
  void initState() { super.initState(); s.addListener(_r); }
  @override
  void dispose() { s.removeListener(_r); super.dispose(); }
  void _r() { if (mounted) setState(() {}); }

  Widget _list(String st) {
    final l = s.byStatus(st);
    if (l.isEmpty) return const Center(child: Text('لا توجد كلمات هنا بعد', style: TextStyle(color: C.muted)));
    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: l.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (c, i) {
        final e = l[i];
        return Dismissible(
          key: ValueKey(e.word),
          onDismissed: (_) => s.removeWord(e.word),
          background: Container(color: Colors.red.shade100),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: C.line)),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Directionality(textDirection: TextDirection.ltr, child: Text(e.word, style: const TextStyle(fontFamily: _enFont, fontSize: 19, fontWeight: FontWeight.bold))),
                Directionality(textDirection: TextDirection.ltr, child: Text(e.ipa, style: const TextStyle(fontFamily: 'NotoSans', color: C.gold))),
              ])),
              Text(e.meaning, style: const TextStyle(fontSize: 17, color: C.tealDark, fontWeight: FontWeight.bold)),
              IconButton(
                icon: Icon(st == 'learning' ? Icons.check_circle_outline : Icons.replay, color: C.teal),
                onPressed: () => s.mark(e.word, e.ipa, e.meaning, st == 'learning' ? 'known' : 'learning'),
              ),
            ]),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('كلماتي', style: TextStyle(fontWeight: FontWeight.bold)),
            bottom: const TabBar(labelColor: C.teal, indicatorColor: C.gold, tabs: [Tab(text: 'أتعلم'), Tab(text: 'أعرف')]),
            actions: [
              TextButton.icon(
                onPressed: () {
                  final l = s.byStatus('learning');
                  if (l.isEmpty) return;
                  Navigator.push(context, MaterialPageRoute(builder: (_) => ReviewScreen(state: s, cards: l)));
                },
                icon: const Icon(Icons.style, color: C.gold),
                label: const Text('مراجعة', style: TextStyle(color: C.gold)),
              ),
            ],
          ),
          body: TabBarView(children: [_list('learning'), _list('known')]),
        ),
      );
}

class ReviewScreen extends StatefulWidget {
  final AppState state;
  final List<WordEntry> cards;
  const ReviewScreen({super.key, required this.state, required this.cards});
  @override
  State<ReviewScreen> createState() => _ReviewState();
}

class _ReviewState extends State<ReviewScreen> {
  int i = 0;
  bool show = false;
  @override
  Widget build(BuildContext context) {
    if (i >= widget.cards.length) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('أحسنت! انتهت المراجعة', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: C.teal))));
    }
    final e = widget.cards[i];
    return Scaffold(
      appBar: AppBar(title: Text('مراجعة ${i + 1} / ${widget.cards.length}')),
      body: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(children: [
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => show = true),
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(24), border: Border.all(color: C.line)),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Directionality(textDirection: TextDirection.ltr, child: Text(e.word, style: const TextStyle(fontFamily: _enFont, fontSize: 38, fontWeight: FontWeight.bold))),
                  Directionality(textDirection: TextDirection.ltr, child: Text(e.ipa, style: const TextStyle(fontFamily: 'NotoSans', fontSize: 18, color: C.gold))),
                  const SizedBox(height: 22),
                  Text(show ? e.meaning : 'اضغط لإظهار المعنى', style: TextStyle(fontSize: show ? 28 : 15, color: show ? C.tealDark : C.muted, fontWeight: FontWeight.bold)),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: C.teal, padding: const EdgeInsets.symmetric(vertical: 14)),
              onPressed: () { widget.state.mark(e.word, e.ipa, e.meaning, 'known'); setState(() { i++; show = false; }); },
              child: const Text('صرت أعرفها'),
            )),
            const SizedBox(width: 12),
            Expanded(child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: C.gold, padding: const EdgeInsets.symmetric(vertical: 14)),
              onPressed: () => setState(() { i++; show = false; }),
              child: const Text('التالية'),
            )),
          ]),
        ]),
      ),
    );
  }
}

class AboutScreen extends StatelessWidget {
  final AppState state;
  const AboutScreen({super.key, required this.state});
  @override
  Widget build(BuildContext context) {
    final bs = state.books.where((b) => !b.upload).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('عن التطبيق والتراخيص', style: TextStyle(fontWeight: FontWeight.bold))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => launchUrl(Uri.parse('https://wa.me/967775130005'), mode: LaunchMode.externalApplication),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
            child: Row(children: [
              const Icon(Icons.chat, color: C.teal),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('هيثم العريفي - برمجة وتصميم', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  const SizedBox(height: 4),
                  Directionality(textDirection: TextDirection.ltr, child: const Text('+967 775 130 005 (واتساب)', style: TextStyle(color: C.teal, fontWeight: FontWeight.bold))),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 14),
        const Text('اقرأ وتعلّم تطبيق مجاني لتعلّم الإنجليزية من القراءة. الكتب المرفقة كلها كتب مفتوحة الترخيص، وتبقى حقوقها لأصحابها حسب الترخيص المذكور لكل كتاب.', style: TextStyle(height: 1.7)),
        const SizedBox(height: 10),
        const Text('الترجمة تتم عبر خدمة MyMemory (تحتاج إنترنت). النطق بالرموز (IPA) من قاموس CMU Pronouncing Dictionary. القراءة الصوتية من محرك الجهاز. الجمل المثالية من مشروع Tatoeba (ترخيص CC BY 2.0 FR) أو من الكتب نفسها.', style: TextStyle(height: 1.7, color: C.muted)),
        const SizedBox(height: 16),
        const Text('الكتب والتراخيص', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17, color: C.teal)),
        for (final b in bs)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(b.title, style: const TextStyle(fontFamily: _enFont, fontWeight: FontWeight.bold)),
                Text('${b.author} • ${b.source}', style: const TextStyle(fontSize: 12, color: C.muted)),
                Text(b.license, style: const TextStyle(fontSize: 12, color: C.gold, fontWeight: FontWeight.bold)),
              ]),
            ),
          ),
      ]),
    );
  }
}
