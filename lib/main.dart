import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hijri/hijri_calendar.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  HijriCalendar.setLocal('ar');
  runApp(const App());
}

// ---------- أدوات مساعدة ----------
Future<SharedPreferences> get _p => SharedPreferences.getInstance();
String ar(Object n) => n.toString().replaceAllMapped(
    RegExp(r'\d'), (m) => String.fromCharCode(0x0660 + int.parse(m[0]!)));
String msg(Object e) => e is String ? e : 'تعذّر التحميل، تحقق من اتصالك بالإنترنت';
String norm(String s) => s
    .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u06D6-\u06ED]'), '')
    .replaceAll('ٱ', 'ا')
    .replaceAll('سورة', '')
    .trim();

Future<dynamic> getJson(String url) async {
  final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
  if (r.statusCode != 200) throw 'تعذّر الاتصال بالخادم';
  return jsonDecode(utf8.decode(r.bodyBytes));
}

Future<List<double>> getLatLng() async {
  final p = await _p;
  try {
    if (!await Geolocator.isLocationServiceEnabled()) throw 'فعّل خدمة الموقع (GPS)';
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      throw 'صلاحية الموقع مرفوضة، فعّلها من إعدادات التطبيق';
    }
    final pos = await Geolocator.getLastKnownPosition() ??
        await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
                accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 20)));
    await p.setStringList('pos', ['${pos.latitude}', '${pos.longitude}']);
    return [pos.latitude, pos.longitude];
  } catch (e) {
    final c = p.getStringList('pos');
    if (c != null) return c.map(double.parse).toList();
    if (e is String) rethrow;
    throw 'تعذّر تحديد الموقع';
  }
}

class ErrorView extends StatelessWidget {
  final String m;
  final VoidCallback f;
  const ErrorView(this.m, this.f, {super.key});
  @override
  Widget build(BuildContext c) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline, size: 56),
            const SizedBox(height: 12),
            Text(m, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: f, child: const Text('إعادة المحاولة')),
          ]),
        ),
      );
}

// ---------- التطبيق ----------
class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'المسلم',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0B6E4F))),
        darkTheme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xFF0B6E4F), brightness: Brightness.dark)),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: const Home(),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int i = 0;
  static const titles = ['مواقيت الصلاة', 'القرآن الكريم', 'الأذكار', 'المسبحة', 'اتجاه القبلة'];
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(titles[i]), centerTitle: true),
        body: IndexedStack(index: i, children: [
          const PrayerPage(),
          const QuranPage(),
          const AzkarPage(),
          const TasbihPage(),
          i == 4 ? const QiblaPage() : const SizedBox.shrink(),
        ]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: i,
          onDestinationSelected: (v) => setState(() => i = v),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.access_time), label: 'الصلاة'),
            NavigationDestination(icon: Icon(Icons.menu_book), label: 'القرآن'),
            NavigationDestination(icon: Icon(Icons.auto_awesome), label: 'الأذكار'),
            NavigationDestination(icon: Icon(Icons.touch_app), label: 'المسبحة'),
            NavigationDestination(icon: Icon(Icons.explore), label: 'القبلة'),
          ],
        ),
      );
}

// ---------- مواقيت الصلاة ----------
class PrayerPage extends StatefulWidget {
  const PrayerPage({super.key});
  @override
  State<PrayerPage> createState() => _PrayerState();
}

class _PrayerState extends State<PrayerPage> {
  static const names = {
    'Fajr': 'الفجر', 'Sunrise': 'الشروق', 'Dhuhr': 'الظهر',
    'Asr': 'العصر', 'Maghrib': 'المغرب', 'Isha': 'العشاء'
  };
  Map<String, String>? t;
  String? err;
  bool loading = true;
  Timer? timer;
  DateTime now = DateTime.now();

