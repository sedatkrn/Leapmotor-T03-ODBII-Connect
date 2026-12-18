// Araç içinde (sürüş sırasında) DID tarayıcı/kaydedici ekranı.
// Mevcut OBD bağlantısını kullanır; sonuçları dosyaya yazar.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'obd_service.dart';

class TarayiciPage extends StatefulWidget {
  final ObdService obd;
  const TarayiciPage(this.obd, {super.key});
  @override
  State<TarayiciPage> createState() => _TarayiciPageState();
}

class _TarayiciPageState extends State<TarayiciPage> {
  final _tx = TextEditingController(text: "721"); // 721 = motor sürücü
  final _bas = TextEditingController(text: "0000");
  final _son = TextEditingController(text: "04FF");
  final List<String> _satirlar = [];
  bool _tariyor = false;
  bool _iptal = false;
  String _durum = "OBD'ye ana ekrandan bağlı olmalısın.";
  File? _dosya;

  // Kayıt konumu: doc / dl / app / ozel
  String _konum = "doc";
  String _ozelYol = "";

  static const _eculer = {
    "720": "VCU", "721": "Motor", "722": "Batarya", "726": "BCM",
    "732": "IVI", "753": "Gösterge", "750": "Klima", "780": "Şarj",
    "792": "PWU",
  };
  static const _araliklar = {
    "0000-04FF": ["0000", "04FF"],
    "0500-1FFF": ["0500", "1FFF"],
    "2000-2FFF": ["2000", "2FFF"],
    "F100-F4FF": ["F100", "F4FF"],
  };

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _konum = p.getString("tarama_konum") ?? "doc";
        _ozelYol = p.getString("tarama_ozel") ?? "";
        _tx.text = p.getString("tarama_tx") ?? _tx.text;
        _bas.text = p.getString("tarama_bas") ?? _bas.text;
        _son.text = p.getString("tarama_son") ?? _son.text;
      });
    });
  }

  Future<void> _kaydetAyar() async {
    final p = await SharedPreferences.getInstance();
    await p.setString("tarama_konum", _konum);
    await p.setString("tarama_ozel", _ozelYol);
    await p.setString("tarama_tx", _tx.text.trim());
    await p.setString("tarama_bas", _bas.text.trim());
    await p.setString("tarama_son", _son.text.trim());
  }

  Future<void> _klasorSec() async {
    final yol = await FilePicker.platform.getDirectoryPath();
    if (yol != null && mounted) {
      setState(() {
        _ozelYol = yol;
        _konum = "ozel";
      });
      _kaydetAyar();
    }
  }

  /// Seçilen konuma dizin açar; yazılamazsa uygulama klasörüne düşer.
  Future<Directory> _hedefDizin() async {
    Directory? d;
    switch (_konum) {
      case "doc":
        d = Directory("/storage/emulated/0/Documents/T03");
        break;
      case "dl":
        d = Directory("/storage/emulated/0/Download/T03");
        break;
      case "ozel":
        if (_ozelYol.isNotEmpty) d = Directory(_ozelYol);
        break;
    }
    if (d != null) {
      try {
        await d.create(recursive: true);
        final t = File("${d.path}/.yazma_testi");
        await t.writeAsString("x");
        await t.delete();
        return d;
      } catch (_) {
        _uyari = "Seçilen konuma yazılamadı, uygulama klasörü kullanıldı.";
      }
    }
    final ext = await getExternalStorageDirectory();
    final dir = ext ?? await getApplicationDocumentsDirectory();
    await dir.create(recursive: true);
    return dir;
  }

  String _uyari = "";

  Future<void> _paylas() async {
    if (_dosya == null || !await _dosya!.exists()) return;
    await Share.shareXFiles([XFile(_dosya!.path)]);
  }

  @override
  void dispose() {
    _iptal = true; // sayfadan çıkınca taramayı durdur
    _tx.dispose();
    _bas.dispose();
    _son.dispose();
    super.dispose();
  }

  Future<void> _basla() async {
    if (!widget.obd.bagli) {
      setState(() => _durum = "Önce ana ekrandan OBD'ye bağlan.");
      return;
    }
    final tx = _tx.text.trim();
    final bas = int.tryParse(_bas.text.trim(), radix: 16);
    final son = int.tryParse(_son.text.trim(), radix: 16);
    if (tx.isEmpty || bas == null || son == null || son < bas) {
      setState(() => _durum = "Değerler hatalı (ECU: 721, aralık: 0000 - 04FF)");
      return;
    }
    _uyari = "";
    final dir = await _hedefDizin();
    await _kaydetAyar();
    final ad = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[:.]'), '-')
        .substring(0, 19);
    _dosya = File('${dir.path}/did_tarama_${tx}_$ad.txt');
    await _dosya!.writeAsString("=== $tx tarama "
        "${_bas.text.trim()}-${_son.text.trim()} ===\n");
    setState(() {
      _satirlar.clear();
      _tariyor = true;
      _iptal = false;
      _durum = "Taranıyor… ${_dosya?.path}${_uyari.isEmpty ? '' : '\n$_uyari'}";
    });
    await widget.obd.ddTara(
      tx: tx,
      bas: bas,
      son: son,
      iptal: () => _iptal,
      onSatir: (s) async {
        _satirlar.insert(0, s);
        if (_dosya != null) {
          await _dosya!.writeAsString("$s\n", mode: FileMode.append);
        }
        if (mounted) setState(() {});
      },
    );
    if (mounted) {
      setState(() {
        _tariyor = false;
        _durum = _iptal
            ? "Durduruldu (${_satirlar.length} bulundu)"
            : "Bitti: ${_satirlar.length} DID\n${_dosya?.path}";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("DID Tarayıcı (sürüşte)")),
      body: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: _tx,
                      decoration:
                          const InputDecoration(labelText: "ECU (hex)"))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                      controller: _bas,
                      decoration:
                          const InputDecoration(labelText: "Başlangıç"))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                      controller: _son,
                      decoration: const InputDecoration(labelText: "Bitiş"))),
            ]),
            const SizedBox(height: 6),
            Wrap(spacing: 6, children: [
              for (final e in _eculer.entries)
                ChoiceChip(
                  label: Text("${e.key} ${e.value}"),
                  selected: _tx.text.trim() == e.key,
                  onSelected: _tariyor
                      ? null
                      : (_) => setState(() => _tx.text = e.key),
                ),
            ]),
            Wrap(spacing: 6, children: [
              for (final e in _araliklar.entries)
                ChoiceChip(
                  label: Text(e.key),
                  selected: _bas.text.trim().toUpperCase() == e.value[0] &&
                      _son.text.trim().toUpperCase() == e.value[1],
                  onSelected: _tariyor
                      ? null
                      : (_) => setState(() {
                            _bas.text = e.value[0];
                            _son.text = e.value[1];
                          }),
                ),
            ]),
            const SizedBox(height: 6),
            Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Text("Kaydet:", style: TextStyle(fontSize: 12)),
              for (final k in const {
                "doc": "Belgeler",
                "dl": "İndirilenler",
                "app": "Uygulama",
              }.entries)
                ChoiceChip(
                  label: Text(k.value),
                  selected: _konum == k.key,
                  onSelected: _tariyor
                      ? null
                      : (_) {
                          setState(() => _konum = k.key);
                          _kaydetAyar();
                        },
                ),
              ChoiceChip(
                avatar: const Icon(Icons.folder_open, size: 16),
                label: Text(_konum == "ozel" && _ozelYol.isNotEmpty
                    ? _ozelYol.split('/').last
                    : "Klasör seç…"),
                selected: _konum == "ozel",
                onSelected: _tariyor ? null : (_) => _klasorSec(),
              ),
            ]),
            const SizedBox(height: 6),
            FilledButton.icon(
              icon: Icon(_tariyor ? Icons.stop : Icons.search),
              label: Text(_tariyor ? "Durdur" : "Tara ve kaydet"),
              onPressed: () {
                if (_tariyor) {
                  setState(() => _iptal = true);
                } else {
                  _basla();
                }
              },
            ),
            if (!_tariyor && _dosya != null)
              TextButton.icon(
                  onPressed: _paylas,
                  icon: const Icon(Icons.share),
                  label: const Text("Dosyayı paylaş (Telegram/Drive/e-posta)")),
            const SizedBox(height: 4),
            Text(_durum,
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
            const Text(
                "İpucu: 721=Motor (yolda), 750/792 için aralığı 0500-1FFF dene.",
                style: TextStyle(fontSize: 11, color: Colors.grey)),
            const Divider(),
            Expanded(
              child: ListView.builder(
                itemCount: _satirlar.length,
                itemBuilder: (_, i) => Text(
                  _satirlar[i],
                  style:
                      const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
