# Changelog — saha-forms-mobile-app

Biçim: [sürüm] — tarih — açıklama

## [0.1.0] — 2026-12-05

### İlk sürüm: form-only saha uygulaması

- Kendi form kuyruğu ekranı (`GET /api/mobile/v1/forms`); iş listesi yok.
  Kuyrukta tek açık form varsa doğrudan form açılır (sıfır ekstra tık).
- `saha-mobile-app`'ten taşınan çekirdek: giriş/token yenileme, oturum ve
  kayıtlı giriş saklama, çevrimdışı outbox, form ekranı (şema tabanlı),
  imza pedi, 409 "Benimki / Ofisinki" çakışma çözümü, tema.
- Sunucu bağımlılığı: `field_operation_forms_mobile` (saha 19.0). Modül yoksa
  ekran "sunucuda modül yok" der, boş liste göstermez.
- Uygulama kimliği `com.softteknik.saha.forms`, ad **Saha Form**; genel saha
  uygulamasıyla aynı telefonda yan yana kurulabilir.
- CI: format (lib), analyze, test, arm64 release APK artefaktı.
- Doğrulama: `flutter analyze` temiz, **67/67 test** geçti.