  @override
  void initState() {
    super.initState();
    load();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => now = DateTime.now());
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    setState(() { loading = true; err = null; });
    final p = await _p;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    try {
      final ll = await getLatLng();
      final j = await getJson(
          'https://api.aladhan.com/v1/timings?latitude=${ll[0]}&longitude=${ll[1]}');
      final tm = j['data']['timings'] as Map;
      final m = {for (final k in names.keys) k: tm[k].toString().substring(0, 5)};
      await p.setString('prayer', jsonEncode({'d': today, 't': m}));
      t = m;
    } catch (e) {
      final c = p.getString('prayer');
      if (c != null && jsonDecode(c)['d'] == today) {
        t = Map<String, String>.from(jsonDecode(c)['t']);
      } else {
        err = msg(e);
      }
    }
    if (mounted) setState(() => loading = false);
  }

  DateTime at(String hm, [int add = 0]) {
    final s = hm.split(':');
    return DateTime(now.year, now.month, now.day + add, int.parse(s[0]), int.parse(s[1]));
  }

  String f12(String hm) {
    final s = hm.split(':');
    var h = int.parse(s[0]);
    final suf = h >= 12 ? 'م' : 'ص';
    h = h % 12;
    if (h == 0) h = 12;
    return '${ar(h)}:${ar(s[1])} $suf';
  }

  String cd(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return ar('${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}');
  }

  @override
  Widget build(BuildContext context) {
    if (loading && t == null) return const Center(child: CircularProgressIndicator());
    if (t == null) return ErrorView(err ?? 'خطأ', load);
    String nk = 'Fajr';
    DateTime nt = at(t!['Fajr']!, 1);
    for (final k in ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha']) {
      if (at(t![k]!).isAfter(now)) {
        nk = k;
        nt = at(t![k]!);
        break;
      }
    }
    final cs = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          color: cs.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(children: [
              Text(ar(HijriCalendar.now().toFormat('dd MMMM yyyy')),
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              Text('الصلاة القادمة: ${names[nk]}',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(cd(nt.difference(now)),
                  style: Theme.of(context)
                      .textTheme
                      .displaySmall
                      ?.copyWith(fontWeight: FontWeight.bold)),
            ]),
          ),
        ),
        const SizedBox(height: 8),
        for (final k in names.keys)
          Card(
            color: k == nk ? cs.secondaryContainer : null,
            child: ListTile(
              title: Text(names[k]!, style: const TextStyle(fontSize: 18)),
              trailing: Text(f12(t![k]!),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              leading: Icon(k == 'Sunrise' ? Icons.wb_sunny : Icons.mosque),
            ),
          ),
      ]),
    );
  }
}

// ---------- القرآن ----------
class QuranPage extends StatefulWidget {
  const QuranPage({super.key});
  @override
  State<QuranPage> createState() => _QuranState();
}

class _QuranState extends State<QuranPage> {
  List surahs = [];
  String q = '';
  String? err;
  bool loading = true;
  int? last;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() { loading = true; err = null; });
    final p = await _p;
    last = p.getInt('last_surah');
    try {
      final c = p.getString('surahs');
      if (c != null) {
        surahs = jsonDecode(c);
      } else {
        final j = await getJson('https://api.alquran.cloud/v1/surah');
        surahs = j['data'];
        await p.setString('surahs', jsonEncode(surahs));
      }
    } catch (e) {
      err = msg(e);
    }
    if (mounted) setState(() => loading = false);
  }

  void open(Map s) async {
    await Navigator.push(context,
        MaterialPageRoute(builder: (_) => SurahPage(s['number'], s['name'])));
    final p = await _p;
    if (mounted) setState(() => last = p.getInt('last_surah'));
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (err != null) return ErrorView(err!, load);
    final list = surahs
        .where((s) =>
            q.isEmpty ||
            norm(s['name']).contains(norm(q)) ||
            s['englishName'].toString().toLowerCase().contains(q.toLowerCase()) ||
            s['number'].toString() == q)
        .toList();
    final lastS = last == null ? null : surahs.cast<Map>().firstWhere((s) => s['number'] == last, orElse: () => {});
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: TextField(
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'ابحث عن سورة',
              border: OutlineInputBorder()),
          onChanged: (v) => setState(() => q = v),
        ),
      ),
      if (lastS != null && lastS.isNotEmpty && q.isEmpty)
        Card(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: ListTile(
            leading: const Icon(Icons.bookmark),
            title: const Text('متابعة القراءة'),
            subtitle: Text(lastS['name']),
            onTap: () => open(lastS),
          ),
        ),
      Expanded(
        child: ListView.builder(
          itemCount: list.length,
          itemBuilder: (c, i) {
            final s = list[i];
            return ListTile(
              leading: CircleAvatar(child: Text(ar(s['number']))),
              title: Text(s['name'], style: const TextStyle(fontSize: 20)),
              subtitle: Text(
                  '${s['revelationType'] == 'Meccan' ? 'مكية' : 'مدنية'} • ${ar(s['numberOfAyahs'])} آية'),
              onTap: () => open(s),
            );
          },
        ),
      ),
    ]);
  }
}

