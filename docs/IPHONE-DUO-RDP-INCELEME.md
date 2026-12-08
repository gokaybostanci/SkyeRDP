# iPhone Duo için RDP geliştirme incelemesi

Tarih: 8 Aralık 2026. İncelenen kaynak: Stratechery/duo-desktop, commit `8249be0f46b4e914dadad48126223792400c837a`.
Yöntem: Swift kaynakları, FreeRDP derleme ayarları, giriş olayları, ekran yönlendirmesi ve mevcut testlerin statik incelenmesi. Windows ortamında Xcode/iOS derlemesi veya gerçek cihaz/RDP sunucusu testi yapılmadı. Aşağıdaki performans etkileri ölçüm değil, koddan çıkarılan risk ve önerilerdir.

## Sonuç

Proje kullanılabilir bir başlangıç: RDP oturumu, Unicode yazma, trackpad, Windows kısayolları, sertifika kontrolü ve kayıtlı parola akışı mevcut. En büyük boşluklar dinamik çözünürlük, doğrudan dokunma, dış ekrana oturum taşıma ve yüksek çözünürlükte verimli görüntü aktarımı.

## 1. Çözünürlük ve netlik

Kanıt: `app/DuoDesktop/RemoteDesktopEngine.swift`, `RDPScreen`; `RemoteDesktopSession.swift`, `apply` ve `DesktopResize`; `RemoteDesktopScreen.swift`, `RDPControls`, `wire`, `duoLayout`.

- Mevcut boyutlar 1280×720, 1920×1080, 2560×1440. Varsayılan 1080p. Yazı ölçekleri kodda %100, %125, %150, %200; README bu seçenekleri tam yansıtmıyor.
- Boyut ve ölçek bağlantı başında gönderiliyor. Ekran dönüşünde yalnızca yerleşim/görünüm değişiyor; istemciden Display Control üzerinden boyut isteği gönderilmiyor.
- `DesktopResize` yalnızca GDI tamponunu yeniden boyutlandırıyor. Resmin canvas ölçüleri, giriş sınırları ve trackpad başlangıç ayarlarından geliyor. Sunucu farklı boyut verirse resim ile tıklama koordinatları ayrışabilir; gerçek sunucuda doğrulanmalı.
- Duo dikey yerleşiminde resim alanı 16:9 olarak seçiliyor; klavye sabit açık. Bu, tam ekran kullanımı için uygun bir başlangıç değil.

Öneri: Tek bir oturum görüntü modeli oluşturulsun: sunucunun onayladığı piksel boyutu, görünür alan, yakınlaştırma ve kaydırma. Görüntü ve giriş aynı modeli kullansın. İlk bağlantıda ve her sunucu boyut değişikliğinde tüm tüketiciler güncellensin.

Ardından Otomatik / 1080p / 1440p / Özel profilleri eklenebilir. Otomatik çözünürlük görünür alan × ekran ölçeğinden türetilmeli, sunucu/codec sınırlarına ve piksel bütçesine uymalı. Katlama ve döndürme sırasında ölçüler durulduktan sonra tek boyut isteği gönderilmeli. Sunucu desteklemiyorsa mevcut boyut korunup görüntü sığdırılmalı. DPI değişikliği için canlı uygulama garantisi verilmemeli; gerekirse yeniden bağlanma açıkça gösterilmeli.

4K daha sonraki, isteğe bağlı profil olmalı. Yüksek piksel sayısı ile yazı büyüklüğü ayrı kontroller olmalı.

## 2. Görüntü performansı

Kanıt: `RemoteDesktopSession.swift:121`, `painted`; `app/scripts/build-freerdp.sh`; `RDPPictureView.show`.

