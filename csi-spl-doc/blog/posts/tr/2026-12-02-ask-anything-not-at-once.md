---
id: 2026-12-02-ask-anything-not-at-once
lang: tr
type: news
title: "spool-hub'dan her şeyi isteyebilirsiniz, ama her şeye AYNI ANDA sahip olamazsınız ... şimdilik"
summary: "Spool-Hub yapay zekâ ajanlarını 7/24 çalıştırır, ancak sınırlı makineler ve kotalar işleri öncelik kuyruğuna sokar — tam kullanıcı kontrolüyle."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
Spool-Hub donanımı sürekli verimli tutmak için yapay zekâ ajanlarını 7/24 çalıştırır—son kullanıcı tam kontrolde kalarak.

Canlı **Tartışma döngüleri** (8.000 karakterlik istemler, 11 tetikleyici, saatlik/günlük planlar, saatte 12 çalışma) ve geri çekilmeli, titreşimli WebSocket süreleri (4–5 dk) talebi dengeler; **Zamanlanmış görevler** için depo ve sabit eylemler hazır (yapay zekâ, cron, arayüz planlanıyor). Talep sınırlı makineleri ve kotaları aştığından işler kuyruğa girer—şimdilik.

## 1. 📬 Gönderiden bölünmüş işe

**Dağıtım kiralaması sahibi** gönderileri üstlenir (3 dk hedef, 5 dk sonra ertelenmiş alım), yanıtlar veya bir hattı kuyruğa alır ve konuyu yönetir. **Orkestratör** karar verir, hatları yerleştirir/döndürür, işleri kapatır ve kısıtlı üretim adımlarını yürütür. İş bir **epik**, **git spesifikasyonu** ve **hat başına bir konu** olarak bölünür (epik/spesifikasyon olmadan konu açılmaz; tek küçük görev/worktree).

## 2. 🚦 Kuyruk, yük, kotalar ve çalışma alanları

İstekler **(1) tartışma önceliği (`1`–`5`, varsayılan `3`)**, **(2) sınıf** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) ve **(3) bekleme süresi** ile sıralanır.

Hatlar, **çekirdek yük hedefi** (CI yoğun makineler daha az alır), **40 ajan penceresi**, **çalışma alanı başına günlük dinamik yük dağıtımı** ve **haftalık sağlayıcı kotaları** (varsayılan %90; grok/inceleme %95; **2 başarısız deneme** sonrası yedek) altında sağlıklı makinelerde başlar. Yardımcılar üst önceliği izler (`3,2,1,0,0`); P1 öncelikli kesme tanımlandı, henüz bağlanmadı.

## 3. 🌙 Gece yeniden düzenleme, gündüz hızlı özellikler

Yeniden düzenleme ve hata giderme sürekli sürer; gündüz donanımının özellikleri hızla geliştirip doğrulayıp yayınlaması için yeniden düzenleme gece çalışır. 24 saatlik bantlar: **%20–30 yeniden düzenleme, %20–30 hata, %40–100 özellik**; gündüz (07:00–20:00 `Europe/Berlin`): **%10–20/%15–20/%60+** artı hafta içi yeniden düzenleme duraklatması (08:00–20:00); gece (20:00–07:00): **%40–60 yeniden düzenleme, %30–40 hata**.

## 4. 🎛️ Duraklat, diss ve arşivle

**Duraklat** yanıtları durdurur, kuyruktaki istekleri tutar, tamamlanmamış işi kaydeder, konuları `onhold` yapar ve **Sürdür** gelene dek hatları boşaltır; `diss` konuları iptal eder; **Arşivle** açık konuları `diss` işaretleyip hatları boşaltır. Üretim dağıtımları insan GO onayı bekler.

## 5. 👀 Hatlar sekmesinden yönlendirme

**İzleme → Hatlar** (`Durum = Kuyrukta`) **Tartışma**, **Konular**, **`sıra`** (`n/total`) ve **`1`–`5` öncelik** gösterir (öncelik ve `sıra` ile sıralı). Kaydetmek kuyruğu anında yeniden okur (`"Öncelik 2 kaydedildi; kuyruk yeniden okunuyor"`). Öncelik olmazsa yapay zekâ karar verir—orkestratör/dağıtıcı bağlam pencerelerini doldurup sonuç almadan token yakar.

## 6. ⏳ İyi düzenlenmiş bir zaman makinesi

Spool-Hub iyi düzenlenmiş bir zaman makinesine dönüşür: istediğiniz her şeyi yazın, sonra isteklerinizin teslimini yönetmek için tartışmaları ve konuları izleyip önceliklendirin—kişisel bir ilkeyle:

01. hayal kurmak
02. ne istediğini bilmek
03. bunu gerçekten istemek
04. kendini adamak, zaman ve para yatırmak
05. nasıl yapılacağını bilmek
06. bunu yapabilmek
07. gerçekten yapmak
08. yaptığından pişman olmamak
09. yoluna devam etmek

## 🎯 Sonuç

Kontrol sizde kalır—ayrıntıları yapay zekâ halleder.

Spool Hub açık kaynaklıdır (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