class SurahPage extends StatefulWidget {
  final int n;
  final String name;
  const SurahPage(this.n, this.name, {super.key});
  @override
  State<SurahPage> createState() => _SurahState();
}

class _SurahState extends State<SurahPage> {
  List ayahs = [];
  String? err;
  bool loading = true;
  double size = 26;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() { loading = true; err = null; });
    final p = await _p;
    size = p.getDouble('qsize') ?? 26;
    await p.setInt('last_surah', widget.n);
    try {
      final c = p.getString('sr_${widget.n}');
      if (c != null) {
        ayahs = jsonDecode(c);
      } else {
        final j = await getJson(
            'https://api.alquran.cloud/v1/surah/${widget.n}/quran-uthmani');
        ayahs = (j['data']['ayahs'] as List)
            .map((a) => {'t': a['text'], 'n': a['numberInSurah']})
            .toList();
        await p.setString('sr_${widget.n}', jsonEncode(ayahs));
      }
    } catch (e) {
      err = msg(e);
    }
    if (mounted) setState(() => loading = false);
  }

  void setSize(double v) async {
    setState(() => size = v.clamp(18, 44));
    (await _p).setDouble('qsize', size);
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Scaffold(
      appBar: AppBar(title: Text(widget.name), centerTitle: true, actions: [
        IconButton(icon: const Icon(Icons.text_decrease), onPressed: () => setSize(size - 2)),
        IconButton(icon: const Icon(Icons.text_increase), onPressed: () => setSize(size + 2)),
      ]),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : err != null
              ? ErrorView(err!, load)
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Text.rich(
                    TextSpan(children: [
                      for (final a in ayahs) ...[
                        TextSpan(text: '${a['t']} '),
                        TextSpan(
                            text: '﴿${ar(a['n'])}﴾ ',
                            style: TextStyle(color: color, fontWeight: FontWeight.bold)),
                      ]
                    ]),
                    textAlign: TextAlign.justify,
                    style: TextStyle(fontSize: size, height: 2.1),
                  ),
                ),
    );
  }
}

// ---------- الأذكار ----------
class Z {
  final String t;
  final int n;
  const Z(this.t, this.n);
}

