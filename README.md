# Rıhtım

Mac için ücretsiz, açık kaynak ek dock. Masaüstündeki klasörlerini ekranın kenarındaki şık bir dock'a toplar; fareyi kenara götürünce açılır, uzaklaşınca saklanır.

*Free, open-source extra dock for macOS. Keeps your folders, files and apps on any screen edge with real macOS icons.*

## Neler var
- **Masaüstünü temizle:** masaüstündeki klasör ve dosyaları dock'a sürükle; masaüstünden kalkıp ev klasöründeki **Rıhtım** klasörüne taşınır. Dock'ta sağ tık → **Masaüstüne geri koy** ile geri gelir. Hiçbir şey silinmez.
- **Klasörün içi:** klasöre tıkla, içi gerçek simgeler ve küçük önizlemelerle açılsın. İçinde ara, alt klasöre gir, boşlukla Hızlı Bakış, sürükle-bırak.
- **Dosya ara (⌥⌘F):** dock'taki tüm klasörlerde yazdıkça bulur.
- **Raf:** dosyaları geçici olarak bırak, sonra istediğin yere sürükle.
- **Dört kenar aynı anda:** menü çubuğundaki simgeden **Yerleşim** ile Sol, Sağ, Üst, Alt'ı istediğin kadar işaretle. Üst dock menü çubuğunun altında durur, menü tıklamalarını engellemez. Başka ekran ve birden fazla dock da var.
- **Eklentiler (1.1):** Ayarlar › Eklentiler'den dock'a ekle:
  - **Müzik:** Spotify, Müzik ya da tarayıcıda çalan şarkının kapağı; tıkla, büyük çalar açılsın (oynat/durdur, ileri/geri, ilerleme). Dock saklıyken kenarda küçük kapak görünür.
  - **Saat, Tarih, Takvim** (sıradaki etkinlik + Zoom/Meet "Katıl"; Takvim izni bir kez, yalnız sen istersen), **Hava durumu** (yazdığın şehir, konum izni yok), **Pil, İşlemci, Bellek**, **Pomodoro**, **Web bağlantısı** (sitenin simgesiyle).
- **Açık uygulamalar:** dock'ta çalışan uygulamalar canlı listelenir; sağ tıkla gizle/çık. Açık uygulamaların altında nokta, destekleyen uygulamalarda okunmamış rozeti (deneysel).
- **Uygulama grubu:** birkaç uygulamayı tek simgede topla.
- **Hareket:** yaylı, yumuşak açılış; Hızlı / Standart / Yavaş. Kısayolla açılan dock birkaç saniye sonra kendiliğinden saklanır.
- **Yedek:** ayarlarını dışa aktar, başka Mac'te içe aktar. Raftan AirDrop ve Paylaş.
- **Görünüm:** cam, düz ya da saydam arka plan, açık/koyu tema, simge boyutu, etiketler, büyütme.
- **Az izin:** ekran kaydı, erişilebilirlik ya da tam disk erişimi gerekmez. Masaüstünden ilk taşımada macOS bir kez Masaüstü erişimini sorar. Boştayken işlemci kullanmaz.
- **Kalıcı izin:** kaynaktan derliyorsan `scripts/make-signing-identity.sh` betiğini bir kez çalıştır; güncellemelerde izinler yeniden sorulmaz.
- Türkçe ve İngilizce.

## Kurulum
1. `Rihtim-1.1.1.zip` dosyasını aç, **Rıhtım** uygulamasını **Uygulamalar** klasörüne sürükle.
2. İlk açılışta uygulamaya **sağ tıkla → Aç** (uygulama Apple'a ücretli kayıtlı olmadığı için macOS bir kez sorar).
3. Sol kenarda boş bir dock hazır. Masaüstündeki bir klasörü ekranın sol kenarına sürükle: dock açılır, bırakınca eklenir.

Kısayollar: **⌥⌘D** dock'u göster/gizle, **⌥⌘F** dosya ara. Ayarlar menü çubuğundaki simgede.

## Kaynaktan derleme
Xcode gerekmez, Command Line Tools yeter (macOS 14+):

```bash
scripts/build.sh      # build.noindex/Rihtim.app
scripts/package.sh    # dist/Rihtim-<sürüm>.zip
```

## Üçüncü taraf / Third-party
- [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (v0.8.0, BSD-3-Clause, © Jonas van den Berg ve katkıda bulunanlar): Müzik eklentisi çalan şarkıyı ve kontrolleri bununla okur. Kaynağı `Vendor/mediaremote-adapter` içinde, lisansı `Vendor/mediaremote-adapter/LICENSE`.
  *Used by the Music widget to read now-playing info and send play/pause/next/previous. Source and license in `Vendor/mediaremote-adapter`.*

## Lisans
MIT
