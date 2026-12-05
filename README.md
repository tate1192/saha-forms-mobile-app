# saha-forms-mobile-app

Softteknik saha **form doldurma** uygulaması (Flutter). `saha-mobile-app`'ten
ayrı: bu uygulama iş listesi göstermez, doğrudan kendi form kuyruğunu açar.

## Sunucu tarafı

Gerekli Odoo modülü: [`field_operation_forms_mobile`](https://github.com/tate1192/saha/tree/19.0/field_operation_forms_mobile)
(`saha` reposunda, 19.0). Modül yoksa uygulama "Sunucuda form kuyruğu modülü
yok" der ve boş liste göstermez — "bugün işin yok" ile karışmasın.

Kullandığı uçlar:

| Uç | İş |
| --- | --- |
| `GET /api/mobile/v1/forms` | Kendi form kuyruğu (`status`, `q`, `limit`, `offset`) |
| `GET /api/mobile/v1/forms/<id>` | Form şeması + değerleri |
| `POST /api/mobile/v1/forms/<id>` | Kaydet (iyimser kilitleme: `X-Expected-Write-Date`) |
| `POST /api/mobile/v1/forms/<id>/signature` | İmza (önce kaydet, sonra imzala) |
| `POST /api/mobile/v1/forms/<id>/complete` | Formu tamamla |

Giriş, token yenileme ve form uçları `field_operation_mobile`'dan gelir; bu
uygulama için ayrı bir kimlik doğrulama yolu yoktur.

## Davranış

- **Sıfır ekstra tık:** Kuyrukta tek açık form varsa uygulama doğrudan o formu
  açar; liste ancak birden fazla form varken görünür.
- **Görünürlük sunucuda:** Çalışan yalnız lideri olduğu veya kendisine atanmış
  formları görür; `done`/`cancel` formlar listeden düşer.
- **Çevrimdışı:** Kaydet/imza/tamamla çağrıları outbox'a yazılır, uygulama
  arka plandan dönünce gönderilir.
- **Çakışma (409):** Ofis aynı formu değiştirdiyse alan alan "Benimki /
  Ofisinki" ekranı çıkar; fark yoksa sessizce yeniden dener.

## Geliştirme

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release --target-platform android-arm64
```

Uygulama kimliği: `com.softteknik.saha.forms` (genel `saha` uygulamasıyla aynı
telefonda yan yana kurulabilir), görünen ad: **Saha Form**.

## Ortak çekirdek

`lib/core/api`, `lib/core/offline`, `lib/features/auth`, `lib/features/forms` ve
`lib/theme` dosyaları `saha-mobile-app`'ten kopyalandı; iki uygulama aynı sunucu
sözleşmesini konuşuyor. Birinde yapılan auth/api/outbox değişikliği diğerine de
taşınmalı — kopyalar arasında sessiz ayrışma olmasın diye PR'larda iki repoya
bakılır.
