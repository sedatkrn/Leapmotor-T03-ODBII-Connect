// GPS izini .gpx dosyasına yazar (uygulamanın belge klasörüne).
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'mm_service.dart';

class GpxLogger {
  final List<GpsNokta> _noktalar = [];
  File? _dosya;

  int get adet => _noktalar.length;
  String? get yol => _dosya?.path;

  Future<void> baslat() async {
    final dir = await getApplicationDocumentsDirectory();
    final ad = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[:.]'), '-')
        .substring(0, 19);
    _dosya = File('${dir.path}/t03_iz_$ad.gpx');
    _noktalar.clear();
  }

  Future<void> ekle(GpsNokta n) async {
    _noktalar.add(n);
    await _yaz();
  }

  Future<void> _yaz() async {
    if (_dosya == null) return;
    final sb = StringBuffer();
    sb.writeln('<?xml version="1.0" encoding="UTF-8"?>');
    sb.writeln('<gpx version="1.1" creator="t03_izleme" '
        'xmlns="http://www.topografix.com/GPX/1/1">');
    sb.writeln('<trk><name>Leapmotor T03</name><trkseg>');
    for (final n in _noktalar) {
      sb.writeln('<trkpt lat="${n.lat.toStringAsFixed(7)}" '
          'lon="${n.lon.toStringAsFixed(7)}">'
          '<time>${n.t.toUtc().toIso8601String()}</time></trkpt>');
    }
    sb.writeln('</trkseg></trk></gpx>');
    await _dosya!.writeAsString(sb.toString());
  }
}
