# Sidepier

Mac için ücretsiz, açık kaynak ek dock. Masaüstündeki klasörlerini ekranın kenarındaki şık bir dock'a toplar; fareyi kenara götürünce açılır, uzaklaşınca saklanır.

[English](README.md) · [İndir](../../releases/latest)

![Sidepier: solda klasörler, üstte uygulamalar, sağda eklentiler](docs/hero-tr.jpg)

| Klasörün içi | Müzik |
|---|---|
| ![Dock'tan açılan klasör](docs/folder-tr.jpg) | ![Dock'tan açılan müzik çalar](docs/music-tr.jpg) |

![Eklenti ayarları](docs/settings-tr.jpg)

Eski adı *Rıhtım*. Ayarların aynen geçer: eski uygulamadan çık, onu sil, yerine Sidepier'i koy. Oturum açılışında başlıyorduysa bu ayarı yeniden aç. Ev klasöründe eskiden kalan **Rıhtım** klasörün varsa Sidepier onu kullanmayı sürdürür.

## Neler var
- **Masaüstünü temizle:** masaüstündeki klasör ve dosyaları dock'a sürükle; masaüstünden kalkıp ev klasöründeki **Sidepier** klasörüne taşınır. Dock'ta sağ tık → **Masaüstüne geri koy** ile geri gelir; ya da simgeyi dock'tan masaüstüne sürükleyip bırak, dosya masaüstüne döner ve dock'tan kalkar. Sağ tıktaki **Dock'tan kaldır (Sidepier klasöründe kalsın)** ise yalnız dock'tan kaldırır, dosya Sidepier klasöründe durur. Taşımayı Ayarlar › Masaüstü'nden kapatabilirsin. Sidepier kendiliğinden hiçbir şey silmez; klasör görünümünde **Çöp sepetine taşı** dersen dosya Çöp'e gider, oradan geri alabilirsin.
- **Masaüstü simgelerini gizle:** Ayarlar › Masaüstü'nden aç; dosyaların masaüstünde kalır, yalnız simgeleri görünmez. Açıp kapatırken Finder kısa bir süre yeniden başlar, açık Finder pencereleri yeniden açılır. Kapatınca simgeler geri gelir.
- **Yolu kopyala:** dock'taki bir öğeye ya da klasörün içindeki bir dosyaya sağ tıkla, tam yolunu panoya kopyala.
- **Dock'tan kaldır:** simgeyi dock'tan uzağa sürükleyip bırak; dosyaya dokunulmaz. Yanlış olduysa çıkan **Geri al**'a bas. Sidepier klasöründe duran bir dosyayı ise masaüstüne sürükleyince oraya taşınır.
- **Klasörün içi:** klasöre tıkla, içi gerçek simgeler ve küçük önizlemelerle açılsın. İçinde ara, alt klasöre gir, boşlukla Hızlı Bakış, sürükle-bırak.
- **Dosya ara (⌥⌘F):** dock'taki tüm klasörlerde yazdıkça bulur.
- **Raf:** dosyaları geçici olarak bırak, sonra istediğin yere sürükle. Pencere sen kapatana kadar (✕, Esc ya da dock'taki Raf simgesi) öteki pencerelerin üstünde açık kalır; üst kısmından tutup taşıyabilirsin.
- **Dört kenar aynı anda:** menü çubuğundaki simgeden **Yerleşim** ile Sol, Sağ, Üst, Alt'ı istediğin kadar işaretle. Üst dock menü çubuğunun altında durur, menü tıklamalarını engellemez. Başka ekran ve birden fazla dock da var.
- **Profiller (1.2):** “İş” ve “Ev” gibi ayrı dock takımları oluştur; menü çubuğundan, Ayarlar › Profiller'den ya da seçtiğin kısayolla aralarında geç.
- **Klavyeyle kullan (1.2):** dock'u ⌥⌘D ile açınca ok tuşlarıyla gez, harfle ada atla, ↩ ile aç, ⌫ ile kaldır, ⌘Z ile geri al, Esc ile kapat.
- **Eklentiler (1.1):** Ayarlar › Eklentiler'den dock'a ekle:
  - **Müzik:** Spotify, Müzik ya da tarayıcıda çalan şarkının kapağı; tıkla, büyük çalar açılsın (oynat/durdur, ileri/geri, ilerleme).
  - **Saat, Tarih, Takvim** (sıradaki etkinlik + Zoom/Meet "Katıl"; Takvim izni bir kez, yalnız sen istersen), **Hava durumu** (yazdığın şehir, konum izni yok), **Pil, İşlemci, Bellek**, **Pomodoro**, **Web bağlantısı** (sitenin simgesiyle).
- **Açık uygulamalar:** dock'ta çalışan uygulamalar canlı listelenir; sağ tıkla gizle/çık. Açık uygulamaların altında nokta, destekleyen uygulamalarda okunmamış rozeti (deneysel).
- **Uygulama grubu:** birkaç uygulamayı tek simgede topla.
- **Hareket:** yaylı, yumuşak açılış; Hızlı / Standart / Yavaş. Kısayolla açılan dock birkaç saniye sonra kendiliğinden saklanır.
- **Yedek ve sıfırlama:** ayarlarını dışa aktar, başka Mac'te içe aktar. İçe aktarma, sıfırlama ve profil silmeden önce otomatik yedek alınır; Ayarlar › Yedek ve sıfırlama'dan geri dönebilirsin.
- **Raftan paylaş:** AirDrop ve Paylaş.
- **Görünüm:** cam, düz ya da saydam arka plan, açık/koyu tema, simge boyutu, etiketler, büyütme. Her dock'a ayrı arka plan, renk, opaklık ve köşe yuvarlaklığı verebilirsin (1.2).
- **Ayarlarda ara (1.2):** ayar penceresinde aradığını yaz, doğrudan yerine git.
- **Az izin:** ekran kaydı, erişilebilirlik ya da tam disk erişimi gerekmez. Masaüstünden ilk taşımada macOS bir kez Masaüstü erişimini sorar. Boştayken neredeyse hiç işlemci kullanmaz; okunmamış rozetleri açıksa, dock ekrandayken 10 saniyede bir küçük bir kontrol yapar.
- **Korumalı:** başka bir program Sidepier'in içine kod sokup izinlerini kullanamaz (hardened runtime). İzinler yalnız o sürüme bağlıdır; bu yüzden macOS güncellemeden sonra izni yeniden sorabilir.
- **Gizlilik:** hesap, reklam ve analitik yok. İnternete yalnız iki eklenti çıkar: **Hava durumu** yazdığın şehri ve onun koordinatını [Open-Meteo](https://open-meteo.com)'ya, **Web bağlantısı** simgesini almak için eklediğin sitenin ana sayfasına ve o sayfanın gösterdiği simge adresine (başka bir sunucuda olabilir) istek gönderir. Bu sunucular senin IP adresini görür. Eklemezsen Sidepier internete hiç bağlanmaz.
- Türkçe ve İngilizce.

## Kurulum
1. İndirdiğin `Sidepier-….zip` dosyasını aç, **Sidepier** uygulamasını **Uygulamalar** klasörüne sürükle.
2. Uygulamayı açmayı dene. Uygulama Apple'a ücretli kayıtlı olmadığı için macOS açmaz ve uyarı gösterir; **Bitti**'ye bas.
3. **Sistem Ayarları › Gizlilik ve Güvenlik**'e git, aşağıda Sidepier için çıkan **Yine de Aç** düğmesine bas ve onayla (macOS 15 ve sonrası). Bu yalnız ilk açılışta bir kez gerekir. macOS 14'te bunun yerine uygulamaya **sağ tıkla → Aç** yeter.
4. Sol kenarda boş bir dock hazır. Masaüstündeki bir klasörü ekranın sol kenarına sürükle: dock açılır, bırakınca eklenir.

Kısayollar: **⌥⌘D** dock'u göster/gizle, **⌥⌘F** dosya ara. Değiştirmek ve profil kısayolu eklemek için Ayarlar › Kısayollar. Ayarlar menü çubuğundaki simgede.

## Kaynaktan derleme
Xcode gerekmez, Command Line Tools yeter (macOS 14+):

```bash
scripts/build.sh      # build.noindex/Sidepier.app
scripts/install.sh    # derler, ~/Applications'a (ev klasörü) kopyalar ve açar
scripts/package.sh    # dist/Sidepier-<sürüm>.zip
```

## Üçüncü taraf / Third-party
- [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (v0.8.0, BSD-3-Clause, © Jonas van den Berg ve katkıda bulunanlar): Müzik eklentisi çalan şarkıyı ve kontrolleri bununla okur. Kaynağı `Vendor/mediaremote-adapter` içinde, lisansı `Vendor/mediaremote-adapter/LICENSE`.
  *Used by the Music widget to read now-playing info and send play/pause/next/previous. Source and license in `Vendor/mediaremote-adapter`.*

- Hava verisi: [Open-Meteo.com](https://open-meteo.com) (CC BY 4.0).

## Lisans
MIT, ayrıntılar [LICENSE](LICENSE) dosyasında.
