// Araç içinde (sürüş sırasında) DID tarayıcı/kaydedici ekranı.
// Mevcut OBD bağlantısını kullanır; sonuçları dosyaya yazar.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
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
    final dir = await getApplicationDocumentsDirectory();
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
      _durum = "Taranıyor…";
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
            : "Bitti: ${_satirlar.length} DID -> ${_dosya?.path.split('/').last}";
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
            const SizedBox(height: 8),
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