- Derleme VideoToolbox desteği açıyor; bağlantı ise `SupportGraphicsPipeline=false` ayarlıyor. Bu uygulamanın mevcut RDP yolunda H.264 donanım çözmesini kullandığını söyleyemeyiz.
- Her kabul edilen paint için bütün BGRA masaüstü satır satır pixel buffer'a kopyalanıyor. 2560×1440×4 yaklaşık 14,7 MB/kare; varsayımsal 60 kare/sn'de yaklaşık 885 MB/sn kopya yükü. Bu ağ bant genişliği veya ölçülmüş FPS değildir.
- `framePending` sırasında gelen paint atlanıyor. En son güncelleme bu aralıkta gelirse, ardından paint gelmeyen durağan ekranda son değişikliğin görünmemesi riski var. Son durumu yeniden çizme gereksinimi kaydedilmeli.
- Her karede format açıklaması oluşturuluyor; renderer hazır olma durumuna dayalı açık bir teslim politikası görünmüyor.

Öneri: Önce FPS, kopyalama süresi, frame yaşı ve bellek ölçümü. En yeni kareyi teslim eden sınırlı kuyruk; atlanan son paint için yeniden teslim; boyuta göre format önbelleği. Sonra FreeRDP dinamik kanal yaşam döngüsü ve RDPGFX bağlantısı kurulup H.264/AVC seçenekleri sunucuyla müzakere edilmeli. Tek bir boolean değiştirmek yeterli değildir. Bitmap fallback korunmalı. Metin netliği ve pil tüketimi gerçek cihazda karşılaştırılmalı.

## 3. Dokunmatik kontrol

Kanıt: `RemoteDesktopScreen.swift`, `RDPPictureView`; `RemoteDesktopInput.swift`, `RDPInput`, `RDPFollow`; `TrackpadView.swift`.

- Trackpad zaten tek parmak hareket/tıklama, iki parmak sağ tıklama/kaydırma ve sürükleme sağlıyor. Bunları yeniden yazmak gerekmiyor.
- RDP resim görünümünde doğrudan dokunma veya pinch tanıyıcısı yok. Follow Pointer sabit 2× yakınlaştırma kullanıyor.
- Giriş modelinde fare, scan code ve Unicode var; gerçek Windows çoklu dokunma protokolü yok.

Öneri: Trackpad / Dokunmatik seçimi. İlk sürümde dokunmayı fare olaylarına dönüştürmek yeterli: tek dokunma sol tık, uzun basma sağ tık, çift dokunma açma, açıkça tanımlanan sürükleme hareketi. İki parmak kaydırma ve pinch ile görüntü yakınlaştırma birbirinden ayrılmalı.

Koordinat dönüşümü resmin gerçek dikdörtgeninden hesaplanmalı: `(dokunma - resim başlangıcı) / görüntü ölçeği`. Siyah kenarlardaki dokunmalar gönderilmemeli. Zoom, pan, dönüş ve sunucu boyut değişikliği aynı dönüşümü kullanmalı. Doğrudan dokunmada Follow Pointer kapatılmalı veya geçici durdurulmalı; aksi halde hedef parmağın altında hareket eder. İptal, kilitlenme ve ekran geçişinde basılı düğmeler bırakılmalı.

Gerçek Windows çoklu dokunması ayrı bir ileri aşamadır; fare emülasyonu ile aynı özellik olarak sunulmamalı.

## 4. Duo yerleşimi ve kolay kullanım

Kanıt: `DuoDesktopApp.swift:25`, `RemoteDesktopScreen.swift:254`, `NormalPhone.swift:15`, `RemoteDesktopAdd.swift:172`.

- RootView, katlı kompakt ekranda bilgisayarın bağımsız RDP görünümünü seçmiyor; dış ekran akışı Mac SessionModel üzerinden çalışıyor.
- RDP oturumu görünümün içinde tutuluyor ve görünüm kaybolunca durduruluyor. Dış ekran desteği yalnızca yeni bir görünüm eklemekle çözülemez.
- Duo tespiti tek donanım kimliğine bağlı; gerçek menteşe durumu yerleşimde kullanılmıyor.

