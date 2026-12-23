---
id: 2026-12-02-ask-anything-not-at-once
lang: pl
type: news
title: "Możesz poprosić spool-hub o wszystko, ale nie dostaniesz wszystkiego NARAZ ... na razie"
summary: "Spool-Hub uruchamia agentów AI 24/7, ale ograniczone maszyny i limity ustawiają pracę w kolejce priorytetów — z pełną kontrolą użytkownika."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
## Najpierw zmierz

Cel: 110 commits dziennie (średnia z 7 dni).

| dzień UTC | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18 (do 11:16) | 39 |
| 7d / 24h | 555 (**79,3/dzień**) / 159 |

Obliczone za pomocą `git rev-list --count --since=<start> --until=<end> origin/master` (bez scalania): 141/dzień (13–27 listopada), 63/dzień (4–16 grudnia).

## Kto dostarcza

**Pas**(jedno zadanie: budowa, test, lądowanie, wyjście),**Dyspozytor**(odpowiedzi/kolejki),**Orkiestrator**(umieszcza/zamyka),**Recenzent** (inny dostawca; brak PASS , brak lądowania).

## Spowolnienie, zamrożenie, powrót

Lądowniki równoległe walczyły o sloty na wrota i porzucały nieaktualne czeki; wprowadzenie nowych elementów do serii rozwiązało ten problem, a następnie ustawiono skrzynki w kolejce. „Najpierw PRIO-01 ” wylądowało 17 grudnia; następnego ranka dwa zablokowane elementy o priorytecie 1 zamrożono w kolejce 50/53.

18 grudnia jedna transakcja zwiększyła priorytety o +1 (5 pozostało na poziomie 5), zwalniając priorytet 1; `do_spl_unstuck_the_queue` ( SPL-8403 ) automatyzuje to. Od 17 grudnia skrzynki kolejno otrzymują wolne CPU/RAM i 5-minutowe rebazy (145 commits 17 grudnia). Duże zmiany (>300 wierszy lub P1 ) rozdzielają przegląd i testy (`SPL-8408`). **Monitorowanie → Ścieżki** to pokazuje.

## Rekurencyjne samodoskonalenie

Rekurencyjne samodoskonalenie oznacza udoskonalanie procesu, który udoskonala się sam: agenci aktualizują kod floty, monity, zasady, bramki i recenzje, dzięki czemu przyszłe zmiany są wprowadzane szybciej i bezpieczniej.

Zmierzone w `origin/master` (`2026-12-23T08:33Z`, 7 dni `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63,8%**) zmieniły flotę maszyn (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`), w porównaniu z **151** (**19,3%**) kodem produktu (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Pętle zamknięte:
- `db0386e3fb` pomija ponowne bramkowanie przy rozłącznych ruchach głównych (6 odmów, ~45 min każdy, n=1 ; po: jeszcze nie zmierzono).
- `1f30f2044a` zajmuje jedno gniazdo bramki w częściach (37/141 przebiegów oczekiwanych, 11,3 h/24 h; po: jeszcze nie zmierzonych).
- `76124c21a7` pomija przeglądarkę e2e bez zmian WUI (4/12 przebiegów 8-shard w 60 pchnięciach, 678,2 runner-min; po: 4 powtórzonych zakresach planu 1 shard).

Produkcja wzrosła z 63/dzień (4-16 grudnia) do 145 (17 grudnia) i 111,7/dzień (16-23 grudnia).

Limit: właściciel ustala cele i je zatwierdza.

Spool Hub jest oprogramowaniem typu open source ( GNU AGPL v3 ): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) i obsługiwanym przez [Csitea Oy AB](https://csitea.net).