const _kursi = Z('اللَّهُ لَا إِلَٰهَ إِلَّا هُوَ الْحَيُّ الْقَيُّومُ ۚ لَا تَأْخُذُهُ سِنَةٌ وَلَا نَوْمٌ ۚ لَهُ مَا فِي السَّمَاوَاتِ وَمَا فِي الْأَرْضِ ۗ مَن ذَا الَّذِي يَشْفَعُ عِندَهُ إِلَّا بِإِذْنِهِ ۚ يَعْلَمُ مَا بَيْنَ أَيْدِيهِمْ وَمَا خَلْفَهُمْ ۖ وَلَا يُحِيطُونَ بِشَيْءٍ مِّنْ عِلْمِهِ إِلَّا بِمَا شَاءَ ۚ وَسِعَ كُرْسِيُّهُ السَّمَاوَاتِ وَالْأَرْضَ ۖ وَلَا يَئُودُهُ حِفْظُهُمَا ۚ وَهُوَ الْعَلِيُّ الْعَظِيمُ', 1);
const _ikhlas = Z('قُلْ هُوَ اللَّهُ أَحَدٌ، اللَّهُ الصَّمَدُ، لَمْ يَلِدْ وَلَمْ يُولَدْ، وَلَمْ يَكُن لَّهُ كُفُوًا أَحَدٌ', 3);
const _falaq = Z('قُلْ أَعُوذُ بِرَبِّ الْفَلَقِ، مِن شَرِّ مَا خَلَقَ، وَمِن شَرِّ غَاسِقٍ إِذَا وَقَبَ، وَمِن شَرِّ النَّفَّاثَاتِ فِي الْعُقَدِ، وَمِن شَرِّ حَاسِدٍ إِذَا حَسَدَ', 3);
const _nas = Z('قُلْ أَعُوذُ بِرَبِّ النَّاسِ، مَلِكِ النَّاسِ، إِلَٰهِ النَّاسِ، مِن شَرِّ الْوَسْوَاسِ الْخَنَّاسِ، الَّذِي يُوَسْوِسُ فِي صُدُورِ النَّاسِ، مِنَ الْجِنَّةِ وَالنَّاسِ', 3);
const _istighfar = Z('اللَّهُمَّ أَنْتَ رَبِّي لَا إِلَٰهَ إِلَّا أَنْتَ، خَلَقْتَنِي وَأَنَا عَبْدُكَ، وَأَنَا عَلَىٰ عَهْدِكَ وَوَعْدِكَ مَا اسْتَطَعْتُ، أَعُوذُ بِكَ مِنْ شَرِّ مَا صَنَعْتُ، أَبُوءُ لَكَ بِنِعْمَتِكَ عَلَيَّ، وَأَبُوءُ بِذَنْبِي فَاغْفِرْ لِي، فَإِنَّهُ لَا يَغْفِرُ الذُّنُوبَ إِلَّا أَنْتَ', 1);
const _bism = Z('بِسْمِ اللَّهِ الَّذِي لَا يَضُرُّ مَعَ اسْمِهِ شَيْءٌ فِي الْأَرْضِ وَلَا فِي السَّمَاءِ وَهُوَ السَّمِيعُ الْعَلِيمُ', 3);
const _radi = Z('رَضِيتُ بِاللَّهِ رَبًّا، وَبِالْإِسْلَامِ دِينًا، وَبِمُحَمَّدٍ صلى الله عليه وسلم نَبِيًّا', 3);
const _subhan100 = Z('سُبْحَانَ اللَّهِ وَبِحَمْدِهِ', 100);
const _istighfar100 = Z('أَسْتَغْفِرُ اللَّهَ وَأَتُوبُ إِلَيْهِ', 100);
const _tahlil = Z('لَا إِلَٰهَ إِلَّا اللَّهُ وَحْدَهُ لَا شَرِيكَ لَهُ، لَهُ الْمُلْكُ وَلَهُ الْحَمْدُ وَهُوَ عَلَىٰ كُلِّ شَيْءٍ قَدِيرٌ', 1);

const morning = [
  _kursi, _ikhlas, _falaq, _nas,
  Z('أَصْبَحْنَا وَأَصْبَحَ الْمُلْكُ لِلَّهِ، وَالْحَمْدُ لِلَّهِ، لَا إِلَٰهَ إِلَّا اللَّهُ وَحْدَهُ لَا شَرِيكَ لَهُ، لَهُ الْمُلْكُ وَلَهُ الْحَمْدُ وَهُوَ عَلَىٰ كُلِّ شَيْءٍ قَدِيرٌ', 1),
  Z('اللَّهُمَّ بِكَ أَصْبَحْنَا، وَبِكَ أَمْسَيْنَا، وَبِكَ نَحْيَا، وَبِكَ نَمُوتُ، وَإِلَيْكَ النُّشُورُ', 1),
  _istighfar, _bism, _radi, _subhan100, _istighfar100,
];
const evening = [
  _kursi, _ikhlas, _falaq, _nas,
  Z('أَمْسَيْنَا وَأَمْسَى الْمُلْكُ لِلَّهِ، وَالْحَمْدُ لِلَّهِ، لَا إِلَٰهَ إِلَّا اللَّهُ وَحْدَهُ لَا شَرِيكَ لَهُ، لَهُ الْمُلْكُ وَلَهُ الْحَمْدُ وَهُوَ عَلَىٰ كُلِّ شَيْءٍ قَدِيرٌ', 1),
  Z('اللَّهُمَّ بِكَ أَمْسَيْنَا، وَبِكَ أَصْبَحْنَا، وَبِكَ نَحْيَا، وَبِكَ نَمُوتُ، وَإِلَيْكَ الْمَصِيرُ', 1),
  _istighfar, _bism, _radi, _subhan100, _istighfar100,
];
const afterPrayer = [
  Z('أَسْتَغْفِرُ اللَّهَ', 3),
  Z('اللَّهُمَّ أَنْتَ السَّلَامُ وَمِنْكَ السَّلَامُ، تَبَارَكْتَ يَا ذَا الْجَلَالِ وَالْإِكْرَامِ', 1),
  Z('سُبْحَانَ اللَّهِ', 33),
  Z('الْحَمْدُ لِلَّهِ', 33),
  Z('اللَّهُ أَكْبَرُ', 34),
  _tahlil, _kursi,
];

