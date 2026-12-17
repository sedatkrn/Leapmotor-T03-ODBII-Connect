# Leapmotor T03 İzleme – Android uygulaması

Telefondan **salt-okunur** araç izleme:
- **OBD2 (ELM327 BLE)** → pil voltajı, akım, SOC, hücre farkı, sıcaklık, km
- **Araç Wi-Fi (ws://IP:22539)** → GPS konum, hız, enerji
- **Menzil / tüketim** tahmini
- **GPX iz kaydı**

## APK nasıl alınır (bilgisayara Flutter kurmadan)

Bu depoya push yapıldığında **GitHub Actions** otomatik APK derler:

1. Depo → **Actions** sekmesi → en son "Android APK derle" çalışmasını aç.
2. Alttaki **Artifacts** → `t03-izleme-apk` indir (zip içinde `app-release.apk`).
3. APK'yı Redmi'ye at, "bilinmeyen kaynaklara izin ver" ile kur.

Elle tetiklemek için Actions sekmesinde **Run workflow** butonu da var.

## Kaynaklar
- `app_src/lib/*.dart` – uygulama kodu
- `app_src/pubspec.yaml` – bağımlılıklar
- `manifest_yama.py` – derleme sırasında izinleri ekler
- `.github/workflows/build.yml` – otomatik derleme (depo kökünde)

## Bağlantı modeli
- **Pil/OBD** → sadece Bluetooth, her zaman çalışır (Wi-Fi gerekmez).
- **GPS/hız** → telefon hotspot açar, araç ekranı o hotspot'a bağlanır;
  araç yeni bir IP alır, uygulamadan **Ayarlar**'da IP girilir
  (ileride otomatik bulma eklenecek).

## Yerel derleme (isteğe bağlı)
```bash
flutter create --org com.sedatkrn --project-name t03_izleme .
cp app_src/pubspec.yaml . && cp app_src/lib/*.dart lib/
python3 manifest_yama.py
flutter pub get && flutter build apk --release
```
