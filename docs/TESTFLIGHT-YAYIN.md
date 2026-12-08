# Mac sahibi olmadan TestFlight ve App Store

8 Aralık 2026. Apple Developer Program üyeliği mevcut kabul ediliyor; hesabın kendisine henüz erişilmedi.

## Yol

Windows'tan geliştirme → GitHub'da kendi depo → bulutta arm64 Mac/Xcode 27.2 → testler → imzalı arşiv → App Store Connect → TestFlight → gerçek cihaz testleri → App Store incelemesi.

Mac satın almak gerekmiyor; bu native iOS projesinin derlemesi yine macOS/Xcode üzerinde çalışıyor. GitHub Actions `xcode-27` ortamında Xcode 27.2 ve iPhone Duo simülatörü listeleniyor. Codemagic de Xcode 27.2 makineleri sunuyor. Xcode Cloud'un ilk kurulumu Xcode içinden yapılıyor.

## Hazır olan

Depo: https://github.com/gokaybostanci/SkyeRDP

`.github/workflows/ios-validation.yml`: elle başlatılan, Apple anahtarı istemeyen bulut derleme/test akışı. Simulator testlerini ve imzasız cihaz Release derlemesini yapıp günlükleri saklar. İlk bulut çalışması 8 Aralık 2026'da başlatıldı. İmzasız çıktı telefona kurulamaz.

`.github/workflows/testflight-export.yml`: aynı commit'in başarılı doğrulamasını arar, imzalı cihaz arşivini ve App Store Connect biçiminde IPA'yı üretir. Apple'a yükleme veya mağaza başvurusu yapmaz. İmzalı derleme henüz çalıştırılmadı.

Uygulama adı: **SkyeRDP**. Önerilen Bundle ID: `com.gokaybostanci.skyerdp` (Apple portalındaki kaydı henüz doğrulanmadı).

### GitHub imzalama kurulumu

Repository Settings → Secrets and variables → Actions:

- Variable `APPLE_TEAM_ID`: Apple Developer takım kimliği.
- Secret `IOS_DISTRIBUTION_P12_BASE64`: özel anahtarını içeren Apple Distribution .p12 dosyasının base64 içeriği.
- Secret `IOS_DISTRIBUTION_P12_PASSWORD`: .p12 parolası.
- Secret `IOS_APPSTORE_PROFILE_BASE64`: bu Bundle ID için App Store dağıtım profilinin base64 içeriği.

Ardından başarılı doğrulamaya sahip commit üzerinde **Export signed TestFlight IPA** çalıştırılır. Sonuç Actions artifact'ındaki IPA'dır. Anahtarlar geçici keychain'e alınır, işlem sonunda temizlenir. Team ID, profil tipi, Bundle ID ve profil süresi arşivlemeden önce kontrol edilir.

## Hesaba bağlamak için gereken bilgiler

- Kullanıcıya ait depo adı ve görünürlüğü; mevcut upstream depoya gönderilmemeli.
- Uygulama adı, benzersiz Bundle ID ve Apple Team ID.
- App Store Connect'te aynı Bundle ID'ye bağlı uygulama kaydı.
- İmzalama: Apple Distribution sertifikası/özel anahtarı ve uygun App Store provisioning profile, veya seçilen CI hizmetinin yönetilen imzalama kurulumu.
- Yükleme için App Store Connect API anahtarı (Key ID, Issuer ID ve .p8). API yükleme yetkisi ile uygulamanın kod imzası farklı şeylerdir; yalnızca .p8'in varlığı dağıtım sertifikasının hazır olduğu anlamına gelmez.

Parola, .p8 ve .p12 içerikleri sohbete veya depoya yazılmamalı. CI Secrets/entegrasyon alanına girilmeli. Önceden imzalama kurulumu yoksa CSR/özel anahtar Windows'ta da üretilebilir; Mac sahibi olmak sertifika almak için zorunlu değildir.

## Telefona kurulum

1. iPhone'a Apple'ın TestFlight uygulamasını yükle.
2. Başarılı testlerden sonra dağıtım için imzalanmış arşivi App Store Connect'e yükle.
3. Apple'ın build işlemesi ve gerekli şifreleme bilgileri tamamlanınca hesabı iç test grubuna ekle.
4. TestFlight davetini kabul edip uygulamayı yükle; USB kablosu veya yerel Mac gerekmez.
5. RDP-FIRST-VERSION.md içindeki gerçek Windows bağlantısı senaryolarını uygula.

TestFlight yapıları 90 gün kullanılabilir. Dış testçiler için ilk build TestFlight incelemesinden geçer. Sonraki App Store yayını ayrıca App Review gerektirir.

## Herkese yayın öncesi proje işleri

- Kendimize ait ad, ikon ve Bundle ID; upstream ile resmi bağlantı izlenimi vermeyen tanıtım.
- MIT telif/izin metni ve tüm paketlerin lisans bildirimlerinin korunması; RDP paket bildirimlerinin doğrulanması.
- Gerçek build üzerinde crash, dokunmatik, çözünürlük ve bağlantı testleri; katlı dış ekran sınırlamasının doğru anlatılması.
- Destek URL'si, gizlilik politikası, gerçek veri akışına uygun App Privacy cevapları, ekran görüntüleri ve inceleme ekibine çalışır test yolu.
- Projedeki `ITSAppUsesNonExemptEncryption=NO` değeri yayın öncesi gerçek FreeRDP/OpenSSL/Glass Act kapsamıyla değerlendirilmelidir; upstream değeri otomatik doğru kabul edilmemeli.
- Uygulama hâlen Mac/Glass Act kodunu da içeriyor. Yalnızca RDP pazarlanacaksa menüler ve bağımlılıklar için ayrı sadeleştirme gerekir.

App Store onayı garanti değildir. Önce çalışan TestFlight build'i çıkarılmalı; mağaza başvurusu bu doğrulamanın ardından hazırlanmalıdır.

## Kaynaklar

- https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md
- https://docs.codemagic.io/specs-macos/xcode-27-2/
- https://developer.apple.com/documentation/xcode/configuring-your-first-xcode-cloud-workflow/
- https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/
- https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers
- https://developer.apple.com/testflight/
- https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications
- https://developer.apple.com/app-store/review/guidelines/
- https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/
