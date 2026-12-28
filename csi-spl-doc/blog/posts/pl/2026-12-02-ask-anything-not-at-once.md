---
id: 2026-12-02-ask-anything-not-at-once
lang: pl
type: news
title: "Możesz poprosić spool-hub o wszystko, ale nie dostaniesz wszystkiego NARAZ: dwa tygodnie triażu, spowolnienie i powrót"
summary: "Spool-hub spadł ze 141 do 63 commitów dziennie, a 17 grudnia osiągnął 145. Ten wpis wyjaśnia spowolnienie i to, jak odblokowaliśmy kolejkę."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Na ciemnogranatowym tle wiele ciemnych kapsuł czeka na równoległych torach obramowanych turkusowym i bursztynowym światłem; na jedynym wolnym torze jedna świecąca kapsuła zmierza ku łukowej bramie."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Najpierw pomiar

Porządny monitoring i metryki to podstawa. Naszą pracę mierzymy liczbą commitów na `master`. Naszym celem jest średnio 110 commitów dziennie w ciągu 7 dni.

| dzień (UTC) | commity |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

Średnia wynosiła 141 commitów dziennie od 13 do 27 listopada i 63 commity dziennie od 4 do 16 grudnia.

Jak liczymy: każdy commit na `master` bez commitów scalających, według daty committera w UTC: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Kto dostarcza zmianę

- **Lane**: jeden agent wykonuje jedno małe zadanie.
- **Dispatcher** i **orchestrator**: ci agenci planują pracę.
- **Reviewer**: ten agent zatwierdza zmiany, zanim trafią na `master`.

## Dlaczego zwolniliśmy

Nasze maszyny dostarczały zmiany równolegle, a ukończone przebiegi weryfikacyjne były wyrzucane. Dostarczanie jednej zmiany naraz to naprawiło, ale maszyny czekały.

## Dlaczego triaż utknął

Reguła „najpierw PRIO-01” pojawiła się 17 grudnia: żadne inne zgłoszenie nie startuje, dopóki czeka zgłoszenie o priorytecie 1. Następnego ranka dwa zablokowane zgłoszenia o priorytecie 1 zamroziły 50 z 53 zgłoszeń w kolejce.

## Dzisiejszy trik

18 grudnia zwiększyliśmy o 1 numer priorytetu każdego otwartego zgłoszenia, ale 5 pozostało 5. Priorytet 1 był wolny dla naprawy.

## Powrót

Od 17 grudnia nasze maszyny znów dostarczają zmiany równolegle. Właściciel powiedział: „dobrze, teraz prędkość jest WIDOCZNA”.

## Lekcja: dwóch recenzentów

Zmiana o priorytecie 1 albo zmiana dłuższa niż 300 linii dostaje dwóch recenzentów. Jeden recenzent ocenia kod, a drugi uruchamia testy.

## Dalej: przepływ jako kod

LangGraph opisuje teraz nasz proces dostarczania jako kod.

## Rekurencyjne samodoskonalenie

Rekurencyjne samodoskonalenie oznacza, że system ulepsza proces, który ulepsza ten system. Spool-hub robi właśnie to: jego agenci zmieniają narzędzia, które dostarczają ich kolejne zmiany.

Od 2026-12-16T00:00Z do 2026-12-23T00:00Z `master` otrzymał 782 commity. Spośród nich 499 zmieniło narzędzia dostarczania, 151 zmieniło produkt, a 17 jedno i drugie.

Zmierzyliśmy trzy problemy:

- Jedna zmiana została odrzucona 6 razy, ponieważ na `master` pojawiły się nowsze commity, a każdy nowy przebieg weryfikacyjny trwał około 45 minut. Niepowiązane zmiany nie wymuszają już nowego przebiegu (`db0386e3fb`). Efekt nie został jeszcze zmierzony.
- W ciągu 24 godzin 37 ze 141 przebiegów weryfikacyjnych na jednej maszynie czekało łącznie 11,3 godziny. Każdy przebieg czeka teraz tylko raz (`1f30f2044a`). Efekt nie został jeszcze zmierzony.
- Cztery przebiegi testów przeglądarkowych były większe, niż trzeba, i zużyły 678,2 minuty czasu runnerów. W powtórce każdy przebieg potrzebował 1 zadania zamiast 8 (`76124c21a7`).

Mimo to kierunek nadal wyznacza właściciel.

Ty zachowujesz kontrolę - AI zajmuje się szczegółami.

Spool Hub jest open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
