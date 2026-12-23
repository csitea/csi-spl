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

Hedef: Günde 110 commits (7 günlük ortalama).

| UTC günü | commits |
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

**Lane**(tek görev: inşa et, test et, indir, çık),**Dispatcher**(cevaplar/sıraya alır),**Orchestrator**(yerleştirir/kapatır),**Reviewer** (diğer tedarikçi; PASS yoksa, indirme yok).

## Yavaşla, don, geri dön

Paralel iniş yapan araçlar kapı yuvaları için mücadele etti ve eski kontrolleri bıraktı; seri numaralandırma bunu düzeltti, ardından kutular sıraya alındı. " PRIO-01 ilk olarak" 17 Aralık'ta indi; ertesi sabah iki bloke edilmiş öncelik-1 öğesi 50/53 sırada dondu.

18 Aralık'ta, bir işlem öncelikleri +1 artırdı (5, 5 olarak kaldı), öncelik 1'i serbest bıraktı; `do_spl_unstuck_the_queue` ( SPL-8403 ) bunu otomatikleştiriyor. 17 Aralık'tan beri, kutular sırayla boş CPU/RAM ve 5 dakikalık yeniden temel alma süreleriyle çalışıyor (17 Aralık'ta 145 commits ). Büyük değişiklikler (>300 satır veya P1 ) inceleme ve testleri bölüyor (`SPL-8408`). **İzleme → Şeritler** bunu gösteriyor.

## Özyinelemeli özgelişim

Özyinelemeli kendi kendini geliştirme, kendini geliştiren süreci iyileştirmek anlamına gelir: ajanlar filo kodunu, uyarıları, kuralları, geçitleri ve incelemeleri günceller, böylece gelecekteki değişiklikler daha hızlı ve güvenli bir şekilde uygulanır.

`origin/master` üzerinde ölçüldü (`2026-12-23T08:33Z`, 7 gün `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (%63,8) filo makinelerinde (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`) değişiklik yaptı, buna karşılık **151** (%19,3) ürün kodunda (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`) değişiklik yapıldı.

Kapalı döngüler:
- `db0386e3fb` ayrık ana hareketlerde yeniden kapılamayı atlıyor (6 ret, her biri ~45 dakika, n=1 ; sonrasında: henüz ölçülmedi).
- `1f30f2044a` parçalar arasında tek bir kapı yuvasını tutar (37/141 çalıştırma beklendi, 11,3 saat/24 saat; sonrasında: henüz ölçülmedi).
- `76124c21a7` WUI değişiklikleri olmadan tarayıcı e2e atlıyor (60 itmede 8 parçalı çalıştırmanın 4/12'si, 678,2 çalıştırıcı-dakika; sonrasında: 4 tekrar oynatılan aralık planı 1 parça).

Üretim günlük 63 adetten (4-16 Aralık) 145 adede (17 Aralık) ve 111,7 adede (16-23 Aralık) yükseldi.

Sınır: Sahip hedefleri belirler ve onaylar.

Spool Hub [Csitea Oy AB](https://csitea.net) tarafından işletilen açık kaynaklı ( GNU AGPL v3 ) bir projedir: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).
