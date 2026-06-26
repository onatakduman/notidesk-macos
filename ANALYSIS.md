# ntfy Desktop macOS — Analiz & Kontrol Raporu

> Bu rapor analiz amaçlıdır; koda müdahale edilmemiştir.
> Karşılaştırma kaynakları: mevcut Windows app (WinUI 3), mevcut macOS app (SwiftUI), ve ntfy resmi protokol dokümanları.
> Tarih: 2026-06-26

---

## 1. "En güncel native macOS" stack'i ne olmalı? (2026)

Şu an macOS app **`ObservableObject` + `@Published` + `@EnvironmentObject`** kullanıyor. Bu çalışır ama 2026 için *eski* paradigma. En güncel native yapı şu olmalı:

| Konu | Eski (mevcut app) | En güncel (2026 önerisi) |
|------|-------------------|--------------------------|
| State | `ObservableObject` + `@Published` | **`@Observable` makrosu** (Observation framework) |
| Property wrapper | `@StateObject` / `@EnvironmentObject` | `@State` / `@Environment` |
| Dil | — | **Swift 6** (strict concurrency, `@MainActor` izolasyonu) |
| Re-render | Herhangi bir `@Published` değişiminde tüm view | Sadece view'ın *okuduğu* property değişince → çok daha performanslı |
| Menü çubuğu | (yok) | **`MenuBarExtra(.window)`** scene (macOS 13+) |
| Görünüm | Klasik | **Liquid Glass** (macOS 26 Tahoe tasarım dili) |
| Async | URLSession + Task | aynı, ama Swift 6 concurrency ile temiz izolasyon |
| Persistence | Manuel JSON | JSON yeterli, ama **SwiftData** opsiyonel düşünülebilir |

**Pratik öneri (ntfy bir bildirim uygulaması olduğu için):**

- Asıl yapı **menü çubuğu (menu bar) uygulaması** olmalı → `MenuBarExtra(.window)` + ana pencere ikincil.
- `Info.plist`'te **`LSUIElement = YES`** (Dock'ta görünmesin, sadece menü çubuğunda dursun).
- `@NSApplicationDelegateAdaptor` ile bildirim tıklama / yaşam döngüsü yönetimi.
- `@Observable` + `@Environment` ile state.

> Not: Basit kalacaksa `MenuBarExtra(.window)` yeterli; daha güçlü kontrol gerekirse `NSStatusItem` + `NSPopover`'a geçilir. Önce `MenuBarExtra` ile başla, duvara çarpınca AppKit'e geç.

---

## 2. Mevcut macOS app'in durumu

İyi haber: **mimari neredeyse tamam** ve Windows app'iyle birebir paralel kurulmuş (aynı Models/Services/Views ayrımı). Ama:

### 🔴 Kritik bloklar (app şu an çalışamaz)

1. **`@main` giriş noktası yok** — `NtfyDesktopApp.swift` eksik.
2. **`.xcodeproj` boş** — `project.pbxproj` yok.
3. **`Info.plist` / entitlements yok** — bundle id, deployment target, App Sandbox + Network entitlement tanımsız.

### 🟡 Modernizasyon (en güncel native istendiği için)

- `ObservableObject` → `@Observable` makrosuna geçiş.
- Menü çubuğu yapısı (`MenuBarExtra`) henüz **yok** — sadece pencere tabanlı; ntfy için menü çubuğu daha doğru.
- Liquid Glass / macOS 26 stil uyumu yapılmamış.

---

## 3. ntfy protokolüne göre EKSİK feature'lar

Karşılaştırma: **ntfy spec** ↔ **Windows app** ↔ **mevcut macOS app**

### ✅ İkisinde de var (tam)

Topic abone olma, Bearer/Basic auth, self-hosted server, kayıtlı credential, gerçek zamanlı `/json` stream, exponential backoff reconnect, `since=` ile geçmiş, dedup, mesaj geçmişi + persistence, publish (title, priority 1-5, tags/emoji, markdown, click, attachment, email, delay, icon), per-topic mute, native bildirim, view action button, unread badge.