class AzkarPage extends StatelessWidget {
  const AzkarPage({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 3,
        child: Column(children: const [
          TabBar(tabs: [
            Tab(text: 'الصباح'), Tab(text: 'المساء'), Tab(text: 'بعد الصلاة'),
          ]),
          Expanded(
            child: TabBarView(children: [
              ZikrList(morning), ZikrList(evening), ZikrList(afterPrayer),
            ]),
          ),
        ]),
      );
}

class ZikrList extends StatefulWidget {
  final List<Z> items;
  const ZikrList(this.items, {super.key});
  @override
  State<ZikrList> createState() => _ZikrListState();
}

class _ZikrListState extends State<ZikrList> with AutomaticKeepAliveClientMixin {
  late List<int> left = widget.items.map((e) => e.n).toList();
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    return ListView(padding: const EdgeInsets.all(12), children: [
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: TextButton.icon(
          onPressed: () => setState(() => left = widget.items.map((e) => e.n).toList()),
          icon: const Icon(Icons.refresh),
          label: const Text('إعادة'),
        ),
      ),
      for (var i = 0; i < widget.items.length; i++)
        Card(
          color: left[i] == 0 ? cs.surfaceContainerHighest : null,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: left[i] == 0
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    setState(() => left[i]--);
                  },
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                Text(widget.items[i].t,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20, height: 1.9)),
                const SizedBox(height: 12),
                left[i] == 0
                    ? Icon(Icons.check_circle, color: cs.primary, size: 32)
                    : Chip(
                        label: Text('المتبقي: ${ar(left[i])}'),
                        backgroundColor: cs.primaryContainer),
              ]),
            ),
          ),
        ),
    ]);
  }
}

// ---------- المسبحة ----------
class TasbihPage extends StatefulWidget {
  const TasbihPage({super.key});
  @override
  State<TasbihPage> createState() => _TasbihState();
}

class _TasbihState extends State<TasbihPage> {
  static const adhkar = [
    'سُبْحَانَ اللَّهِ', 'الْحَمْدُ لِلَّهِ', 'اللَّهُ أَكْبَرُ', 'لَا إِلَٰهَ إِلَّا اللَّهُ',
    'أَسْتَغْفِرُ اللَّهَ', 'اللَّهُمَّ صَلِّ وَسَلِّمْ عَلَىٰ نَبِيِّنَا مُحَمَّدٍ',
  ];
  int count = 0, total = 0, rounds = 0, di = 0, target = 33;

  @override
  void initState() {
    super.initState();
    _p.then((p) => setState(() {
          count = p.getInt('t_count') ?? 0;
          total = p.getInt('t_total') ?? 0;
          rounds = p.getInt('t_rounds') ?? 0;
          di = p.getInt('t_di') ?? 0;
          target = p.getInt('t_target') ?? 33;
        }));
  }

  Future<void> save() async {
    final p = await _p;
    await p.setInt('t_count', count);
    await p.setInt('t_total', total);
    await p.setInt('t_rounds', rounds);
    await p.setInt('t_di', di);
    await p.setInt('t_target', target);
  }

