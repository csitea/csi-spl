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

Cel: 110 zatwierdzeń pliku głównego dziennie (średnia z 7 dni).

| dzień UTC | zatwierdzenia |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18 (do 11:16) | 39 |
| 7d / 24h | 555 (**79,3/dzień**) / 159 |

Obliczone za pomocą polecenia `git rev-list --count --since=<start> --until=<end> origin/master` (bez scalania): 141/dzień (13–27 listopada), 63/dzień (4–16 grudnia).

## Kto dostarcza

**Pas** (jedno zadanie: budowa, test, lądowanie, wyjście), **Dyspozytor** (odpowiedzi/kolejki), **Orkiestrator** (umieszcza/zamyka), **Recenzent** (inny dostawca; brak PASS, brak lądowania).

## Spowolnienie, zamrożenie, powrót

Lądowniki równoległe walczyły o sloty bramek i odrzucały nieaktualne czeki; serializacja rozwiązała ten problem, a następnie umieściła skrzynki w kolejce. 17 grudnia „PRIO-01 first” zablokowało niższe priorytety, zamrażając 50 z 53 elementów w kolejce.

Jedna transakcja zwiększyła otwarte priorytety o +1 (utrzymując 5 na poziomie 5), zwalniając priorytet 1; `do_spl_unstuck_the_queue` (SPL-8403) automatyzuje to. Pudełka lądują teraz po kolei, wymagają wolnego procesora/pamięci RAM i są rebazowane co 5 minut — osiągając 145 zatwierdzeń 17 grudnia. Duże zmiany (powyżej 300 wierszy lub P1) spowodują rozdzielenie przeglądu kodu i testów ( `SPL-8408` ). **Monitorowanie → Ścieżki** pokazuje kolejkę.

## Rekurencyjne samodoskonalenie

Rekurencyjne samodoskonalenie oznacza, że system udoskonala proces, który go udoskonala: agenci zmieniają kod floty, monity, reguły, bramki i przeglądają przepływ, tak aby późniejsze zmiany były wprowadzane szybciej i bezpieczniej.

Pomiary wykonano w `origin/master` o godzinie `2026-12-23T08:33Z` w ciągu 7 dni (od `2026-12-16` do `2026-12-23` , `git rev-list --no-merges --count` ): **499 z 782** zatwierdzeń (**63,8%**) zmieniło maszyny floty ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ), w porównaniu z **151** (**19,3%**) dla kodu produktu ( `csi-spl-api/` , `csi-spl-wui/` , `csi-spl-rdb/` ). Pętle zamknięte: `db0386e3fb` pomija ponowne bramkowanie, gdy interweniujące zatwierdzenia nie współdzielą ścieżki; `1f30f2044a` zajmuje jeden slot bramki w częściach; `76124c21a7` pomija e2e przeglądarki, gdy dane wejściowe WUI pozostają nietknięte. Dane wyjściowe zostały przywrócone z 63/dzień (4-16 grudnia) do 145 17 grudnia i 111,7/dzień w okresie 16-23 grudnia.

Granica: system nie wybiera swoich celów; właściciel wyznacza kierunek i go zatwierdza.

Spool Hub jest oprogramowaniem typu open source (GNU AGPL v3): [github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) , obsługiwanym przez [Csitea Oy AB ](https://csitea.net) .
