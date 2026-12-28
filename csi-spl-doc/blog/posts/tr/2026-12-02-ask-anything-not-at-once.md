---
id: 2026-12-02-ask-anything-not-at-once
lang: tr
type: news
title: "spool-hub'dan her şeyi isteyebilirsiniz ama her şeyi AYNI ANDA alamazsınız: iki haftalık önceliklendirme, bir yavaşlama ve bir geri dönüş"
summary: "spool-hub günde 141 commit'ten 63'e düştü ve 17 Aralık'ta 145'e ulaştı. Bu yazı yavaşlamayı ve kuyruğu nasıl açtığımızı anlatıyor."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Koyu lacivert bir arka planda, turkuaz ve kehribar ışıkla çevrili paralel şeritlerde birçok koyu kapsül bekliyor; tek boş şeritte parlayan tek bir kapsül kemerli bir kapıya doğru ilerliyor."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Önce ölçün

Düzgün izleme ve metrikler şarttır. Çalışmamızı `master` üzerindeki commit sayısıyla ölçüyoruz. Hedefimiz, 7 günlük dönemde günde ortalama 110 commit.

| gün (UTC) | commit |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

Ortalama, 13 ile 27 Kasım arasında günde 141 commit, 4 ile 16 Aralık arasında ise günde 63 commit oldu.

Nasıl sayıyoruz: `master` üzerindeki birleştirme (merge) commit'leri hariç her commit, UTC'deki committer tarihine göre: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Bir değişikliği kim teslim ediyor

- **Şerit**: bir ajan tek bir küçük görevi yapar.
- **Dağıtıcı** ve **orkestratör**: bu ajanlar işi planlar.
- **Gözden geçiren**: bu ajan değişiklikleri `master`'a ulaşmadan önce onaylar.

## Neden yavaşladı

Makinelerimiz değişiklikleri paralel olarak teslim ediyordu ve tamamlanmış doğrulama çalıştırmaları çöpe gidiyordu. Değişiklikleri birer birer teslim etmek bunu çözdü, ama bu kez makineler bekledi.

## Önceliklendirme neden tıkandı

"PRIO-01 önce" kuralı 17 Aralık'ta geldi: öncelik 1 olan bir talep beklerken başka hiçbir talep başlamaz. Ertesi sabah, engellenmiş iki öncelik 1 talebi, kuyruktaki 53 talepten 50'sini dondurdu.

## Bugünün hilesi

18 Aralık'ta her açık talebin öncelik numarasını 1 artırdık, ama 5 yine 5 olarak kaldı. Böylece öncelik 1 onarım için boşaldı.

## Geri dönüş

17 Aralık'tan beri makinelerimiz değişiklikleri yeniden yan yana teslim ediyor. Sistemin sahibi şöyle dedi: "güzel, şimdi hız GÖRÜNÜYOR".

## Ders: iki gözden geçiren

Öncelik 1 olan bir değişiklik ya da 300 satırdan uzun bir değişiklik iki gözden geçiren alır. Biri kodu değerlendirir, diğeri testleri çalıştırır.

## Sırada: kod olarak akış

LangGraph artık teslim sürecimizi kod olarak tanımlıyor.

## Özyinelemeli kendini geliştirme

Özyinelemeli kendini geliştirme, bir sistemin kendisini geliştiren süreci geliştirmesi demektir. spool-hub tam olarak bunu yapıyor: ajanları, kendi sonraki değişikliklerini teslim eden araçları değiştiriyor.

2026-12-16T00:00Z ile 2026-12-23T00:00Z arasında `master` 782 commit aldı. Bunların 499'u teslim araçlarını, 151'i ürünü, 17'si ise her ikisini değiştirdi.

Üç sorun ölçtük:

- Bir değişiklik, `master` bu arada yeni commit'ler aldığı için 6 kez reddedildi ve her yeni doğrulama çalıştırması yaklaşık 45 dakika sürdü. İlgisiz değişiklikler artık yeni bir çalıştırmayı zorunlu kılmıyor (`db0386e3fb`). Etkisi henüz ölçülmedi.
- 24 saat içinde, bir makinedeki 141 doğrulama çalıştırmasından 37'si toplam 11,3 saat bekledi. Her çalıştırma artık yalnızca bir kez bekliyor (`1f30f2044a`). Etkisi henüz ölçülmedi.
- Dört tarayıcı testi çalıştırması gerekenden büyüktü ve 678,2 dakika runner süresi harcadı. Bir yeniden oynatmada her çalıştırma 8 yerine 1 iş gerektirdi (`76124c21a7`).

Yine de yönü hâlâ sistemin sahibi belirliyor.

Kontrol sizde kalır - ayrıntıları yapay zekâ halleder.

Spool Hub açık kaynaktır (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