  void tap() {
    setState(() {
      count++;
      total++;
      if (target > 0 && count >= target) {
        HapticFeedback.heavyImpact();
        count = 0;
        rounds++;
      } else {
        HapticFeedback.lightImpact();
      }
    });
    save();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(children: [
        DropdownButtonFormField<int>(
          value: di,
          decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'الذكر'),
          items: [for (var i = 0; i < adhkar.length; i++) DropdownMenuItem(value: i, child: Text(adhkar[i]))],
          onChanged: (v) {
            setState(() { di = v!; count = 0; });
            save();
          },
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: [
          for (final v in [33, 100, 0])
            ChoiceChip(
              label: Text(v == 0 ? 'مفتوح' : ar(v)),
              selected: target == v,
              onSelected: (_) {
                setState(() { target = v; count = 0; });
                save();
              },
            ),
        ]),
        Expanded(
          child: Center(
            child: GestureDetector(
              onTap: tap,
              child: Container(
                width: 240,
                height: 240,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: cs.primaryContainer,
                  border: Border.all(color: cs.primary, width: 6),
                ),
                alignment: Alignment.center,
                child: Text(ar(count),
                    style: TextStyle(fontSize: 80, fontWeight: FontWeight.bold, color: cs.onPrimaryContainer)),
              ),
            ),
          ),
        ),
        Text('الجولات: ${ar(rounds)}   •   الإجمالي: ${ar(total)}',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () {
            setState(() { count = 0; total = 0; rounds = 0; });
            save();
          },
          icon: const Icon(Icons.refresh),
          label: const Text('تصفير'),
        ),
      ]),
    );
  }
}

// ---------- القبلة ----------
class QiblaPage extends StatefulWidget {
  const QiblaPage({super.key});
  @override
  State<QiblaPage> createState() => _QiblaState();
}

class _QiblaState extends State<QiblaPage> {
  double? bearing;
  String? err;

  @override
  void initState() {
    super.initState();
    load();
  }

  void load() {
    setState(() { err = null; bearing = null; });
    getLatLng().then((ll) {
      const kLat = 21.4225, kLng = 39.8262;
      double r(double d) => d * math.pi / 180;
      final dl = r(kLng - ll[1]);
      final y = math.sin(dl) * math.cos(r(kLat));
      final x = math.cos(r(ll[0])) * math.sin(r(kLat)) -
          math.sin(r(ll[0])) * math.cos(r(kLat)) * math.cos(dl);
      final b = (math.atan2(y, x) * 180 / math.pi + 360) % 360;
      if (mounted) setState(() => bearing = b);
    }).catchError((e) {
      if (mounted) setState(() => err = msg(e));
    });
  }

  @override
  Widget build(BuildContext context) {
    if (err != null) return ErrorView(err!, load);
    if (bearing == null) return const Center(child: CircularProgressIndicator());
    final stream = FlutterCompass.events;
    if (stream == null) {
      return const Center(child: Text('جهازك لا يحتوي على حساس بوصلة'));
    }
    final cs = Theme.of(context).colorScheme;
    return StreamBuilder<CompassEvent>(
      stream: stream,
      builder: (c, s) {
        final h = s.data?.heading;
        if (h == null) return const Center(child: Text('جارٍ قراءة البوصلة...'));
        final diff = ((bearing! - h + 540) % 360) - 180;
        final ok = diff.abs() < 3;
        return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 280,
              height: 280,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ok ? cs.primaryContainer : cs.surfaceContainerHighest,
                border: Border.all(color: ok ? cs.primary : cs.outline, width: 4),
              ),
              child: Transform.rotate(
                angle: diff * math.pi / 180,
                child: Icon(Icons.navigation, size: 200, color: ok ? cs.primary : cs.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 24),
            Text(ok ? 'أنت باتجاه القبلة ✓' : 'أدر الهاتف حتى يتجه السهم للأعلى',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text('زاوية القبلة: ${ar(bearing!.round())}°'),
            const SizedBox(height: 8),
            const Text('ضع الهاتف أفقيًا وابتعد عن المعادن', style: TextStyle(fontSize: 12)),
          ]),
        );
      },
    );
  }
}
