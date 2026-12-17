// Multimedya (araç ekranı) Wi-Fi okuyucu: ws://IP:22539 navigasyon durumu.
// Salt-okunur: bağlanır, hydrateStore'u okur, GPS/hız/enerji çıkarır.
// GPS'ten mesafe (haversine) ve hız hesaplar, GPX noktalarını biriktirir.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web_socket_channel/status.dart' as ws_status;

const int kMmPort = 22539;

/// Hotspot/Wi-Fi ağını tarayıp 22539 portu açık aracı bulur.
/// Dönüş: aracın IP'si ya da null. onIlerleme ilerleme metni verir.
Future<String?> aracIpBul({
  int port = kMmPort,
  void Function(String)? onIlerleme,
}) async {
  // kendi yerel IPv4 adreslerimizden /24 alt ağları çıkar
  final subnetler = <String>{};
  final kendiAdresler = <String>{};
  try {
    for (final ni in await NetworkInterface.list(
        type: InternetAddressType.IPv4, includeLoopback: false)) {
      for (final a in ni.addresses) {
        final ip = a.address;
        if (ip.startsWith("192.168.") ||
            ip.startsWith("10.") ||
            ip.startsWith("172.")) {
          final p = ip.split(".");
          subnetler.add("${p[0]}.${p[1]}.${p[2]}");
          kendiAdresler.add(ip);
        }
      }
    }
  } catch (_) {}
  for (final sub in subnetler) {
    onIlerleme?.call("Taranıyor: $sub.x");
    final bulunan = await _taraSubnet(sub, port, kendiAdresler);
    if (bulunan != null) return bulunan;
  }
  return null;
}

Future<String?> _taraSubnet(
    String sub, int port, Set<String> haric) async {
  final tamam = Completer<String?>();
  var kalan = 254;
  void bitir() {
    kalan--;
    if (kalan <= 0 && !tamam.isCompleted) tamam.complete(null);
  }

  for (var i = 1; i <= 254; i++) {
    final ip = "$sub.$i";
    if (haric.contains(ip)) {
      bitir();
      continue;
    }
    Socket.connect(ip, port, timeout: const Duration(milliseconds: 500))
        .then((s) {
      s.destroy();
      if (!tamam.isCompleted) tamam.complete(ip);
    }).catchError((_) {}).whenComplete(bitir);
  }
  return tamam.future;
}

double haversineM(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  final p1 = lat1 * math.pi / 180, p2 = lat2 * math.pi / 180;
  final dp = (lat2 - lat1) * math.pi / 180;
  final dl = (lon2 - lon1) * math.pi / 180;
  final a = math.sin(dp / 2) * math.sin(dp / 2) +
      math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
  return 2 * r * math.asin(math.min(1.0, math.sqrt(a)));
}

class GpsNokta {
  final double lat, lon;
  final DateTime t;
  GpsNokta(this.lat, this.lon, this.t);
}

typedef MmVeriCb = void Function(Map<String, double> veri, GpsNokta? yeniNokta);
typedef MmDurumCb = void Function(String mesaj, {bool hata});

class MmService {
  bool _calisiyor = false;
  WebSocketChannel? _ch;
  GpsNokta? _sonNokta;
  double _toplamM = 0;
  Timer? _dongu;

  bool get bagli => _calisiyor;

  void baglan(String ip, MmVeriCb onVeri, MmDurumCb onDurum) {
    _calisiyor = true;
    _sonNokta = null;
    _toplamM = 0;
    var ilk = true;

    void birTur() {
      if (!_calisiyor) return;
      Map<String, double>? son;
      WebSocketChannel ch;
      try {
        ch = WebSocketChannel.connect(Uri.parse("ws://$ip:$kMmPort"));
      } catch (e) {
        onDurum("Multimedya yok ($ip): $e", hata: true);
        return;
      }
      _ch = ch;
      final sub = ch.stream.listen((msg) {
        final mm = _coz(msg);
        if (mm != null) son = mm;
      }, onError: (_) {}, cancelOnError: false);

      // ~1.4 sn oku, sonra kapat ve işle (taze durum için yeniden bağlan)
      Timer(const Duration(milliseconds: 1400), () async {
        await sub.cancel();
        try {
          await ch.sink.close(ws_status.normalClosure);
        } catch (_) {}
        if (son != null) {
          final s = son!;
          final simdi = DateTime.now();
          GpsNokta? yeni;
          if (s.containsKey("mm_lat") && s.containsKey("mm_lon")) {
            final lat = s["mm_lat"]!, lon = s["mm_lon"]!;
            final hareket = _sonNokta == null ||
                haversineM(_sonNokta!.lat, _sonNokta!.lon, lat, lon) >= 3.0;
            if (hareket) {
              if (_sonNokta != null) {
                final dm = haversineM(_sonNokta!.lat, _sonNokta!.lon, lat, lon);
                final dt = math.max(
                    0.1, simdi.difference(_sonNokta!.t).inMilliseconds / 1000.0);
                _toplamM += dm;
                s["mm_hiz_gps"] = (dm / dt) * 3.6;
              }
              yeni = GpsNokta(lat, lon, simdi);
              _sonNokta = yeni;
            } else {
              s["mm_hiz_gps"] = 0.0;
            }
          }
          s["mm_mesafe"] = _toplamM / 1000.0;
          onVeri(s, yeni);
          if (ilk) {
            onDurum("Multimedya bağlı ($ip)");
            ilk = false;
          }
        }
      });
    }

    birTur();
    _dongu = Timer.periodic(const Duration(milliseconds: 2200), (_) {
      if (_calisiyor) birTur();
    });
  }

  Map<String, double>? _coz(dynamic msg) {
    try {
      final j = jsonDecode(msg is String ? msg : utf8.decode(msg));
      final st = j["payload"]?["state"];
      if (st is! Map) return null;
      final out = <String, double>{};
      final pos = st["positioning"];
      if (pos is Map) {
        final cp = pos["currentPosition"];
        if (cp is Map) {
          if (cp["latitude"] is num) out["mm_lat"] = (cp["latitude"] as num).toDouble();
          if (cp["longitude"] is num) out["mm_lon"] = (cp["longitude"] as num).toDouble();
          if (cp["heading"] is num) out["mm_yon"] = (cp["heading"] as num).toDouble();
        }
        final si = pos["speedInfo"];
        if (si is Map && si["speedActual"] is num) {
          out["mm_hiz"] = (si["speedActual"] as num).toDouble();
        }
      }
      final en = st["energy"];
      if (en is Map) {
        if (en["remainingEnergyKWh"] is num) {
          out["mm_enerji"] = (en["remainingEnergyKWh"] as num).toDouble();
        }
        if (en["maxEnergyKWh"] is num) {
          out["mm_enerji_max"] = (en["maxEnergyKWh"] as num).toDouble();
        }
      }
      return out.isEmpty ? null : out;
    } catch (_) {
      return null;
    }
  }

  Future<void> kapat() async {
    _calisiyor = false;
    _dongu?.cancel();
    try {
      await _ch?.sink.close(ws_status.normalClosure);
    } catch (_) {}
  }
}
