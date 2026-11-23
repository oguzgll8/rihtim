# Rıhtım

Mac için ücretsiz, açık kaynak ek dock. Masaüstündeki klasörlerini ekranın kenarındaki şık bir dock'a toplar; fareyi kenara götürünce açılır, uzaklaşınca saklanır.

*Free, open-source extra dock for macOS. Keeps your folders, files and apps on any screen edge with real macOS icons.*

## Neler var
- **Masaüstünü temizle:** masaüstündeki klasör ve dosyaları dock'a sürükle; masaüstünden kalkıp ev klasöründeki **Rıhtım** klasörüne taşınır. Dock'ta sağ tık → **Masaüstüne geri koy** ile geri gelir. Hiçbir şey silinmez.
- **Klasörün içi:** klasöre tıkla, içi gerçek simgeler ve küçük önizlemelerle açılsın. İçinde ara, alt klasöre gir, boşlukla Hızlı Bakış, sürükle-bırak.
- **Dosya ara (⌥⌘F):** dock'taki tüm klasörlerde yazdıkça bulur.
- **Raf:** dosyaları geçici olarak bırak, sonra istediğin yere sürükle.
- **Sol, sağ ya da ikisi birden:** menü çubuğundaki simgeden **Yerleşim** ile seç. Ayarlardan üst/alt kenar, başka ekran ve birden fazla dock da var. Monitör takıp çıkarınca ve uykudan sonra yerinde kalır.
- **Görünüm:** cam, düz ya da saydam arka plan, açık/koyu tema, simge boyutu, etiketler, büyütme.
- **Az izin:** ekran kaydı, erişilebilirlik ya da tam disk erişimi gerekmez. Masaüstünden ilk taşımada macOS bir kez Masaüstü erişimini sorar. Boştayken işlemci kullanmaz.
- Türkçe ve İngilizce.

## Kurulum
1. `Rihtim-1.1.zip` dosyasını aç, **Rıhtım** uygulamasını **Uygulamalar** klasörüne sürükle.
2. İlk açılışta uygulamaya **sağ tıkla → Aç** (uygulama Apple'a ücretli kayıtlı olmadığı için macOS bir kez sorar).
3. Sol kenarda boş bir dock hazır. Masaüstündeki bir klasörü ekranın sol kenarına sürükle: dock açılır, bırakınca eklenir.

Kısayollar: **⌥⌘D** dock'u göster/gizle, **⌥⌘F** dosya ara. Ayarlar menü çubuğundaki simgede.

## Kaynaktan derleme
Xcode gerekmez, Command Line Tools yeter (macOS 14+):

```bash
scripts/build.sh      # build.noindex/Rihtim.app
scripts/install.sh    # ~/Applications'a kurar ve açar
scripts/package.sh    # dist/Rihtim-<sürüm>.zip
```

## Üçüncü taraf / Third-party
- [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (v0.8.0, BSD-3-Clause, © Jonas van den Berg ve katkıda bulunanlar): Müzik eklentisi çalan şarkıyı ve kontrolleri bununla okur. Kaynağı `Vendor/mediaremote-adapter` içinde, lisansı `Vendor/mediaremote-adapter/LICENSE`.
  *Used by the Music widget to read now-playing info and send play/pause/next/previous. Source and license in `Vendor/mediaremote-adapter`.*

## Lisans
MIT
