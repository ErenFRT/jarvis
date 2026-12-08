# JARVIS

Telefon (Android) ve bilgisayar (Windows) için kişisel yapay zeka asistanı.
Kendi API anahtarını yapıştırırsın, Jarvis'le yazarak ya da konuşarak anlaşırsın.
Bilgisayardaki Jarvis'in ekranındaki QR kodu telefonla okutunca **iki cihaz aynı Jarvis olur**:
ayarlar, API anahtarı, sohbet geçmişi ve Jarvis'in hafızası ortak olur, cihazlar birbirine komut verebilir.

## İndir

[Releases](https://github.com/ErenFRT/jarvis/releases/latest) sayfasından:

- **Jarvis-android.apk**: telefona kur (bilinmeyen kaynaklara izin vermen gerekebilir)
- **Jarvis-windows.zip**: klasöre çıkar, `jarvis.exe`'yi çalıştır

## Kurulum

1. Jarvis'i aç → **Ayarlar** → sağlayıcıyı seç ve API anahtarını yapıştır.
   - Google Gemini: ücretsiz anahtar → https://aistudio.google.com/apikey
   - OpenAI: https://platform.openai.com/api-keys
   - Anthropic Claude: https://console.anthropic.com/settings/keys
2. **Telefonu bağlamak için:** Bilgisayardaki Jarvis'te sağ üstteki QR simgesine bas.
   Telefonda Jarvis yoksa ilk QR'ı okutup APK'yı indir. Sonra telefondaki Jarvis'te QR simgesine basıp ikinci QR'ı okut.
   İki cihaz **aynı Wi-Fi ağında** olmalı. Windows güvenlik duvarı sorarsa izin ver.

API anahtarın sadece senin cihazlarında saklanır; bize ya da başka bir sunucuya gönderilmez.
Yapay zekaya istekler doğrudan senin anahtarınla sağlayıcıya gider.
Ayrıntılar: [Gizlilik Politikası / Privacy Policy](PRIVACY.md)

## Neler yapabiliyor (v0.4)

- **Pano ekranı**: ortada Jarvis küresi; solda saat, zamanlayıcı ve hatırlatıcılar; sağda hava durumu, takvim ve telefon bağlantısı
- **Canlı sesli sohbet** (Gemini Live): küreye dokun, Jarvis'le telefonda konuşur gibi konuş; sözünü kesebilirsin, güncel bilgiler için Google'da arama yapar
- Yazılı sohbet: cevaplar kelime kelime akar, Jarvis cümle cümle sesli okur
- Hatırlatıcılar ve zamanlayıcı (telefonla eşitlenir)
- **"Jarvis" deyince cevap verme** (bekleme modu)
- **Ekranı görüp yorumlama** ("ekranda ne var, bu hata ne?") ve **telefon kamerasıyla bakma**
- **WhatsApp**: rehberdeki kişiye sesle mesaj hazırlama
- **Müzik/medya kontrolü**: çal, durdur, sonraki, ses aç/kıs; YouTube Music / Spotify'da şarkı açma
- **Sistem bilgisi**: işlemci, RAM, disk, pil
- **Takvim**: Google/Outlook iCal adresiyle ajanda, sesle etkinlik ekleme
- Hafıza: "bunu hatırla: …" dediğin şeyleri iki cihazda da hatırlar
- Komutlar:
  - Bir siteyi aç, Google'da ara (telefonda ya da bilgisayarda)
  - Bilgisayarda uygulama aç (Chrome, Not Defteri, Hesap Makinesi, Spotify…)
  - Telefonda alarm ve zamanlayıcı kur
  - Telefondan bilgisayara komut: "bilgisayarda YouTube'u aç"

## Yol haritası

- [ ] "Hey Jarvis" ile uyandırma
- [x] Gerçek zamanlı sesli sohbet (Gemini Live)
- [ ] Bilgisayarda daha fazla kontrol (ses seviyesi, dosya arama, kapatma/uyku)
- [ ] Telefonda daha fazla kontrol (arama, mesaj, hatırlatıcı)
- [ ] Uygulama içi güncelleme kontrolü
- [ ] Google Play sürümü

## Geliştirme

Flutter projesi. Platform klasörleri (android/windows) ilk derlemede oluşturulur:

```bash
flutter create --org com.tuncerstudio --project-name jarvis --platforms=android,windows .
flutter pub get
flutter run
```

main'e her güncellemede GitHub Actions APK ve Windows sürümünü derler ve `pubspec.yaml`'daki sürüm numarasıyla (örn. `v0.2.0`) Releases'a koyar. Yeni bir sürüm yayınlamak için `version:` satırını artırman yeterli.

### Mimari

- `lib/controller.dart`: sohbet, hafıza, ses, eşitleme mantığı
- `lib/llm.dart`: Gemini / OpenAI / Claude bağlantısı (kullanıcının anahtarıyla)
- `lib/actions.dart`: yapay zekanın `<action>{...}</action>` komutlarını çalıştırır
- `lib/sync.dart`: yerel ağ eşleşmesi (bilgisayar WebSocket sunucusu, telefon istemci, port 47800)
- `lib/screens/`: arayüz