### ⚠️ İki app'te de EKSİK olanlar (ntfy'da var, client'ta yok)

Bunlar Windows app'inde de yoktu; macOS'a eklenirse Windows'tan **öne geçer**:

| ntfy feature | Durum | Not |
|---|---|---|
| **`http` action button çalıştırma** | Windows'ta var, macOS'ta sadece `view` route ediliyor | macOS'ta `http` action isteği çalıştırmıyor |
| **`copy` action type** | İkisinde de yok | Panoya kopyalama action'ı (Firefox/Android) |
| **WebSocket (`/ws`) endpoint** | İkisi de `/json` NDJSON kullanıyor | `/ws` daha dayanıklı; opsiyonel |
| **Çoklu topic tek bağlantı** (`topic1,topic2/json`) | Yok — her topic ayrı bağlantı | Bağlantı sayısını azaltır |
| **Mesaj arama / filtreleme** (text, tag, priority) | İkisi de yok | ntfy `tags=`, `priority=`, `message=` filtreleri destekliyor |
| **`message_delete` / `message_clear` event'leri** | İkisi de işlemiyor | Sunucudan silinen mesajları yansıtmıyor |
| **Scheduled mesaj iptali/güncelleme** (sequence_id) | İkisi de yok | X-Delay gönderiliyor ama iptal/güncelleme UI yok |
| **Icon/attachment cache** | İkisi de her görünümde yeniden indiriyor | Performans |
| **Message templating / JSON publish** | İkisi de header tabanlı | İleri seviye, opsiyonel |

### 🟡 Sadece macOS'ta eksik (Windows'ta var)

| Feature | Not |
|---|---|
| **`http` action button gerçekten çalıştırma** | Windows'ta HTTP isteği yapılıyor, macOS'ta yapılmıyor |
| **Credential silme UI'ı** | Kodda "Remove" var ama Settings'te düzgün bağlanmamış |
| **Dinamik versiyon** | "Version 1.0" hardcoded |
| **Markdown render olgunluğu** | Windows'ta regex tabanlı renderer var; macOS'ta kontrol edilmeli |

---

## 4. Özet & Öncelikler

1. **En güncel native için:** `@Observable` + Swift 6 + `MenuBarExtra(.window)` + `LSUIElement` + Liquid Glass. Mevcut app `ObservableObject` kullanıyor — modernize edilmeli.
2. **Önce 3 kritik blok çözülmeli:** `@main` App dosyası, gerçek `.xcodeproj`, `Info.plist` + Network entitlement. Bunlar olmadan app derlenmez/çalışmaz.
3. **Client tarafında ntfy'a göre en kritik eksikler:** `http` action button çalıştırma, mesaj arama/filtreleme, `message_delete` event işleme, scheduled mesaj iptali, ve çoklu-topic tek bağlantı.

---

## Güncelleme — 2026-06-26 (rapor sonrası uygulanan değişiklikler)

Rapordaki maddeler bu commit'te ele alındı:

### ✅ Çözülen kritik bloklar
- **`@main` giriş noktası** eklendi → `NtfyDesktop/NtfyDesktopApp.swift` (App + `AppDelegate` + `MenuBarExtra`).
- **Gerçek `.xcodeproj`** üretildi → `NtfyDesktop.xcodeproj` (modern `objectVersion 77`, dosya-senkronize grup).
- **`Info.plist`** eklendi → bundle id, deployment target, ATS (`http://` self-hosted için), `LSUIElement`.
  - Not: App Sandbox **kapalı** tutuldu (yerel kullanım + ağ erişimi sorunsuz); entitlements dosyası gerekmedi.

