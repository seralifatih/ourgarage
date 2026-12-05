# ourgarage.app: indirme odaklı SEO incelemesi (5 Aralık 2026)

**Kısaca:** Site hızlı, teknik olarak temiz ve içerik kaliteli. İndirme gelmemesinin iki sebebi var: dışarıdan hiç bağlantı yok, ve sıradaki rehberler bu otoriteyle kazanılması zor genel terimleri hedefliyor. İndirme getirebilecek üç alan zaten hareket ediyor ama yeterince beslenmiyor: uygulama arayan sorgular, yazdırılabilir belgeler, ve "yağ değişimini ne kadar geciktirebilirim" sorusu.

## Neye dayanıyor

- **Search Console** (son 28 gün, 5 Aralık'ta okundu): 4 tıklama, 332 gösterim, %1,2 tıklama oranı, ortalama sıra 46. 98 sorgu var, 22 sayfa dizinde. **Dış bağlantı sayısı 0.**
- **Semrush (US):** 7 terimin ilk 10 sonucu ve SERP özellikleri, ayrıca 36 yeni terimin hacmi. Yaklaşık 2.000 birim harcandı, 19.980 kaldı.
- **Kod tarafı:** 11 sıradaki rehber, şablon, schema, CTA'lar, App Store listingi.
- **Ölçülemeyen:** PageSpeed puanı (Google'ın ücretsiz kotası dolmuştu). Sayfalar sıkıştırılmış 5–8 KB, CSS sayfanın içinde ve JavaScript yok, bu yüzden hızın sorun olması beklenmiyor.

### Search Console ayrıntısı (28 gün)

| Sayfa | Tıklama | Gösterim |
|---|---|---|
| /guides/car-maintenance-log-template/ | 3 | 94 |
| /guides/car-maintenance-schedule-by-mileage/ | 1 | 8 |
| /guides/best-app-to-track-car-maintenance/ | 0 | 65 |
| /guides/how-often-to-check-tire-pressure/ | 0 | 43 |
| /guides/how-often-to-change-oil/ | 0 | 25 |
| /guides/oil-change-reminder-app/ | 0 | 21 |
| / | 0 | 18 |

İlk sayfaya yakın sorgular: "printable car maintenance log" (4,5), "auto maintenance log pdf" (7), "printable vehicle maintenance log pdf" (8), "printable vehicle maintenance log" (12), "car service record template" (24).

### SERP gözlemleri (Semrush)

- İncelenen her terimde AI Overview var.
- **car maintenance app / car maintenance tracker:** AI Overview uygulamaların kendi ana sayfalarını, uygulamanın kendi sitesindeki "en iyi uygulamalar" listesini (carmaintenance.app), App Store listinglerini (CARFAX Car Care, Vehicle Maintenance Tracker) ve Reddit konularını alıntılıyor. Organik sonuçlarda bayi listeleri, AAA blogu, Bob Is The Oil Guy forumu, Play Store, YouTube ve Reddit var.
- **oil change reminder:** İlk sıralar fiziksel sticker (Amazon, Walmart, AMSOIL, Sid Savage) ve "oil change light" içerikleri (Jiffy Lube, Tires Plus).
- **vehicle maintenance log:** Şablonlar (Vertex42 Excel, FMCSA PDF, wordlayouts), Amazon log defterleri, Reddit; görsel paketi var.
- **how often to change transmission fluid / how long do car batteries last:** AAA, AutoZone, KBB, Consumer Reports, Capital One, bayi blogları; video karuseli var, AI Overview YouTube ve Facebook videolarını alıntılıyor.

### Yeni hacim verisi (Semrush, US)

| Sorgu | Hacim | KD |
|---|---|---|
| how long can you go without an oil change | 1.300 | 18 |
| how many miles over oil change | 320 | 9 |
| how long can you go over an oil change | 90 | 18 |
| oil change sticker | 1.900 | 25 |
| oil change reminder sticker | 140 | 16 |
| carfax car care app | 2.900 | 33 |
| car maintenance tracker | 210 | 40 |
| car maintenance spreadsheet | 210 | 11 |
| car maintenance log book | 260 | 21 |
| vehicle maintenance app | 170 | 43 |
| vehicle maintenance tracker | 170 | 35 |
| car maintenance tracker app | 110 | 35 |
| oil change log | 110 | 26 |
| vehicle maintenance log pdf | 90 | 20 |
| vehicle maintenance log excel | 50 | 20 |
| car maintenance reminder app | 50 | 31 |
| drivvo alternative / fuelly alternative | 20 | 0 |
| simply auto alternative | 0 | 0 |

## 1. Güçlü yanlar ve açıklar (indirmeye etkisine göre sıralı)

**Güçlü yanlar**

- Statik ve hafif sayfalar.
- Schema yerinde: Article, FAQPage, Breadcrumb ve ana sayfada MobileApplication.
- Her rehber önce cevabı veriyor (AI Overview'ın alıntılayabileceği türden), CTA hemen cevabın ardında.
- App Store bağlantıları kampanya kodu taşıyor (`pt` ve `ct`). iPhone'da Safari üstte uygulama bandını gösteriyor.
- Yazar bilgisi ve dürüst kaynaklar var.
- Basılabilir belgeler, bağlantı toplayabilecek içerikler. Sitenin şimdiye kadar aldığı tıklamaların 3'ü log şablonundan geldi.

**Açıklar**

1. **Otorite yok.** Dış bağlantı yok. Aralık rehberleri 50–83. sırada. Bu terimlerde ilk 10'u AAA, AutoZone, KBB, Consumer Reports, bayi blogları ve YouTube tutuyor. Sıradaki 11 rehber tek başına 90 gün içinde ilk sayfaya çıkmaz. Görevleri uzun sorgulardan trafik toplamak ve uygulama sayfalarına iç bağlantı akıtmak olmalı.
2. **Uygulama arayan talep var ama zayıf besleniyor.** GSC'de "vehicle maintenance tracking app", "app to track car maintenance" gibi yaklaşık 25 sorgu 20–80. sırada görünüyor. `best-app-to-track-car-maintenance` sayfası 30 rehberin sadece 6'sından, `/family/` ise sadece 2'sinden bağlantı alıyor.
3. **Masaüstü ziyaretçiler kayboluyor.** Tıklama alan tek sayfa yazdırılabilir log, ve yazdırmak isteyen büyük ihtimalle bilgisayarda. Rehberlerdeki CTA App Store'un web sayfasına gidiyor ve bilgisayardan uygulama yüklenemiyor. Ana sayfada ve `/family/`'de QR kod var, rehberlerde yok.
4. **"Yağ değişimi gecikmesi" grubu yanlış değerlendirilmiş.** keywords.md bu konuya "20/ay, düşük talep" diyor, ama o rakam yanlış bir varyantın ölçümü. Gerçek varyantlar: "how long can you go without an oil change" 1.300/ay (KD 18), "how many miles over oil change" 320/ay (KD 9). GSC'de yaklaşık 15 varyant 50–96. sırada, hepsi genel yağ rehberine düşüyor.
5. **"oil change reminder" aramasında niyet uyuşmuyor.** İlk sırada fiziksel sticker'lar var; GSC'deki "doolittle oil reminder cards" sorgusu da bunu doğruluyor.
6. **App Store listingi henüz puansız.** Google bu sorgularda App Store listinglerini de gösteriyor ve alıntılıyor, yani listing bir SEO varlığı. Uygulamada değerlendirme isteme servisi zaten var.
7. **Ölçüm riski.** 5 rehberin kampanya kodu (`seo-<slug>`) 41–44 karakter. Apple'ın sözlüğü 40 karakter diyor, kampanya yönetimi sayfası 30. Ortadaki ve sondaki CTA aynı kodu kullanıyor.
8. **Marka tam sahiplenilmemiş.** "our garage" aramasında 2,6., "ourgarage" aramasında 6,3. sıradayız. Organization schema'da `sameAs` yok.

**Sıradaki rehberlerin durumu:** Yazım kalitesi iyi. Hepsi cevapla başlıyor, CTA doğru yerde, 6–7 iç bağlantı ve SSS var. Eksikler: 11 rehberin 8'inde özet tablosu yok; hiçbiri `best-app` sayfasına veya `/family/`'ye bağlanmıyor; CTA metni her sayfada aynı.

## 2. 30 / 60 / 90 günlük plan

**İlk 30 gün (5 Aralık – 4 Ocak)**

- [x] **Sıradaki rehberler:** 11 rehberin hepsine yayından önce tablo ve uygulama sayfalarına bağlantı ekle (3. bölüm).
- [x] **CTA:** masaüstünde rehber CTA'sına QR kod; kısa ve yerleşime göre ayrılmış kampanya kodları (ortadaki, sondaki, QR; hepsi 30 karakterin altında).
- [x] **CTA metni:** isteğe bağlı `cta_body` alanıyla konuya özel CTA metni. Premium anlatan 3 rehberde `cta_free: false` ile "Free for one car." kaldırıldı.
- [x] **Yeni sayfa:** `how-long-can-you-go-past-an-oil-change`. Yağ rehberi aralık cevabını kendinde tutsun ve bu sayfaya bağlansın.
- [x] **Sticker:** `oil-change-reminder-app` sayfasına ücretsiz, yazdırılabilir cam sticker'ı/kartı (PDF).
- [ ] **App Store:** Custom Product Page'ler (log, yağ, hane) ve siteden `ppid` ile bağlantı; ilk puanları topla.
- [x] **Schema:** Organization'a `sameAs` (App Store). X kişisel hesap olduğu için Organization'da değil, `founder` (Person) üzerinde.
- [ ] **Site dışı:** AlternativeTo kaydı; sıralanan Reddit konularına (r/Cartalk, r/autorepair) geliştirici olduğunu belirterek cevap.

**60 gün (Ocak)**

- [x] Kuyruk sırası: #41 `car-maintenance-spreadsheet-vs-app` (12-18), #36 `100000-mile-maintenance` (12-19), #39 `lease-car-maintenance` (12-20), #31 `how-often-should-a-car-be-serviced` (12-21) yazıldı ve planlandı. #32 (yıkama) ve #34 (çalıştırma) arkaya.
- [x] Log sayfasına Excel sürümü (`scripts/make-xlsx.py`, `public/downloads/car-maintenance-log.xlsx`).
- [ ] Basılabilir belgeler için bağlantı çalışması: sürücü kursları, genç sürücü programları, kütüphane ve kaynak listeleri, kişisel finans blogları.
- [ ] `best-app` sayfasını tarihli olarak aylık güncelle; CARFAX Car Care'i dürüstçe karşılaştır. "X alternative" sayfası açma.

**90 gün (Şubat – Mart)**

- [ ] Kampanya verisine göre indirme getiren sayfa tiplerine yüklen.
- [ ] İsteğe bağlı: uygulamada hatırlatıcı kurmayı gösteren 20–30 saniyelik ekran kayıtları.

## 3. Sıradaki rehberler için yapılacaklar

Başlıklara ve slug'lara dokunma. Her rehberin "Keeping track" bölümüne `best-app` sayfasına bir bağlantı; işaretli olanlara ayrıca `/family/` bağlantısı.

| Tarih | Rehber | Eklenecek tablo | `/family/` |
|---|---|---|---|
| 12-06 | transmission fluid | Şanzıman tipine göre (otomatik, CVT, DCT, manuel) | |
| 12-07 | brake fluid | DOT tipleri ve uyumluluk | |
| 12-08 | engine air filter | (tablo var) | |
| 12-09 | brakes | Parça → ne aşınır → belirtisi | ✓ |
| 12-10 | wiper blades | Belirti → sebep | ✓ |
| 12-11 | coolant | (tablo var) | ✓ |
| 12-12 | alternators | Akü mü alternatör mü: belirtiler | |
| 12-13 | differential fluid | Çekiş tipine göre (FWD, RWD, AWD, 4WD) | |
| 12-14 | serpentine vs timing belt | İki kayışın karşılaştırması | |
| 12-15 | fuel filter | Benzin, dizel, depo içi filtre | |
| 12-16 | power steering fluid | Hidrolik ve elektrikli direksiyon | |

Tablolarda yeni rakam yok: sadece metinde geçen genel aralıklar ve "owner's manual" notu.

**Gereken ek sayfalar:** yağ gecikmesi rehberi, sticker PDF'i (oil-change-reminder-app içinde), spreadsheet vs app rehberi, Excel log.

## 4. Ölçüm planı

- **Ana metrik:** App Store Connect → App Analytics → Sources → Campaigns. `seo-*` ve `landing-*` kodları için haftalık ilk indirme ve sayfa görüntülemesine oranla dönüşüm.
- **Kampanya kodu kontrolü:** 41–44 karakterlik 5 kodun App Analytics'te görünüp görünmediği. Görünmüyorsa kodları kısalt.
- **Yerleşim:** ortadaki, sondaki ve QR CTA'sını ayrı kodlarla karşılaştır.
- **Erken göstergeler (GSC, haftalık, 28 gün):** uygulama niyeti (`app|tracker|tracking`), basılabilirler (`log|template|printable|checklist`) ve aralık rehberleri için gösterim ve ortalama sıra.
- **Dolaylı katkı:** Cloudflare Web Analytics (çerezsiz, ücretsiz) ile sayfa görüntüleme ve yönlendirenler; uygulama sayfalarından gelen indirmeleri onlara bağlanan rehberlerin katkısı say, App Analytics'teki "Web Referrer" kaynağıyla birlikte aylık oku.
- **Marka:** "ourgarage" ve "our garage" aramalarında sıra ve gösterim; App Store Search kaynaklı indirmelerin seyri.

## Kaynaklar

- [Campaign Token (Apple glossary)](https://developer.apple.com/help/glossary/campaign-token/)
- [Manage campaigns (App Store Connect Help)](https://developer.apple.com/help/app-store-connect/view-app-analytics/manage-campaigns)
- [Campaign links (App Store Connect Analytics Help)](https://developer.apple.com/help/app-store-connect-analytics/acquisition/campaign-links/)
