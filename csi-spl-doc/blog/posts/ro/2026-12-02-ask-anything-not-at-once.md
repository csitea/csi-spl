---
id: 2026-12-02-ask-anything-not-at-once
lang: ro
type: news
title: "Poți cere orice de la spool-hub, dar nu poți avea totul DINTR-ODATĂ: două săptămâni de triaj, o încetinire și o revenire"
summary: "Spool-hub a scăzut de la 141 la 63 de commituri pe zi și a ajuns la 145 pe 17 decembrie. Articolul explică încetinirea și cum am eliberat coada."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Pe un fundal bleumarin închis, multe capsule întunecate așteaptă pe benzi paralele mărginite de lumină turcoaz și chihlimbarie; pe singura bandă liberă, o capsulă strălucitoare se îndreaptă spre o poartă arcuită."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Mai întâi măsurăm

Monitorizarea și metricile corecte sunt obligatorii. Ne măsurăm munca după numărul de commituri pe `master`. Ținta noastră este o medie de 110 commituri pe zi, calculată pe 7 zile.

| zi (UTC) | commituri |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

Media a fost de 141 de commituri pe zi între 13 și 27 noiembrie și de 63 de commituri pe zi între 4 și 16 decembrie.

Cum numărăm: fiecare commit pe `master` fără commiturile de merge, după data committerului în UTC: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Cine livrează o schimbare

- **Lane**: un agent face o singură sarcină mică.
- **Dispatcher** și **orchestrator**: acești agenți planifică munca.
- **Reviewer**: acest agent aprobă schimbările înainte să ajungă pe `master`.

## De ce am încetinit

Mașinile noastre livrau schimbări în paralel, iar rulările de verificare deja încheiate erau aruncate. Livrarea câte unei singure schimbări a rezolvat asta, dar mașinile așteptau.

## De ce s-a blocat triajul

Regula „mai întâi PRIO-01” a apărut pe 17 decembrie: nicio altă cerere nu pornește cât timp așteaptă o cerere cu prioritatea 1. A doua zi dimineață, două cereri blocate cu prioritatea 1 au înghețat 50 din cele 53 de cereri din coadă.

## Trucul de azi

Pe 18 decembrie am adăugat 1 la numărul de prioritate al fiecărei cereri deschise, dar 5 a rămas 5. Prioritatea 1 a rămas liberă pentru reparație.

## Revenirea

Din 17 decembrie, mașinile noastre livrează din nou schimbări în paralel. Proprietarul a spus: „bine, acum viteza este VIZIBILĂ”.

## Lecția: doi revieweri

O schimbare cu prioritatea 1 sau o schimbare de peste 300 de linii primește doi revieweri. Un reviewer judecă codul, iar celălalt rulează testele.

## Următorul pas: fluxul ca cod

LangGraph descrie acum procesul nostru de livrare ca cod.

## Auto-îmbunătățire recursivă

Auto-îmbunătățirea recursivă înseamnă că un sistem îmbunătățește procesul care îmbunătățește sistemul. Spool-hub face exact asta: agenții săi schimbă uneltele care livrează următoarele lor schimbări.

Între 2026-12-16T00:00Z și 2026-12-23T00:00Z, `master` a primit 782 de commituri. Dintre acestea, 499 au schimbat uneltele de livrare, 151 au schimbat produsul, iar 17 le-au schimbat pe amândouă.

Am măsurat trei probleme:

- O schimbare a fost refuzată de 6 ori pentru că pe `master` apăruseră commituri noi, iar fiecare nouă rulare de verificare dura aproximativ 45 de minute. Schimbările fără legătură nu mai forțează o rulare nouă (`db0386e3fb`). Efectul nu este încă măsurat.
- În 24 de ore, 37 din 141 de rulări de verificare pe o singură mașină au așteptat în total 11,3 ore. Acum fiecare rulare așteaptă o singură dată (`1f30f2044a`). Efectul nu este încă măsurat.
- Patru rulări de teste de browser au fost mai mari decât era nevoie și au folosit 678,2 minute de timp de runner. Într-o reluare, fiecare rulare a avut nevoie de 1 job în loc de 8 (`76124c21a7`).

Totuși, proprietarul stabilește în continuare direcția.

Tu rămâi la control - AI-ul se ocupă de detalii.

Spool Hub este open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