Öneri: RDP oturumunu görünümden bağımsız, kalıcı bir controller'a taşı. Açık dikey, yatay ve dış ekran aynı oturumu sunsun. Klavye aç/kapat; resme ayrılan alanı değiştiren tam ekran modu; isteğe bağlı alt trackpad. Bağlantı, görüntü ve kontrol ayarları oturum içindeki tek bir menüden erişilsin. Türkçe arayüz eklenebilir.

Başlangıçta iki anlaşılır profil yeterli: Rahat okuma (büyük yazı ve trackpad), Geniş çalışma alanı (yüksek çözünürlük ve gizlenebilir klavye). Her bilgisayar son görünümünü ve kontrol tercihini hatırlasın.

## 5. Yardımcı geliştirmeler

- İmleç: yalnızca sunucu konumu işleniyor, resimde sabit cursorarrow var. Metin seçme, yeniden boyutlandırma ve gizli imleç için sunucu şekli/hotspot desteği eklenmeli.
- Türkçe: Unicode yolu mevcut; eksikmiş gibi yeniden yapılmamalı. Ancak klavye düzeni 0x409 ve kısayol haritası US tabanlı. Türkçe Q/F, AltGr, fiziksel klavye ve Ctrl kısayolları ayrı doğrulanmalı.
- Pano: `RedirectClipboard=false`; metin panosu yararlı ikinci aşama. Unicode ile metin yazdırma gerçek pano senkronizasyonu değildir.
- Bağlantı dönüşü: arka plandan dönünce yeniden bağlanma var. Ağ kopmasında sınırlı otomatik deneme, iptal ve anlaşılır durum gösterimi eklenebilir. Yanlış parola veya sertifika değişiminde otomatik tekrar yapılmamalı.

## Uygulama sırası ve kabul ölçütleri

1. Temel doğrulama: değişikliksiz DUO_RDP derlemesi, gerçek Windows bağlantısı, 1080p/1440p ölçümleri. Mevcut sertifika, parola ve kilit davranışlarını doğrula.
2. Ortak görüntü/koordinat modeli: sunucunun gerçek boyutunu tüm giriş ve görüntü katmanlarına aktar; en son paint'in kaybolma riskini gider. Köşelere ve merkeze tıklamalar her ölçekte doğru olmalı.
3. Dokunmatik mod, pinch/pan ve gizlenebilir klavye: zoom sırasında yanlış tıklama, gesture iptalinde takılı düğme olmamalı. Trackpad modu gerilememeli.
4. Oturum controller'ı ve dış ekran: aç/kapa/döndür döngülerinde oturum korunmalı; yanlış koordinat veya basılı tuş kalmamalı. Dinamik boyut desteklenmiyorsa fallback çalışmalı.
5. RDPGFX/VideoToolbox ve kalite profilleri: ölçülmüş FPS, gecikme, metin netliği, bellek ve ısınma karşılaştırması sonrası 4K değerlendirmesi.

Mevcut testlerde giriş olayları, ölçek ayarları, güven ve geri dönüş kapsamı var. Yeni testler özellikle koordinat dönüşümü, sunucu resize, dokunma iptali, son frame teslimi ve görünüm değişirken oturum yaşam döngüsüne odaklanmalı. Simülatör testleri gerçek Windows ve Duo testlerinin yerini tutmaz.

## Bağımlılık notu

Proje FreeRDP 3.33.1'e sabitlenmiş. FreeRDP'nin daha yeni iOS istemcisindeki Duo geliştirmeleri bu özel Swift istemcisine sürüm yükseltmekle otomatik taşınmaz; uygulama kendi bağlantı ve arayüz kodunu kullanıyor, derlemede WITH_CLIENT=OFF. Güncelleme ayrı yapılmalı; pinler, bildirimler ve sürüm testleri birlikte güncellenmeli. Mevcut fetch yordamı kaynak klasörü varsa yeni etikete geçmiyor, pin uyuşmazlığıyla çıkıyor; yükseltmede bu akış da ele alınmalı.
