// OBD2 (ELM327 BLE) salt-okunur okuyucu.
// Python t03_izleme.py mantığının Dart karşılığı: AT init + UDS 0x22 DID,
// ISO-TP birleştirme, BMU/CDU çözme. Hiçbir yazma/komut aracı değiştirmez.
import 'dart:async';
import 'dart:convert';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// Bir DID tanımı: id, anahtar, bayt sayısı, çözücü fonksiyon.
class _Did {
  final String id;
  final String key;
  final int n;
  final double Function(List<int>) fn;
  const _Did(this.id, this.key, this.n, this.fn);
}

int _u(List<int> b) {
  var v = 0;
  for (var i = b.length - 1; i >= 0; i--) {
    v = (v << 8) | (b[i] & 0xff);
  }
  return v;
}

int _s(List<int> b) {
  final v = _u(b);
  final bits = b.length * 8;
  final limit = 1 << (bits - 1);
  return v >= limit ? v - (1 << bits) : v;
}

final List<_Did> kBmu = [
  _Did("01A0", "pil_v", 4, (b) => _u(b) / 1000),
  _Did("01B2", "akim_a", 4, (b) => _s(b) / 1000),
  _Did("01A1", "h_min_mv", 2, (b) => _u(b).toDouble()),
  _Did("01A2", "h_max_mv", 2, (b) => _u(b).toDouble()),
  _Did("0200", "h_ort_mv", 2, (b) => _u(b).toDouble()),
  _Did("01A5", "t_min", 1, (b) => b[0].toDouble()),
  _Did("01A6", "t_max", 1, (b) => b[0].toDouble()),
  _Did("0223", "t_ort", 1, (b) => b[0].toDouble()),
  _Did("01EE", "soc_01EE", 2, (b) => _u(b) / 10),
  _Did("01EF", "soc_01EF", 2, (b) => _u(b) / 10),
  _Did("01F0", "soc_01F0", 2, (b) => _u(b) / 10),
  _Did("01F1", "soc_gosterge", 2, (b) => _u(b) / 10),
  _Did("01F2", "x_01F2", 2, (b) => _u(b) / 10),
];

/// ATH1 (başlık açık) satırlarını ISO-TP olarak birleştirir, hex token döner.
List<String> _birlestir(List<String> satirlar) {
  final veri = <String>[];
  int? toplam;
  for (final sat in satirlar) {
    final t = sat.trim().split(RegExp(r'\s+'));
    if (t.length < 2) continue;
    final rest = t.sublist(1); // ilk token = CAN ID, at
    if (rest.isEmpty) continue;
    int p;
    try {
      p = int.parse(rest[0], radix: 16);
    } catch (_) {
      continue;
    }
    final tip = p >> 4;
    if (tip == 0) {
      toplam = p & 0xF;
      veri.addAll(rest.sublist(1, (1 + toplam).clamp(1, rest.length)));
    } else if (tip == 1 && rest.length >= 2) {
      toplam = ((p & 0xF) << 8) | int.parse(rest[1], radix: 16);
      veri.addAll(rest.sublist(2));
    } else if (tip == 2) {
      veri.addAll(rest.sublist(1));
    }
  }
  if (toplam != null && toplam <= veri.length) {
    return veri.sublist(0, toplam);
  }
  return veri;
}

/// 62 DD DD ... olumlu yanıtından veri baytlarını döndürür.
List<int>? _didVerisi(List<String> veri, String did) {
  if (veri.length >= 3 &&
      veri[0].toUpperCase() == "62" &&
      veri[1].toUpperCase() == did.substring(0, 2) &&
      veri[2].toUpperCase() == did.substring(2)) {
    return veri.sublist(3).map((x) => int.parse(x, radix: 16)).toList();
  }
  return null;
}

/// 788/0486 baytlarından şebeke V/A.
Map<String, double> _cduCoz(List<int>? b) {
  if (b == null || b.length < 9) return {};
  return {
    "ac_v": ((b[5] << 8) | b[6]).toDouble(),
    "ac_a": ((b[7] << 8) | b[8]) / 10,
  };
}

typedef VeriCb = void Function(Map<String, double> veri);
typedef DurumCb = void Function(String mesaj, {bool hata});

class ObdService {
  BluetoothDevice? _dev;
  BluetoothCharacteristic? _notify;
  BluetoothCharacteristic? _write;
  StreamSubscription<List<int>>? _sub;
  final _buf = StringBuffer();
  Completer<void>? _prompt;
  bool _calisiyor = false;
  bool _duraklat = false;
  bool _duraklatildi = false; // ana döngü gerçekten boşta mı
  String? _aktifEcu;

  bool get bagli => _calisiyor;

