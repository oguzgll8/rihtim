# Rıhtım

Mac için ücretsiz, açık kaynak ek dock. Masaüstündeki klasörlerini ekranın kenarındaki şık bir dock'a toplar; fareyi kenara götürünce açılır, uzaklaşınca saklanır.

*Free, open-source extra dock for macOS. Keeps your folders, files and apps on any screen edge with real macOS icons.*

## Neler var
- **Masaüstünü temizle:** masaüstündeki klasörler tek tıkla dock'a gelir. Dosyalar yerinden oynamaz.
- **Klasörün içi:** klasöre tıkla, içi gerçek simgeler ve küçük önizlemelerle açılsın. İçinde ara, alt klasöre gir, boşlukla Hızlı Bakış, sürükle-bırak.
- **Dosya ara (⌥⌘F):** dock'taki tüm klasörlerde yazdıkça bulur.
- **Raf:** dosyaları geçici olarak bırak, sonra istediğin yere sürükle.
- **Her kenar, her ekran:** sol, sağ, üst, alt; birden fazla dock; monitör takıp çıkarınca ve uykudan sonra yerinde kalır.
- **Görünüm:** cam, düz ya da saydam arka plan, açık/koyu tema, simge boyutu, etiketler, büyütme.
- **İzin istemez:** ekran kaydı, erişilebilirlik ya da tam disk erişimi gerekmez. Boştayken işlemci kullanmaz.
- Türkçe ve İngilizce.

## Kurulum
1. `Rihtim-1.0.zip` dosyasını aç, **Rıhtım** uygulamasını **Uygulamalar** klasörüne sürükle.
2. İlk açılışta uygulamaya **sağ tıkla → Aç** (uygulama Apple'a ücretli kayıtlı olmadığı için macOS bir kez sorar).
3. Masaüstündeki klasörlerin sol kenardaki dock'a eklenir. Fareyi ekranın sol kenarına götür.

Kısayollar: **⌥⌘D** dock'u göster/gizle, **⌥⌘F** dosya ara. Ayarlar menü çubuğundaki simgede.

## Kaynaktan derleme
Xcode gerekmez, Command Line Tools yeter (macOS 14+):

```bash
scripts/build.sh      # build/Rihtim.app
scripts/install.sh    # ~/Applications'a kurar ve açar
scripts/package.sh    # dist/Rihtim-<sürüm>.zip
```

## Lisans
MIT
