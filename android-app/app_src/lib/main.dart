import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'obd_service.dart';
import 'mm_service.dart';
import 'gpx_logger.dart';
import 'tarayici.dart';

void main() => runApp(const T03App());

const _acik = Color(0xFF3DDC97); // vurgu (yeşil)
const _mavi = Color(0xFF4D9DE0);
const _kart = Color(0xFF1A1F27); // kart zemini

class T03App extends StatelessWidget {
  const T03App({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Leapmotor T03 İzleme',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _acik,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0E1116),
      ),
      home: const AnaSayfa(),
    );
  }
}

class AnaSayfa extends StatefulWidget {
  const AnaSayfa({super.key});
  @override
  State<AnaSayfa> createState() => _AnaSayfaState();
}

class _AnaSayfaState extends State<AnaSayfa> with SingleTickerProviderStateMixin {
  final _obd = ObdService();
  final _mm = MmService();
  final _gpx = GpxLogger();
  final Map<String, double> _deger = {};
  late final TabController _tab;

  String _mac = "66:1E:11:0E:C0:85";
  String _ip = "oto";
  double _packKwh = 41.3;

  String _durum = "Hazır";
  bool _obdBagli = false;
  bool _mmBagli = false;

  DateTime? _sonGucT;
  double _tripKwh = 0;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 4, vsync: this);
    _ayarYukle();
    _izinIste();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<void> _ayarYukle() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _mac = p.getString("mac") ?? _mac;
      _ip = p.getString("ip") ?? _ip;
      _packKwh = p.getDouble("pack") ?? _packKwh;
    });
  }

  Future<void> _ayarKaydet() async {
    final p = await SharedPreferences.getInstance();
    await p.setString("mac", _mac);
    await p.setString("ip", _ip);
    await p.setDouble("pack", _packKwh);
  }

  Future<void> _izinIste() async {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();
  }

  double? v(String k) => _deger[k];

  void _obdVeri(Map<String, double> veri) {
    if (veri.containsKey("guc_kw")) {
      final simdi = DateTime.now();
      if (_sonGucT != null) {
        final dtH = simdi.difference(_sonGucT!).inMilliseconds / 3600000.0;
        final g = veri["guc_kw"]!;
        if (g > 0) _tripKwh += g * dtH;
      }
      _sonGucT = simdi;
    }
    _goster(veri);
  }

  void _mmVeri(Map<String, double> veri, GpsNokta? yeni) {
    if (yeni != null) _gpx.ekle(yeni);
    _goster(veri);
  }

  void _goster(Map<String, double> veri) {
    _deger.addAll(veri);
    final dist = _deger["mm_mesafe"] ?? 0;
    if (dist > 0.1 && _tripKwh > 0.01) {
      final tuketim = _tripKwh / dist * 100;
      _deger["tuketim"] = tuketim;
      final soc = _deger["soc_01F0"] ?? _deger["soc_gosterge"];
      if (soc != null && tuketim > 0.1) {
        _deger["menzil"] = (soc / 100 * _packKwh) / tuketim * 100;
      }
    }
    _deger["trip_kwh"] = _tripKwh;
    if (mounted) setState(() {});
  }

  void _durumGoster(String m, {bool hata = false}) {
    if (mounted) setState(() => _durum = (hata ? "⚠ " : "") + m);
  }

  Future<void> _obdTikla() async {
    if (_obdBagli) {
      await _obd.kapat();
      setState(() => _obdBagli = false);
    } else {
      await _ayarKaydet();
      setState(() => _obdBagli = true);
      _obd.baglan(_mac, _obdVeri, _durumGoster);
    }
  }

  Future<void> _mmTikla() async {
    if (_mmBagli) {
      await _mm.kapat();
      setState(() => _mmBagli = false);
      return;
    }
    await _ayarKaydet();
    var hedef = _ip.trim();
    if (hedef.isEmpty || hedef.toLowerCase() == "oto") {
      setState(() => _durum = "Araç aranıyor…");
      final bulunan = await aracIpBul(onIlerleme: (m) {
        if (mounted) setState(() => _durum = m);
      });
      if (bulunan == null) {
        setState(() => _durum = "Araç bulunamadı (hotspot'a bağlı mı?)");
        return;
      }
      hedef = bulunan;
    }
    await _gpx.baslat();
    setState(() => _mmBagli = true);
    _mm.baglan(hedef, _mmVeri, _durumGoster);
  }

  @override
  Widget build(BuildContext context) {
    final sarjMi = (v("akim_a") ?? 0) < -0.3;
    return Scaffold(
      appBar: AppBar(
        title: const Text("Leapmotor T03"),
        backgroundColor: const Color(0xFF0E1116),
        actions: [
          IconButton(
            icon: const Icon(Icons.radar),
            tooltip: "DID Tarayıcı",
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => TarayiciPage(_obd))),
          ),
          IconButton(icon: const Icon(Icons.settings), onPressed: _ayarDialog),
        ],
        bottom: TabBar(
          controller: _tab,
          indicatorColor: _acik,
          labelColor: _acik,
          tabs: const [
            Tab(text: "Özet", icon: Icon(Icons.speed, size: 20)),
            Tab(text: "Pil", icon: Icon(Icons.battery_charging_full, size: 20)),
            Tab(text: "Şarj", icon: Icon(Icons.ev_station, size: 20)),
            Tab(text: "GPS", icon: Icon(Icons.map, size: 20)),
          ],
        ),
      ),
      body: Column(
        children: [
          _baglantiCubugu(sarjMi),
          Expanded(
            child: TabBarView(
              controller: _tab,
              children: [
                _ozetTab(sarjMi),
                _pilTab(),
                _sarjTab(sarjMi),
                _gpsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _baglantiCubugu(bool sarjMi) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _baglanButon(
                  _obdBagli, "OBD", Icons.bluetooth, _obdTikla),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _baglanButon(
                  _mmBagli, "Wi-Fi", Icons.wifi, _mmTikla),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (sarjMi)
                Container(
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                      color: _acik.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(8)),
                  child: const Text("● ŞARJ",
                      style: TextStyle(color: _acik, fontSize: 11, fontWeight: FontWeight.bold)),
                ),
              Expanded(
                child: Text(_durum,
                    style: const TextStyle(fontSize: 12, color: Colors.white54),
                    overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _baglanButon(bool bagli, String ad, IconData ikon, VoidCallback tikla) {
    return FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: bagli ? _acik : const Color(0xFF2A303B),
        foregroundColor: bagli ? Colors.black : Colors.white,
        padding: const EdgeInsets.symmetric(vertical: 12),
      ),
      icon: Icon(bagli ? Icons.stop : ikon, size: 18),
      label: Text(bagli ? "$ad Durdur" : "$ad Bağlan"),
      onPressed: tikla,
    );
  }

  // --- ÖZET ---
  Widget _ozetTab(bool sarjMi) {
    final soc = v("soc_01F0");
    final menzil = v("menzil");
    final guc = v("guc_kw");
    final hiz = v("mm_hiz_gps");
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _socKart(soc, sarjMi),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _miniKart("Menzil", menzil, "km", "0", Icons.route)),
            const SizedBox(width: 12),
            Expanded(child: _miniKart("Güç", guc, "kW", "1", Icons.bolt)),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _miniKart("Hız (GPS)", hiz, "km/h", "0", Icons.speed)),
            const SizedBox(width: 12),
            Expanded(child: _miniKart("Tüketim", v("tuketim"), "kWh/100", "1", Icons.eco)),
          ],
        ),
        const SizedBox(height: 12),
        _miniKart("Kilometre", v("km"), "km", "0", Icons.straighten),
      ],
    );
  }

  Widget _socKart(double? soc, bool sarjMi) {
    final oran = (soc ?? 0) / 100;
    return Card(
      color: _kart,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text("Batarya (SOC)",
                    style: TextStyle(color: Colors.white60, fontSize: 14)),
                Text(sarjMi ? "⚡ şarj oluyor" : "",
                    style: const TextStyle(color: _acik, fontSize: 13)),
              ],
            ),
            const SizedBox(height: 8),
            Text(soc == null ? "—" : "${soc.toStringAsFixed(1)}%",
                style: TextStyle(
                    fontSize: 52,
                    fontWeight: FontWeight.bold,
                    color: sarjMi ? _acik : Colors.white)),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: oran.clamp(0, 1),
                minHeight: 12,
                backgroundColor: const Color(0xFF2A303B),
                valueColor: AlwaysStoppedAnimation(sarjMi ? _acik : _mavi),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              "Ham BMS: ${_f(v('soc_01EF'), '1')}%   ·   SOH: ${_f(v('x_01F2'), '0')}%",
              style: const TextStyle(color: Colors.white38, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniKart(String ad, double? deger, String birim, String ond, IconData ikon) {
    return Card(
      color: _kart,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(ikon, size: 16, color: Colors.white38),
              const SizedBox(width: 6),
              Text(ad, style: const TextStyle(color: Colors.white54, fontSize: 12)),
            ]),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(_f(deger, ond),
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                const SizedBox(width: 4),
                Text(birim, style: const TextStyle(color: Colors.white38, fontSize: 12)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // --- PİL ---
  Widget _pilTab() {
    return _satirListe([
      ["Pil voltajı", "pil_v", "V", "3"],
      ["Akım (şarjda -)", "akim_a", "A", "3"],
      ["Pil gücü", "guc_kw", "kW", "3"],
      ["SOC (ekran)", "soc_01F0", "%", "1"],
      ["Ham BMS SOC", "soc_01EF", "%", "1"],
      ["Pil sağlığı (SOH)", "x_01F2", "%", "0"],
      ["Hücre min", "h_min_mv", "mV", "0"],
      ["Hücre max", "h_max_mv", "mV", "0"],
      ["Hücre farkı", "h_fark_mv", "mV", "0"],
      ["Sıcaklık min", "t_min", "°C", "0"],
      ["Sıcaklık max", "t_max", "°C", "0"],
      ["SOC 01F1", "soc_gosterge", "%", "1"],
      ["SOC 01EE", "soc_01EE", "%", "1"],
    ]);
  }

  // --- ŞARJ ---
  Widget _sarjTab(bool sarjMi) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          color: _kart,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(children: [
              Text(sarjMi ? "⚡ Şarj oluyor" : "Şarj yok",
                  style: TextStyle(
                      fontSize: 18,
                      color: sarjMi ? _acik : Colors.white54,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              Text("${_f(v('ac_kw'), '2')} kW",
                  style: const TextStyle(fontSize: 40, fontWeight: FontWeight.bold)),
              const Text("şebeke gücü", style: TextStyle(color: Colors.white38)),
            ]),
          ),
        ),
        const SizedBox(height: 4),
        _satirListe([
          ["Şebeke voltajı", "ac_v", "V", "0"],
          ["Şebeke akımı", "ac_a", "A", "1"],
          ["Şebeke gücü", "ac_kw", "kW", "2"],
          ["Pil gücü", "guc_kw", "kW", "2"],
          ["Şarj kaybı", "kayip_kw", "kW", "2"],
          ["SOC (ekran)", "soc_01F0", "%", "1"],
        ]),
      ],
    );
  }

  // --- GPS ---
  Widget _gpsTab() {
    return Column(
      children: [
        Expanded(
          child: _satirListe([
            ["GPS hızı", "mm_hiz_gps", "km/h", "1"],
            ["MM hız (ham)", "mm_hiz", "", "2"],
            ["GPS mesafe", "mm_mesafe", "km", "3"],
            ["Enlem", "mm_lat", "", "6"],
            ["Boylam", "mm_lon", "", "6"],
            ["Yön", "mm_yon", "°", "1"],
            ["MM kalan enerji", "mm_enerji", "kWh", "1"],
          ]),
        ),
        Padding(
          padding: const EdgeInsets.all(10),
          child: Text("GPX iz noktası: ${_gpx.adet}",
              style: const TextStyle(color: Colors.white38, fontSize: 12)),
        ),
      ],
    );
  }

  Widget _satirListe(List<List<String>> alanlar) {
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: alanlar.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final a = alanlar[i];
        return Card(
          color: _kart,
          child: ListTile(
            dense: true,
            title: Text(a[0], style: const TextStyle(fontSize: 14)),
            trailing: Text(
              "${_f(v(a[1]), a[3])} ${a[2]}",
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
        );
      },
    );
  }

  String _f(double? x, String ond) =>
      x == null ? "—" : x.toStringAsFixed(int.parse(ond));

  Future<void> _ayarDialog() async {
    final macC = TextEditingController(text: _mac);
    final ipC = TextEditingController(text: _ip);
    final packC = TextEditingController(text: _packKwh.toString());
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Ayarlar"),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: macC,
              decoration: const InputDecoration(labelText: "OBD adaptör MAC")),
          TextField(
              controller: ipC,
              decoration: const InputDecoration(
                  labelText: "Multimedya IP ('oto' = otomatik bul)")),
          TextField(
              controller: packC,
              keyboardType: TextInputType.number,
              decoration:
                  const InputDecoration(labelText: "Batarya kapasitesi (kWh)")),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("İptal")),
          FilledButton(
            onPressed: () {
              setState(() {
                _mac = macC.text.trim();
                _ip = ipC.text.trim();
                _packKwh = double.tryParse(packC.text.trim()) ?? _packKwh;
              });
              _ayarKaydet();
              Navigator.pop(ctx);
            },
            child: const Text("Kaydet"),
          ),
        ],
      ),
    );
  }
}
