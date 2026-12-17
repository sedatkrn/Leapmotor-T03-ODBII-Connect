import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'obd_service.dart';
import 'mm_service.dart';
import 'gpx_logger.dart';

void main() => runApp(const T03App());

class T03App extends StatelessWidget {
  const T03App({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Leapmotor T03 İzleme',
      theme: ThemeData.dark(useMaterial3: true),
      home: const AnaSayfa(),
    );
  }
}

/// (anahtar, etiket, birim, ondalık)
const List<List<String>> kAlanlar = [
  ["pil_v", "Pil voltajı", "V", "3"],
  ["akim_a", "Akım (şarjda -)", "A", "3"],
  ["guc_kw", "Pil gücü (şarjda -)", "kW", "3"],
  ["soc_gosterge", "SOC (gösterge)", "%", "1"],
  ["soc_01EF", "SOC 01EF", "%", "1"],
  ["h_min_mv", "Hücre min", "mV", "0"],
  ["h_max_mv", "Hücre max", "mV", "0"],
  ["h_fark_mv", "Hücre farkı", "mV", "0"],
  ["t_min", "Sıcaklık min", "°C", "0"],
  ["t_max", "Sıcaklık max", "°C", "0"],
  ["ac_v", "Şebeke V (şarj)", "V", "0"],
  ["ac_kw", "Şebeke gücü", "kW", "3"],
  ["km", "Kilometre", "km", "0"],
  // menzil/tüketim
  ["tuketim", "Tüketim", "kWh/100km", "1"],
  ["menzil", "Tahmini menzil", "km", "0"],
  ["trip_kwh", "Sürüş enerjisi", "kWh", "2"],
  // multimedya
  ["mm_hiz", "MM hız (ham)", "", "2"],
  ["mm_hiz_gps", "GPS hızı", "km/h", "1"],
  ["mm_mesafe", "GPS mesafe", "km", "3"],
  ["mm_lat", "GPS enlem", "", "6"],
  ["mm_lon", "GPS boylam", "", "6"],
  ["mm_yon", "GPS yön", "°", "1"],
  ["mm_enerji", "MM kalan enerji", "kWh", "1"],
];

class AnaSayfa extends StatefulWidget {
  const AnaSayfa({super.key});
  @override
  State<AnaSayfa> createState() => _AnaSayfaState();
}

class _AnaSayfaState extends State<AnaSayfa> {
  final _obd = ObdService();
  final _mm = MmService();
  final _gpx = GpxLogger();
  final Map<String, double> _deger = {};

  String _mac = "66:1E:11:0E:C0:85";
  String _ip = "oto"; // "oto" ya da boş = hotspot/Wi-Fi ağını tarayıp bul
  double _packKwh = 41.3; // batarya kapasitesi (trime göre: 31.9 / 41.3)

  String _durum = "Hazır";
  bool _obdBagli = false;
  bool _mmBagli = false;

  // tüketim/menzil için
  DateTime? _sonGucT;
  double _tripKwh = 0;

  @override
  void initState() {
    super.initState();
    _ayarYukle();
    _izinIste();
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

  void _obdVeri(Map<String, double> v) {
    // sürüş enerjisi: deşarj gücünü (kW) zamana göre integre et
    if (v.containsKey("guc_kw")) {
      final simdi = DateTime.now();
      if (_sonGucT != null) {
        final dtH = simdi.difference(_sonGucT!).inMilliseconds / 3600000.0;
        final g = v["guc_kw"]!;
        if (g > 0) _tripKwh += g * dtH; // sadece deşarj
      }
      _sonGucT = simdi;
    }
    _birlestirVeGoster(v);
  }

  void _mmVeri(Map<String, double> v, GpsNokta? yeni) {
    if (yeni != null) _gpx.ekle(yeni);
    _birlestirVeGoster(v);
  }

  void _birlestirVeGoster(Map<String, double> v) {
    _deger.addAll(v);
    // tüketim ve menzil hesabı
    final dist = _deger["mm_mesafe"] ?? 0;
    if (dist > 0.1 && _tripKwh > 0.01) {
      final tuketim = _tripKwh / dist * 100; // kWh/100km
      _deger["tuketim"] = tuketim;
      final soc = _deger["soc_gosterge"] ?? _deger["soc_01EF"];
      if (soc != null && tuketim > 0.1) {
        final kalanKwh = soc / 100 * _packKwh;
        _deger["menzil"] = kalanKwh / tuketim * 100;
      }
    }
    _deger["trip_kwh"] = _tripKwh;
    if (mounted) setState(() {});
  }

  void _durumGoster(String m, {bool hata = false}) {
    if (mounted) setState(() => _durum = (hata ? "HATA: " : "") + m);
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
      setState(() => _durum = "Araç aranıyor (hotspot/Wi-Fi taranıyor)…");
      final bulunan = await aracIpBul(
          onIlerleme: (m) {
        if (mounted) setState(() => _durum = m);
      });
      if (bulunan == null) {
        setState(() => _durum =
            "Araç bulunamadı. Araç ekranı hotspot'a bağlı mı? (Ayarlar'dan IP de girebilirsin)");
        return;
      }
      hedef = bulunan;
      setState(() => _durum = "Araç bulundu: $hedef");
    }
    await _gpx.baslat();
    setState(() => _mmBagli = true);
    _mm.baglan(hedef, _mmVeri, _durumGoster);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Leapmotor T03 İzleme"),
        actions: [
          IconButton(icon: const Icon(Icons.settings), onPressed: _ayarDialog),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: Icon(_obdBagli ? Icons.stop : Icons.bluetooth),
                    label: Text(_obdBagli ? "OBD Durdur" : "OBD Bağlan"),
                    onPressed: _obdTikla,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    icon: Icon(_mmBagli ? Icons.stop : Icons.wifi),
                    label: Text(_mmBagli ? "Wi-Fi Durdur" : "Wi-Fi Bağlan"),
                    onPressed: _mmTikla,
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            color: Colors.black26,
            child: Text(_durum, style: const TextStyle(fontSize: 12)),
          ),
          Expanded(
            child: ListView.separated(
              itemCount: kAlanlar.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final a = kAlanlar[i];
                final v = _deger[a[0]];
                final metin = v == null
                    ? "–"
                    : "${v.toStringAsFixed(int.parse(a[3]))} ${a[2]}";
                return ListTile(
                  dense: true,
                  title: Text(a[1]),
                  trailing: Text(metin,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 16)),
                );
              },
            ),
          ),
          if (_gpx.adet > 0)
            Padding(
              padding: const EdgeInsets.all(6),
              child: Text("GPX nokta: ${_gpx.adet}",
                  style: const TextStyle(fontSize: 11, color: Colors.grey)),
            ),
        ],
      ),
    );
  }

  Future<void> _ayarDialog() async {
    final macC = TextEditingController(text: _mac);
    final ipC = TextEditingController(text: _ip);
    final packC = TextEditingController(text: _packKwh.toString());
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Ayarlar"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("İptal"),
          ),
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