  Future<void> baglan(
    String mac,
    VeriCb onVeri,
    DurumCb onDurum,
  ) async {
    try {
      final dev = BluetoothDevice.fromId(mac);
      _dev = dev;
      onDurum("Bağlanıyor…");
      await dev.connect(timeout: const Duration(seconds: 15), autoConnect: false);
      final servisler = await dev.discoverServices();
      for (final srv in servisler) {
        for (final c in srv.characteristics) {
          final id = c.uuid.str.toLowerCase();
          if (id.contains("fff1")) _notify = c;
          if (id.contains("fff2")) _write = c;
        }
      }
      if (_notify == null || _write == null) {
        onDurum("FFF1/FFF2 karakteristikleri bulunamadı", hata: true);
        await kapat();
        return;
      }
      await _notify!.setNotifyValue(true);
      _sub = _notify!.onValueReceived.listen(_gelen);
      _calisiyor = true;
      for (final c in ["ATZ", "ATE0", "ATL0", "ATH1", "ATS1", "ATSP6", "ATCAF1", "ATST20"]) {
        await _cmd(c, t: const Duration(seconds: 3));
      }
      onDurum("OBD bağlandı");
      _dongu(onVeri, onDurum);
    } catch (e) {
      onDurum("OBD hata: $e", hata: true);
      await kapat();
    }
  }

  void _gelen(List<int> data) {
    _buf.write(utf8.decode(data, allowMalformed: true));
    if (_buf.toString().contains(">")) {
      _prompt?.complete();
    }
  }

  Future<List<String>> _cmd(String c, {Duration t = const Duration(seconds: 2)}) async {
    _buf.clear();
    _prompt = Completer<void>();
    await _write!.write(utf8.encode("$c\r"), withoutResponse: true);
    try {
      await _prompt!.future.timeout(t);
    } catch (_) {}
    final metin = _buf.toString().replaceAll(">", "");
    return metin
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
  }

  Future<void> _ecuSec(String tx, String rx) async {
    if (_aktifEcu != tx) {
      await _cmd("ATSH$tx");
      await _cmd("ATCRA$rx");
      _aktifEcu = tx;
    }
  }

  Future<List<int>?> _did(String did) async {
    return _didVerisi(_birlestir(await _cmd("22$did")), did);
  }

  Future<void> _dongu(VeriCb onVeri, DurumCb onDurum) async {
    var tur = 0;
    double? km;
    while (_calisiyor) {
      if (_duraklat) {
        _duraklatildi = true;
        await Future.delayed(const Duration(milliseconds: 150));
        continue;
      }
      _duraklatildi = false;
      final d = <String, double>{};
      await _ecuSec("722", "72A");
      for (final it in kBmu) {
        final b = await _did(it.id);
        if (b != null && b.length >= it.n) {
          d[it.key] = it.fn(b.sublist(0, it.n));
        }
      }
      await _ecuSec("780", "788");
      d.addAll(_cduCoz(await _did("0486")));
      if (tur % 20 == 0) {
        await _ecuSec("720", "728");
        final b = await _did("02FF");
        if (b != null && b.length >= 3) {
          km = ((b[0] << 16) | (b[1] << 8) | b[2]).toDouble();
        }
      }
      tur++;
      if (km != null) d["km"] = km;
      if (d.containsKey("pil_v") && d.containsKey("akim_a")) {
        d["guc_kw"] = d["pil_v"]! * d["akim_a"]! / 1000;
      }
      if (d.containsKey("h_min_mv") && d.containsKey("h_max_mv")) {
        d["h_fark_mv"] = d["h_max_mv"]! - d["h_min_mv"]!;
      }
      if (d.containsKey("ac_v") && d.containsKey("ac_a")) {
        d["ac_kw"] = d["ac_v"]! * d["ac_a"]! / 1000;
        if (d.containsKey("guc_kw") && (d["akim_a"] ?? 0) < -0.5) {
          d["kayip_kw"] = d["ac_kw"]! + d["guc_kw"]!;
        }
      }
      if (d.isNotEmpty) onVeri(d);
    }
  }

  /// Bir ECU'nun DID aralığını tarar (sürüş sırasında da). Ana pil döngüsü
  /// tarama boyunca duraklar; biten her olumlu DID onSatir ile bildirilir.
  Future<void> ddTara({
    required String tx,
    required int bas,
    required int son,
    required void Function(String satir) onSatir,
    required bool Function() iptal,
  }) async {
    if (!_calisiyor) {
      onSatir("HATA: OBD bağlı değil");
      return;
    }
    _duraklat = true;
    // ana döngü gerçekten boşa geçene kadar bekle (komut çakışmasını önler)
    for (var i = 0; i < 40 && !_duraklatildi; i++) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    try {
      final rx = (int.parse(tx, radix: 16) + 8)
          .toRadixString(16)
          .toUpperCase()
          .padLeft(3, '0');
      await _cmd("ATSH${tx.toUpperCase()}");
      await _cmd("ATCRA$rx");
      for (var x = bas; x <= son; x++) {
        if (iptal()) break;
        final did = x.toRadixString(16).toUpperCase().padLeft(4, '0');
        final data = await _did(did);
        if (data != null) {
          final hex =
              data.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');
          onSatir("$did -> ${data.length}B: $hex");
        }
      }
    } finally {
      _aktifEcu = null;
      _duraklat = false;
    }
  }

  Future<void> kapat() async {
    _calisiyor = false;
    await _sub?.cancel();
    _sub = null;
    try {
      await _dev?.disconnect();
    } catch (_) {}
    _aktifEcu = null;
  }
}
