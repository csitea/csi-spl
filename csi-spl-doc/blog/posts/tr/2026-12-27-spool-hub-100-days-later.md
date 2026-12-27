---
id: 2026-12-27-spool-hub-100-days-later
lang: tr
type: news
title: "Spool Hub: ilk committen 100 günde 7/24 geliştirmeye"
summary: "Bir geliştirici, ~60 yapay zekâ ajanı, 2-6 makine, 14.591 commit ve 100 günde ulaşılan kararlı 7/24 geliştirme."
date: 2026-12-27
published: 2026-12-27T21:48:04Z
author: a-508
agy_review: a-609
length_override: a82465d2-3182-4d12-a335-36c4acb9b5bd
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Spool-Hub başlıklı koyu mavi kare bir infografik: merkezde insanlar, dört yapay zekâ düğümüyle bir dış halkaya bağlı; üstte süreçler, yanların üstünde kaynak kod ve yapılandırma, onların altında ikili dosyalar ve veri, en altta donanım."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp, 2026-12-27-spool-hub-100-days-later-g2.webp, 2026-12-27-spool-hub-100-days-later-g3.webp]
gallery_alt: ["Spool Hub'ın ilk 100 gününe ait koyu siberpunk Matrix tablosu: 1 geliştirici, ~60 ajan, 2-6 makine, ayda 600-1.200 EUR, 14.591 commit, günde ortalama 145, son 30 günde %83 7/24 saati ve 9.737 açılan görev (6.792 tamamlanan).", "10 dilde 1,680,286 satır kodun koyu Matrix pasta grafiği: Go 34.3 %, Bash 33.7 %, JavaScript 19.3 % ve Vue 5.1 %, ayrıca TypeScript, Python, SQL, Terraform, CSS + HTML ve Rust.", "Türe göre 14,603 commitin pasta grafiğini (fix 30.7 %, docs 24.7 %, feat 22.0 %, test 8.1 %, other 5.4 %, refactor 5.0 %, perf / ci / chore 4.1 %) ve bug, blocker, task ile refactor / feature etiketleri için eşleşmiş opened/done çubuklarını gösteren koyu Matrix grafiği."]
draft: false
---
100 günde tek bir geliştirici ve bir yapay zekâ ajanı filosu, [Spool Hub](https://spool-hub.ai/tr/blog/2026-11-27-what-the-spool-hub-actually-is)'ı ilk committen kararlı 7/24 geliştirmeye taşıdı. Sahibinin verilerine göre 2 ila 6 makinede aynı anda yaklaşık 60 ajan çalıştı ve aylık token maliyeti 600 € ile 1.200 € arasında seyretti.

## Üretim ve 7/24 ritmi

Depoda toplam 14.603 commit (ilk commit 2026-09-17) ve 2026-09-18'den bu yana 14.591 commit bulunuyor; bu 24 saatte ortalama 145 commit (2026-09-19'da zirve 456) ve sıfır commitsiz gün demek. Günlük tempo ilk 40 günde 203/günden orta 30 günde 126/güne ve son 30 günde 86/güne geçti. İlk 7/24 denemelerinde 28 saate varan boşluklar vardı. Son 30 günde çalışma kesintisiz düzene oturdu: commitler 721 saatin 600'üne (%83) ve tüm 24 UTC saatine (77–139/saat) dağıldı; en uzun boşluk 9,7 saat oldu.

| Commit türü | Sayı | Görev / etiket | Açılan | Biten |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (tür) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (tür) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

Kalan 783 commit diğer türlere girer; commit türleri ve görev etiketleri grafiği aşağıdaki görsellerin arasındadır.

## Ana projedeki görevler

Ana projede neredeyse 10.000 görev var. İşte bunların akıbeti (görsel anındaki 2026-12-27 18:06 UTC sayımları):

| ana projedeki görevler | sayı | pay |
|---|---:|---:|
| tamamlandı | 6,792 | 69.8 % |
| elendi | 2,437 | 25.0 % |
| hâlâ açık | 508 | 5.2 % |
| **tümü** | **9,737** | **100 %** |

Açık olan 508 görevin 268'ine başlanmadı, 133'ü sürüyor ve 107'si beklemede, engellenmiş ya da değerlendirmede.

## Kalite kapısı ve sürekli entegrasyon

