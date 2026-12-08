# WA AOD - Kurulum (Oppo, ColorOS 13)

## Ne yapar?
- Telefon kilitliyken veya ekran kapalıyken WhatsApp bildirimi gelirse siyah ekranda ikon belirir.
- Dokununca en son yazan kişinin sohbeti açılır (bulunamazsa WhatsApp açılır).
- Telefonu kullanırken siyah ekran çıkmaz.
- WhatsApp bildirimi kalkınca ekran kapanır.
- Uçak modu açıkken özellik kapalıdır.
- WhatsApp Business desteklenmez.
- Üç izin (bildirim erişimi, üstte gösterme, pil muafiyeti) verilince uygulamanın ana ekranı simsiyah olur.
- Siyah ekran açık kaldığı sürece pil harcar.

## 1. APK'yı derle
1. Dosyaları GitHub deposuna yükle (gizli `.github` klasörü dahil).
2. Actions sekmesinde derleme bitince `WaAod-debug-apk` dosyasını indir ve zip'ten çıkar.

## 2. Hazırlık
1. Bilgisayara Android "platform-tools" (adb) kur.
2. Telefonda Ayarlar > Cihaz hakkında > Sürüm: "Yapı numarası"na 7 kez dokun.
3. Geliştirici seçenekleri: "USB hata ayıklama"yı aç.
4. Telefonu bağla, çıkan izin penceresini onayla.

## 3. Kurulum ve izinler
APK'nın olduğu klasörde sırayla çalıştır:

    adb install -r app-debug.apk
    adb shell cmd notification allow_listener com.example.waaod/com.example.waaod.WaService
    adb shell appops set com.example.waaod SYSTEM_ALERT_WINDOW allow
    adb shell dumpsys deviceidle whitelist +com.example.waaod

## 4. Otomatik başlatma (elle, bir kez)

    adb shell am start -a android.settings.APPLICATION_DETAILS_SETTINGS -d package:com.example.waaod

Açılan ekranda pil kullanımı bölümünden otomatik başlatmaya izin ver.
İstersen son uygulamalar ekranında WA AOD'yi kilitle.

## 5. Deneme
Ekranı kilitle, başka bir telefondan WhatsApp mesajı attır, çıkan ikona dokun.

## Sorun çıkarsa
- `INSTALL_FAILED_UPDATE_INCOMPATIBLE`: `adb uninstall com.example.waaod` yaz, 3. adımdan tekrar başla.
- `SecurityException`: Geliştirici seçeneklerinde "İzin izlemeyi devre dışı bırak"ı aç, komutları tekrar çalıştır, sonra kapat.
- İkon hiç çıkmıyorsa: izinleri, otomatik başlatmayı ve uçak modunu kontrol et. Uygulama bilgisinde kilit ekranında gösterme veya arka planda açılır pencere izni varsa onu da aç.
