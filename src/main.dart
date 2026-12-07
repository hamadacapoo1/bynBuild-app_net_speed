import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const repo = String.fromEnvironment('REPO');
const ch = MethodChannel('appspeed');

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'سرعة التطبيقات',
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.teal, brightness: Brightness.dark),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: const Home(),
      );
}

class Info {
  final String name;
  final Uint8List? icon;
  Info(this.name, this.icon);
}

class Usage {
  double down = 0, up = 0;
  int tRx = 0, tTx = 0;
}

String spd(double b) {
  if (b < 1024) return '${b.toStringAsFixed(0)} B/s';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(1)} KB/s';
  return '${(b / 1048576).toStringAsFixed(2)} MB/s';
}

String sz(int b) {
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(1)} KB';
  if (b < 1073741824) return '${(b / 1048576).toStringAsFixed(1)} MB';
  return '${(b / 1073741824).toStringAsFixed(2)} GB';
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  bool? access;
  bool loading = true, busy = false, onlyActive = true;
  String? error;
  final apps = <int, Info>{};
  final usage = <int, Usage>{};
  Map<int, List<int>> prev = {};
  int prevT = 0;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    init();
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      init();
    } else if (s == AppLifecycleState.paused) {
      timer?.cancel();
      timer = null;
    }
  }

  Future<void> init() async {
    if (busy) return;
    busy = true;
    timer?.cancel();
    timer = null;
    try {
      final ok = await ch.invokeMethod<bool>('hasAccess') ?? false;
      if (!mounted) return;
      setState(() {
        access = ok;
        error = null;
      });
      if (ok) {
        if (apps.isEmpty) {
          setState(() => loading = true);
          final l = await ch.invokeMethod<List<dynamic>>('apps') ?? [];
          for (final m in l) {
            apps[m['uid'] as int] = Info(m['name'] as String, m['icon'] as Uint8List?);
          }
        }
        prev = {};
        prevT = 0;
        await tick();
        timer = Timer.periodic(const Duration(seconds: 2), (_) => tick());
      }
    } catch (e) {
      if (mounted) setState(() => error = 'تعذر قراءة البيانات: $e');
    } finally {
      busy = false;
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> tick() async {
    try {
      final raw = await ch.invokeMethod<Map<dynamic, dynamic>>('snapshot') ?? {};
      final now = DateTime.now().millisecondsSinceEpoch;
      final cur = <int, List<int>>{};
      raw.forEach((k, v) {
        final l = v as List;
        cur[k as int] = [l[0] as int, l[1] as int];
      });
      if (prevT > 0) {
        final dt = (now - prevT) / 1000.0;
        if (dt > 0) {
          cur.forEach((uid, c) {
            final p = prev[uid];
            final u = usage.putIfAbsent(uid, () => Usage());
            final dr = p == null ? 0 : c[0] - p[0];
            final dx = p == null ? 0 : c[1] - p[1];
            u.down = dr > 0 ? dr / dt : 0;
            u.up = dx > 0 ? dx / dt : 0;
            if (dr > 0) u.tRx += dr;
            if (dx > 0) u.tTx += dx;
          });
        }
      }
      prev = cur;
      prevT = now;
      if (mounted) setState(() => error = null);
    } catch (e) {
      if (mounted) setState(() => error = 'تعذر قراءة البيانات: $e');
    }
  }

  void snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> checkUpdate() async {
    if (repo.isEmpty) {
      snack('لم يتم تحديد مستودع التحديث أثناء البناء');
      return;
    }
    final prog = ValueNotifier<double?>(null);
    final msg = ValueNotifier<String>('جاري البحث عن تحديث...');
    bool closed = false;
    void close() {
      if (!closed && mounted) {
        closed = true;
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: AnimatedBuilder(
            animation: Listenable.merge([prog, msg]),
            builder: (_, __) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(msg.value), const SizedBox(height: 16), LinearProgressIndicator(value: prog.value)],
            ),
          ),
        ),
      ),
    );

    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final cur = await ch.invokeMethod<int>('version') ?? 0;
      final req = await c.getUrl(Uri.parse('https://api.github.com/repos/$repo/releases/latest'));
      req.headers.set('User-Agent', 'appspeed');
      req.headers.set('Accept', 'application/vnd.github+json');
      final res = await req.close();
      if (res.statusCode != 200) {
        throw 'تعذر الوصول للإصدارات (${res.statusCode})، تأكد أن المستودع عام';
      }
      final j = jsonDecode(await res.transform(utf8.decoder).join());
      final tag = int.tryParse((j['tag_name'] as String).replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      final assets = (j['assets'] as List).cast<Map>();
      final a = assets.firstWhere((e) => (e['name'] as String).endsWith('.apk'), orElse: () => {});
      if (tag <= cur || a.isEmpty) {
        close();
        snack('أنت على آخر إصدار');
        return;
      }
      msg.value = 'جاري تحميل الإصدار $tag ...';
      final dir = await ch.invokeMethod<String>('cacheDir');
      final f = File('$dir/update.apk');
      final dreq = await c.getUrl(Uri.parse(a['browser_download_url'] as String));
      dreq.headers.set('User-Agent', 'appspeed');
      final dres = await dreq.close();
      if (dres.statusCode != 200) throw 'فشل تحميل الملف (${dres.statusCode})';
      final total = dres.contentLength > 0 ? dres.contentLength : (a['size'] as int? ?? 0);
      final sink = f.openWrite();
      int got = 0;
      await for (final chunk in dres) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) prog.value = got / total;
      }
      await sink.close();
      close();
      final r = await ch.invokeMethod<String>('install', {'path': f.path});
      if (r == 'need_permission') {
        snack('اسمح بتثبيت التطبيقات من هذا المصدر ثم اضغط زر التحديث مرة أخرى');
      }
    } catch (e) {
      close();
      snack(e is SocketException || e is HandshakeException || e is TimeoutException
          ? 'لا يوجد اتصال بالإنترنت'
          : 'فشل التحديث: $e');
    } finally {
      c.close(force: true);
    }
  }

  Info info(int uid) {
    final a = apps[uid];
    if (a != null) return a;
    final n = uid == 1000
        ? 'نظام أندرويد'
        : uid == -4
            ? 'تطبيقات محذوفة'
            : uid == -5
                ? 'مشاركة الإنترنت (Hotspot)'
                : 'خدمات النظام ($uid)';
    return Info(n, null);
  }

  Widget stat(IconData i, String label, double v, Color col) => Column(children: [
        Icon(i, color: col),
        const SizedBox(height: 4),
        Text(spd(v), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        Text(label, style: const TextStyle(fontSize: 12)),
      ]);

  Widget body() {
    if (access == null || (loading && access == true)) {
      return const Center(child: CircularProgressIndicator());
    }
    if (access == false) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.speed, size: 72),
            const SizedBox(height: 16),
            const Text('لقياس سرعة كل تطبيق يحتاج البرنامج إذن "الوصول إلى بيانات الاستخدام". فعّله للتطبيق ثم ارجع.',
                textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => ch.invokeMethod('openSettings'), child: const Text('فتح الإعدادات')),
          ]),
        ),
      );
    }
    final list = usage.entries
        .where((e) => !onlyActive || e.value.down + e.value.up > 0 || e.value.tRx + e.value.tTx > 0)
        .toList()
      ..sort((a, b) {
        final x = (b.value.down + b.value.up).compareTo(a.value.down + a.value.up);
        return x != 0 ? x : (b.value.tRx + b.value.tTx).compareTo(a.value.tRx + a.value.tTx);
      });
    double d = 0, u = 0;
    for (final e in usage.values) {
      d += e.down;
      u += e.up;
    }
    return Column(children: [
      Card(
        margin: const EdgeInsets.all(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
            stat(Icons.arrow_downward, 'تنزيل', d, Colors.greenAccent),
            stat(Icons.arrow_upward, 'رفع', u, Colors.orangeAccent),
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          FilterChip(
            label: const Text('النشطة فقط'),
            selected: onlyActive,
            onSelected: (v) => setState(() => onlyActive = v),
          ),
          const Spacer(),
          Text('${list.length} تطبيق'),
        ]),
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(error!, style: const TextStyle(color: Colors.redAccent)),
        ),
      Expanded(
        child: list.isEmpty
            ? const Center(child: Text('لا يوجد استهلاك إنترنت حاليًا'))
            : ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final e = list[i];
                  final inf = info(e.key);
                  final us = e.value;
                  return ListTile(
                    leading: SizedBox(
                      width: 40,
                      height: 40,
                      child: inf.icon != null
                          ? Image.memory(inf.icon!, gaplessPlayback: true)
                          : CircleAvatar(
                              child: Text(inf.name.isEmpty ? '?' : String.fromCharCode(inf.name.runes.first))),
                    ),
                    title: Text(inf.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('الجلسة: ↓ ${sz(us.tRx)}  ↑ ${sz(us.tTx)}'),
                    trailing: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('↓ ${spd(us.down)}', style: const TextStyle(color: Colors.greenAccent)),
                        Text('↑ ${spd(us.up)}', style: const TextStyle(color: Colors.orangeAccent)),
                      ],
                    ),
                  );
                },
              ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('سرعة النت لكل تطبيق'),
          actions: [
            IconButton(
              tooltip: 'تحديث وتثبيت البرنامج',
              icon: const Icon(Icons.system_update),
              onPressed: checkUpdate,
            ),
          ],
        ),
        body: body(),
      );
}