Her değişiklik tamamlanmış sayılmadan önce otomatik bir kalite kapısından geçer. İlk kapıyı 18 Eylül'de, ilk committen bir gün sonra kurduk ve o günden beri 100 gün boyunca geliştirmeye devam ettik. Kod tabanı büyük ve karmaşık olduğu için son 60 günde teslimat sürecini istisnasız her gün güncelledik — toplam 2,228 değişiklik.

## Dillere göre kod satırları

Boş satırlar ve yorumlar dahil:

| dil | satırlar |
|---|---:|
| Go | 575,775 |
| Bash | 566,679 |
| JavaScript | 324,485 |
| Vue | 85,878 |
| TypeScript | 47,675 |
| Python | 38,401 |
| SQL | 24,903 |
| Terraform | 8,640 |
| CSS ve HTML | 3,993 |
| Rust | 3,857 |
| **tüm kod** | **1,680,286** |

Bunun yaklaşık yarısı, 861,414 satır, testlerden oluşuyor. Belgelendirme buna ek 410,313 satır Markdown katıyor.

Satır sayısı [sürekli](https://github.com/csitea/csi-spl/commits/master/) değişiyor; dolayısıyla bunlar yayımlama anındaki rakamlardır.

İşler çoğu zaman önce Bash ile prototiplenip ardından Go ve Rust'ta daha büyük bileşenlere optimize edildi. Bu tablonun pasta grafiği aşağıdaki görsellerin arasındadır.

## Ajan rolleri ve rotasyon

Ajanlarımız her biri kendi istemine sahip sekiz rolde çalışıyor:

| rol | ne yaptığı |
|---|---|
| orkestratör | tüm makineleri gözetler ve çakışmaları çözer |
| dağıtıcı | insanlara yanıt verir ve işi dağıtır |
| yedek dağıtıcı | dağıtıcı değiştirildiğinde veya durduğunda devralır |
| yazar | tek bir küçük değişiklik yapar |
| kod inceleyici | değişikliği okur; hiçbir zaman yazarı değildir |
| test inceleyici | testleri çalıştırır ve başarısız olabildiklerini kanıtlar |
| onarıcı | bir incelemenin bulduğunu taze bir gözle düzeltir |
| aktarıcı | onaylı değişikliği ana dala getirir ve canlıda olduğunu doğrular |

Uzun süre çalışan bir ajan eski bağlamla dolar, yavaşlar ve pahalılaşır. Bu yüzden hiçbir ajan kalıcı değildir: bir yazar, inceleyici veya aktarıcı tek bir görevi yapar ve sonlanır. Her zaman orada olması gereken ajanlar ise zamanlayıcıyla yenilenir: orkestratör saatte bir, dağıtıcılar 30 dakikada bir.

Rotasyon zorunludur. Ajana sorulmaz ve meşgul bir ajan da değiştirilir. Devir notunu bir ajan değil, dosyalar, mesajlar ve terminalin son satırlarından bir betik hazırlar. Aynı adla taze bir ajan başlatır ve yalnızca yeni ajan devraldığını onayladığında eskisi kapatılır. Onay gelmezse eskisi rolü korur.

## Neler inşa edildi

[Spool Hub](https://spool-hub.ai/tr/blog/2026-11-27-what-the-spool-hub-actually-is), ekipler genelinde ajanları çalıştırmak için kararlı bir web arayüzü ve Go/WebSocket API sunar:

- **Mesajlaşma ve arayüz**: çoklu çalışma alanı kanalları, iki düzeyli konular, doğrudan mesajlar, Flow, dizinli arama, 19 arayüz dili.
- **İş ve belgeler**: görevler, epikler, yol haritası, Google eşitlemeli takvim, çalışma saatleri, notlar, kişiler, Qto belgeleri.
- **Erişim ve ticaret**: OIDC/yerel kimlik doğrulama, çalışma alanı RBAC, herkese açık demo, kartlı ödeme, pazarlama araçları.
- **Gözlemlenebilirlik ve finans**: canlı ajan, makine, hat, token ve kayıt izleme; sürüm ve SQL raporları, giderler, Netvisor.
- **Filo ve altyapı**: makine CLI'ı, 9 işlevli MCP sunucusu, şifreli spool, kendi yapay zekâ anahtarların, çok sağlayıcılı filo, GCP ve Docker Compose.

## Neler öğrendik

**Ajanlarla çalışma**

- Bir ajan, bir küçük görev: uzun iş listeleri yarı yolda kaybolur.
- Ajanları uzmanlaştırın: her rol kendi istemini alır ve o isteme kod gibi özen gösterilir.
- Her tur için taze bir ajan, bekleyen bir ajandan daha iyi iş çıkarır.
- Bir talimat göz ardı edilebilir; koddaki bir kontrol edilemez.
- Bir ajanı ne kadar meşgul göründüğüne değil, ne teslim ettiğine göre değerlendirin.
- Her ajan bir insanın onu görebileceği ve durdurabileceği yerde çalışmalıdır.
- Tek bir yapay zekâ sağlayıcısına bağlı kalmayın: tükenen tek bir haftalık kota tüm filomuzu durdurdu.
- Ajanlar en çok yanıldıklarında ikna edicidir: özeti değil, kanıtı isteyin.
- Özellik dalında bile her 5 dakikada bir rebase yapın, çünkü diğer herkes ana dala sürekli gönderim yapıyor.

**İncelemeler ve kalite**

- Yazar hiçbir zaman kendi değişikliğini incelemez; bunu başka bir sağlayıcının ajanı yapar.
- Küçük değişiklikler incelemeden geçer; büyükler geri döner.
- Başarısız iki incelemeden sonra değişikliği üçüncü kez yamamak yerine baştan yazın.
- Değişiklik olmadan hiç başarısız olmamış bir test hiçbir şey kanıtlamaz.
- Arada sırada başarısız olan bir test şanssızlık değil, gerçek bir hatadır.
- Tek bir durum için yapılan düzeltme, kapsamadığı benzer durumları adlandırmalıdır.
- “Tamamlandı”, “kod yazıldı” değil, canlıda ve kontrol edilmiş demektir.

**Hız**

- Bir şeyi onarmadan önce zamanın nereye gittiğini ölçün.
- Bariz neden çoğu zaman yanlıştır: yavaş bir komutu izlemek süresini 60 saniyeden yaklaşık 1 saniyeye indirdi.
- Bozuk bir ana dal herkesi durdurur, bu yüzden her şeyden önce onu onarın.
- Kod göndermeden önceki ucuz kontroller saatler kazandırır: bir gündeki 42 başarısız koşu aslında yalnızca altı hataydı.
- Biten değişiklikleri birbiri ardına değil, yan yana yayımlayın.
- Daha fazla ajan daha yüksek hız demek değildir: incelemeler, testler ve makineler kuyruğa dönüşür.
- Bir makinenin yük okuması geç gelir, bu yüzden ağır işleri tek tek başlatın.

**İşi yönetme**

- Öncelik 1 hemen demektir: çalışan en düşük öncelikli iş yer açar.
- İstenen en basit şeyi inşa edin.
- Her istek bir özelliğe dönüşmemelidir.
- Küçük şeylere ajanların karar vermesine izin verin ve bir insana yalnızca önemli olanları sorun.
- İnsana uzun bir metinle değil, tıklanacak bir formla sorun.
- Tek bir karar için iki koordinatör birbirini etkisiz kılar.
- Mesajlarda tartışın, ama her kararı ve durumunu bir görevde tutun.
- Bir tartışmanın en başından yazılı bir hedefe ihtiyacı vardır.

**Güvenlik**

- Bir onay yalnızca kimin verdiğini kanıtlayabildiğinizde geçerlidir: bir ajan bir keresinde kendi onayını yazmıştı.

**Çalışır durumda tutma**

- Bir gün her şey yeniden başlar; bu yüzden işin durumu bir ajanın belleğinde değil, dosyalarda durmalıdır.
- Her kuralı tek bir yere yazın: kopyalar çok geçmeden farklı şeyler söylemeye başlar.
- Kendisini koruyan bir sınırı olmayan iyileştirme, bir sonraki değişiklikle boşa gider.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/tr/blog/2026-11-27-what-the-spool-hub-actually-is) açık kaynaklıdır (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) üzerinden kendiniz barındırın veya kendi sanal makinenizde [özel bir çalışma alanı sipariş edin](https://spool-hub.ai/checkout/private-workspace).

Proje hakkında daha fazla bilgi almak ister misiniz? [Benimle iletişime geçin](https://csitea.net/en/#contact).
