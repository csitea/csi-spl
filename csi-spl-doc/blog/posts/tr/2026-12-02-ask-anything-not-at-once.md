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
## Önce ölçüm yapın

Hedef: Günde 110 ana dal commit'i (7 günlük ortalama).

| UTC günü | taahhütler |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18 (11:16'ya kadar) | 39 |
| 7 gün / 24 saat | 555 (**79,3/gün**) / 159 |

`git rev-list --count --since=<start> --until=<end> origin/master` komutuyla sayıldı (birleştirme yok): 141/gün (13-27 Kasım), 63/gün (4-16 Aralık).

## Kim teslim ediyor

**Lane** (tek görev: inşa et, test et, iniş yap, çıkış yap), **Dispatcher** (cevaplar/sıraya alır), **Orchestrator** (yerleştirir/kapatır), **Reviewer** (diğer tedarikçi; PASS yoksa iniş yok).

Yavaşla, don, geri dön

Paralel iniş yapan araçlar geçit yuvaları için mücadele etti ve eski kontrolleri attı; seri numaralandırma bunu düzeltti, ardından kutuları sıraya aldı. 17 Aralık'ta "PRIO-01 first" daha düşük öncelikli işlemleri bloke ederek sıraya alınmış 53 öğeden 50'sini dondurdu.

Bir işlem, açık öncelikleri +1 artırdı (5'i 5'te tutarak), öncelik 1'i serbest bıraktı; `do_spl_unstuck_the_queue` (SPL-8403) bunu otomatikleştiriyor. Kutular artık sırayla geliyor, boş CPU/RAM gerektiriyor ve her 5 dakikada bir yeniden temel alıyor - 17 Aralık'ta 145 commit'e ulaşıldı. Büyük değişiklikler (>300 satır veya P1) kod incelemesini ve testleri bölecek ( `SPL-8408` ). **İzleme → Şeritler** kuyruğu gösteriyor.

## Özyinelemeli özgelişim

Özyinelemeli kendi kendini geliştirme, bir sistemin kendisini geliştiren süreci iyileştirmesi anlamına gelir: ajanlar, filonun kodunu, uyarılarını, kurallarını, geçitlerini ve inceleme akışını değiştirir, böylece daha sonraki değişiklikler daha hızlı ve güvenli bir şekilde uygulanır.

`origin/master` üzerinde `2026-12-23T08:33Z` tarihinde 7 gün boyunca ( `2026-12-16` - `2026-12-23` , `git rev-list --no-merges --count` ) yapılan ölçümlere göre: **782 commit'ten 499'u (%63,8) filo makinelerinde ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ) değişiklik yaparken, ürün kodunda ( `csi-spl-api/` , `csi-spl-wui/`, `csi-spl-wui/` `csi-spl-rdb/` ) 151 (%19,3) değişiklik yapılmıştır. Kapalı döngüler: `db0386e3fb` araya giren commit'ler aynı yolu paylaşmadığında yeniden kapılamayı atlar; `1f30f2044a` parçalar arasında bir kapı yuvasını tutar; `76124c21a7` WUI girişlerine dokunulmadığında tarayıcı uçtan uca şifrelemeyi atlar. Çıktı, 4-16 Aralık tarihleri arasında günde 63'ten 17 Aralık'ta 145'e ve 16-23 Aralık tarihleri arasında günde 111,7'ye yükseldi.

Sınırlama: Sistem hedeflerini kendisi seçmez; sahibi yönü belirler ve onaylar.

Spool Hub, [Csitea Oy AB ](https://csitea.net) tarafından işletilen açık kaynaklı (GNU AGPL v3) bir yazılımdır: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) .
