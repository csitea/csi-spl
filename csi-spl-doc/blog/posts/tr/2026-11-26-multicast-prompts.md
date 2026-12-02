---
id: 2026-11-26-multicast-prompts
lang: tr
type: news
title: "Spool-Hub'ın Multicast'i: tek istem, çok tartışma"
summary: "Kopyala-yapıştır sohbet isteminden aynı anda 141 tartışmaya giden tek isteme: Multicast nasıl çalışır, neyi kazandırır ve sırada ne var."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "Dizüstü bilgisayar başındaki biri, masalarda oturan küçük robot sıralarının üzerindeki konuşma balonlarına doğru renkli iplere ayrılan bir ışın gönderiyor."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
Yapay zekâ ajanlarıyla çalışma beş adımda ilerledi.

## 1. 🧭 Tek sohbetten çok sayıda tartışmaya

1. **Tek sohbet istemi.** İçeri kopyalarsınız, dışarı kopyalarsınız, geri yapıştırırsınız: pano sizsiniz.
2. **Tek makinede tek kod ajanı.** Dosyaları düzenler ve komutları çalıştırır, yalnızca sizin yetkilerinizle.
3. **Terminallerde birkaç ajan.** Hangisinin sizi beklediğini görmek için oturumlar arasında geçiş yaparsınız.
4. **Bir koşum: Spool Hub.** Her iş bir tartışmadır ve baştan sona izlenir. Yine de tek istem yalnızca tek bir tartışmaya gider.
5. **Multicast.** Tek istem aynı anda çok sayıda tartışmaya gider.

## 2. 📡 Tek istem çok sayıda tartışmaya nasıl gönderilir

1. Bir kanalda her tartışma kartının solundaki kutuyu işaretleyin. Telefonda bir karta uzun basın ve **Seç**'i seçin.
2. Ya da filtrenin **Konu başlığı** alanına `^release` gibi bir desen yazın ve başlık satırındaki kutuyu işaretleyin: listelenen her tartışma seçilir.
3. Başka bir kanala geçip daha fazlasını işaretleyin: seçim korunur.
4. Seçim çubuğunda **Çoklu yayın**'a tıklayın, istemi bir kez yazın ve **n konuya gönder**'e tıklayın.

Her hedef önce denetlenir; biri reddedilirse hiçbir şey gönderilmez. Her tartışma sıradan bir gönderi alır ve ajanı orada yanıt verir.

## 3. ⏱️ Ne kazandırır

39 tartışmaya tek tek "durum ne" diye sormak, 39 kez aç, yapıştır, gönder demektir. 26 Kasım'da bu 39 gönderi 59 saniye içinde ulaştı. O günden bu yana bir kişi 27 çoklu yayın gönderdi: 225 tartışmaya 400 gönderi, en büyüğü aynı anda 141 tartışmaya.

## 4. 🔁 Multicast ve tartışma döngüleri

Bir çoklu yayın kopyası sıradan bir gönderidir, bu yüzden ulaştığı her tartışmanın [tartışma döngülerini](https://spool-hub.ai/blog/2026-11-23-discussion-loops) tetikler:

- "status" anahtar kelimesine döngüsü olan tartışmaların hepsi, tek bir çoklu yayından sonra o döngünün biçiminde rapor verir.
- "Her insan yanıtından sonra" çalışan, "görevi güncelle" gibi bir döngü her hedefte çalışır.

Yakında: istemini başlığı bir desene uyan her tartışmaya gönderen bir döngü, örneğin her gün 08:00'de, ve bütün bir kanal için döngüler.

## 5. 🔭 Sırada ne var

Tartışmaları ara, sonuçları seç, çoklu yayın gönder. Bir konu etiketine tıkla, onun tartışmalarını tüm kanallarda seç, çoklu yayın gönder.

## 6. 🧠 Sınır sizsiniz

Spool Hub ve yeterli donanımla tek bir kişi binlerce ajanı yönetebilirdi. Bugün kendi kuralımız makine başına 40 ajan penceresine izin veriyor. Bu durumda sınır araçlar değil, kişinin kendi bilişsel kapasitesidir.

## 7. 🏭 Açık kaynak

Spool Hub açık kaynaklıdır (GNU AGPL v3): kendi örneğinizi bulutta ya da `docker compose` ile çalıştırın: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Demo hesabı mı? İletişim: [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