### ✅ Uygulanan modernizasyon (rapordaki "en güncel native")
- `ObservableObject` + `@Published` → **`@Observable`** makrosu (`AppState`, `SubscriptionManager`).
- `@StateObject`/`@EnvironmentObject` → **`@State`/`@Environment(AppState.self)`**.
- **`MenuBarExtra`** + **`LSUIElement`** → menü-çubuğu-öncelikli, Dock'suz uygulama.
- Minimum hedef macOS **14.0** (Observation framework gereği).
- Liquid Glass: macOS 26 SDK ile derlendiğinde standart kontrollere otomatik uygulanır (ek kod gerekmez).

### ✅ Kapatılan feature eksikleri
- **`http` action button** artık gerçekten çalıştırılıyor (hem mesaj satırında hem bildirim aktivasyonunda) → `Services/ActionRunner.swift`. Windows paritesi sağlandı.
- **Credential silme/düzenleme UI'ı** Settings'te tam bağlı (`Views/SettingsView.swift` + `CredentialEditorSheet.swift`).
- **Dinamik versiyon** — `Bundle.main`'den okunuyor (hardcoded "1.0" kaldırıldı).
- **Markdown** — `AttributedString(markdown:)` inline render ile çalışıyor.

### ⏳ Bilinçli ertelenenler (opsiyonel, ntfy spec'inde var ama düşük öncelik)
- WebSocket (`/ws`) endpoint, çoklu-topic tek bağlantı, mesaj arama/filtreleme,
  `message_delete`/`message_clear` event işleme, scheduled mesaj iptali, icon/attachment cache,
  JSON publish / templating. (Windows app'inde de yok.)

### Doğrulama
- Tüm Swift kaynakları `swiftc -typecheck` (macOS 14 hedefi) ile **hatasız/uyarısız** geçiyor.
- Tam derleme için Xcode kurulumu gerekir (CLT tek başına `.app` üretmez).

---

## Bu oturumun Claude kullanımı & maliyeti

> Model: **Claude Opus 4.8 (1M context)** (`claude-opus-4-8`). Bu oturumun transcript'inden ölçüldü; tarih 2026-06-26.

### Token kullanımı (bu oturum)

| Kalem | Token |
|---|---:|
| Input (uncached) | 39.882 |
| Output | 33.907 |
| Cache write (5m) | 161.324 |
| Cache read | 675.113 |
| **Toplam** | **910.226** |

### Maliyet (Opus 4.8 fiyatlandırması)

| Kalem | Birim fiyat ($/MTok) | Token | Tutar |
|---|---:|---:|---:|
| Input | 5.00 | 39.882 | $0.1994 |
| Output | 25.00 | 33.907 | $0.8477 |
| Cache write (5m, 1.25×) | 6.25 | 161.324 | $1.0083 |
| Cache read (0.1×) | 0.50 | 675.113 | $0.3376 |
| **Toplam** | | **910.226** | **≈ $2.39** |

> Not: Bu yalnızca *bu* sohbet oturumudur (asıl Swift kodunu yazan diğer ajanın kullanımı dahil değildir). Cache read'in baskın olması, uzun bağlamın büyük kısmının önbellekten ucuz okunduğunu gösterir (tam fiyatın ~%10'u). Canlı güncel toplam için Claude Code'da `/cost` komutunu kullanabilirsin.

---

## Kaynaklar

- [ntfy Subscribe API](https://docs.ntfy.sh/subscribe/api/)
- [ntfy Publish docs](https://docs.ntfy.sh/publish/)
- [Migrating to @Observable (Apple)](https://developer.apple.com/documentation/swiftui/migrating-from-the-observable-object-protocol-to-the-observable-macro)
- [@Observable performance (Avander Lee)](https://www.avanderlee.com/swiftui/observable-macro-performance-increase-observableobject/)
- [Build a macOS menu bar utility (Nil Coalescing)](https://nilcoalescing.com/blog/BuildAMacOSMenuBarUtilityInSwiftUI/)
- [MenuBarExtra best practices (Fazm)](https://fazm.ai/blog/swiftui-menu-bar-app-floating-window-best-practices)
