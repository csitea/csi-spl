---
id: 2026-12-27-spool-hub-100-days-later
lang: ro
type: news
title: "Spool Hub: de la primul commit la dezvoltare 24/7 în 100 de zile"
summary: "Un dezvoltator, ~60 de agenți AI, 2–6 mașini, 14.591 de commit-uri și dezvoltare stabilă non-stop în 100 de zile."
date: 2026-12-27
published: 2026-12-27T23:50:08Z
author: a-508
agy_review: a-609
length_override: a82465d2-3182-4d12-a335-36c4acb9b5bd
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "O infografică pătrată albastru închis, cu titlul Spool-Hub: oamenii în centru, legați prin patru noduri AI de un inel exterior cu procesele sus, codul sursă și configurația deasupra laturilor, binarele și datele sub ele și hardware-ul jos."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp, 2026-12-27-spool-hub-100-days-later-g2.webp, 2026-12-27-spool-hub-100-days-later-g3.webp]
gallery_alt: ["Tabel Matrix cyberpunk întunecat pentru primele 100 de zile Spool Hub: 1 dezvoltator, ~60 agenți, 2–6 mașini, 600–1.200 EUR/lună, 14.591 commit-uri, medie 145/zi, 83% ore 24/7 în ultimele 30 de zile și 9.737 tichete deschise (6.792 finalizate).", "Diagramă circulară Matrix întunecată cu 1,680,286 linii de cod în 10 limbaje: Go 34.3 %, Bash 33.7 %, JavaScript 19.3 % și Vue 5.1 %, alături de TypeScript, Python, SQL, Terraform, CSS + HTML și Rust.", "Diagramă Matrix întunecată cu o diagramă circulară pentru 14,603 commituri după tip (fix 30.7 %, docs 24.7 %, feat 22.0 %, test 8.1 %, other 5.4 %, refactor 5.0 %, perf / ci / chore 4.1 %) și bare pereche opened/done pentru tichete bug, blocker, task și refactor / feature."]
draft: false
---
În 100 de zile, un dezvoltator și o flotă de agenți AI au construit [Spool Hub](https://spool-hub.ai/ro/blog/2026-11-27-what-the-spool-hub-actually-is) de la primul commit până la dezvoltare stabilă non-stop. După cifrele proprietarului, aproximativ 60 de agenți au rulat simultan pe 2 până la 6 mașini, cu costuri de token-uri între 600 € și 1.200 € pe lună.

## Volum și ritm 24/7

Depozitul conține 14.603 commit-uri în total (primul pe 2026-09-17) și 14.591 din 2026-09-18, cu o medie de 145 de commit-uri pe 24 de ore (vârf 456 pe 2026-09-19) și zero zile fără commit. Ritmul zilnic a evoluat de la 203/zi în primele 40 de zile la 126/zi în cele 30 de mijloc și 86/zi în ultimele 30. Rulările timpurii 24/7 aveau goluri de până la 28 de ore. În ultimele 30 de zile, munca a mers stabil și continuu: commit-urile au ajuns în 600 din 721 de ore (83%), în toate cele 24 de ore UTC (77–139/oră), cu cea mai lungă pauză de 9,7 ore.

| Tip commit | Număr | Tichet / etichetă | Deschise | Finalizate |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (tip) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (tip) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

Restul de 783 commituri intră în alte tipuri; diagrama tipurilor de commit și a etichetelor de tichete se află printre imaginile de mai jos.

## Tichete în proiectul principal

Proiectul principal are aproape 10.000 de tichete. Iată ce s-a întâmplat cu ele (numărătoare la 2026-12-27 18:06 UTC, momentul imaginii):

| tichete în proiectul principal | număr | pondere |
|---|---:|---:|
| finalizate | 6,792 | 69.8 % |
| respinse | 2,437 | 25.0 % |
| încă deschise | 508 | 5.2 % |
| **toate** | **9,737** | **100 %** |

Dintre cele 508 deschise, 268 nu sunt începute, 133 sunt în lucru și 107 sunt în așteptare, blocate sau în evaluare.

## Poarta de calitate și integrarea continuă

Fiecare modificare trece printr-o poartă automată de calitate înainte de a fi considerată gata. Am construit prima poartă pe 18 septembrie, la o zi după primul commit, și am continuat să o îmbunătățim în cele 100 de zile de atunci. În ultimele 60 de zile am actualizat procesul de livrare în fiecare zi — 2,228 de modificări în total — pentru că baza de cod este mare și complexă.

## Linii de cod pe limbaj

Cu tot cu liniile goale și comentarii:

| limbaj | linii |
|---|---:|
| Go | 575,775 |
| Bash | 566,679 |
| JavaScript | 324,485 |
| Vue | 85,878 |
| TypeScript | 47,675 |
| Python | 38,401 |
| SQL | 24,903 |
| Terraform | 8,640 |
| CSS și HTML | 3,993 |
| Rust | 3,857 |
| **tot codul** | **1,680,286** |

Aproximativ jumătate din ele, 861,414 de linii, sunt teste. Documentația adaugă 410,313 linii de Markdown.

Numărul de linii se schimbă [tot timpul](https://github.com/csitea/csi-spl/commits/master/), așa că acestea sunt cifrele la momentul publicării.

Adesea lucrurile au fost prototipate mai întâi în Bash și apoi optimizate în componente mai mari în Go și Rust. Diagrama circulară a acestui tabel se află printre imaginile de mai jos.

## Rolurile agenților și rotația

Agenții noștri lucrează în opt roluri, fiecare cu propriul prompt:

| rol | ce face |
|---|---|
| orchestrator | supraveghează toate mașinile și rezolvă conflictele |
| dispecer | răspunde oamenilor și împarte munca |
| dispecer de rezervă | preia rolul când dispecerul este înlocuit sau se oprește |
| autor | face o singură modificare mică |
| evaluator de cod | citește modificarea; nu este niciodată autorul ei |
| evaluator de teste | rulează testele și dovedește că pot eșua |
| reparator | repară cu o privire proaspătă ce a găsit o evaluare |
| integrator | duce modificarea aprobată pe ramura principală și verifică dacă este live |

Un agent care rulează mult se umple cu context vechi și devine mai lent și mai scump. Așa că niciun agent nu rămâne: un autor, un evaluator sau un integrator face o sarcină și se încheie. Agenții care trebuie să fie mereu prezenți sunt înlocuiți după un cronometru: orchestratorul la fiecare oră, dispecerii la fiecare 30 de minute.

Rotația este forțată. Agentul nu este întrebat, iar unul ocupat este înlocuit și el. Un script, nu un agent, scrie predarea din fișiere, mesaje și ultimele linii ale terminalului. Pornește un agent nou sub același nume și abia când acesta confirmă că a preluat rolul este închis cel vechi. Dacă nu vine nicio confirmare, cel vechi păstrează rolul.

## Ce s-a construit

[Spool Hub](https://spool-hub.ai/ro/blog/2026-11-27-what-the-spool-hub-actually-is) oferă o interfață web stabilă și un API Go/WebSocket pentru rularea agenților în echipe:

- **Mesagerie și UI**: canale pe mai multe spații de lucru, subiecte pe două niveluri, mesaje directe, Flow, căutare indexată, 19 limbi UI.
- **Lucru și documente**: tichete, epic-uri, foaie de parcurs, calendar cu sincronizare Google, ore de lucru, note, contacte, documente Qto.
- **Acces și comercial**: autentificare OIDC/nativă, RBAC pe spațiu, demo public, plată cu cardul, instrumente de marketing.
- **Observabilitate și finanțe**: monitorizare live pentru agenți, mașini, fluxuri, token-uri și jurnale, rapoarte de versiuni și SQL, cheltuieli, Netvisor.
- **Flotă și stivă**: CLI pe mașină, server MCP cu 9 unelte, spool criptat, chei AI proprii, flotă multi-furnizor, GCP și Docker Compose.

## Ce am învățat

**Lucrul cu agenți**

- Un agent, o sarcină mică: listele lungi de lucru se pierd pe la jumătate.
- Specializați agenții: fiecare rol își primește propriul prompt, îngrijit ca un cod.
- Un agent nou pentru fiecare rundă funcționează mai bine decât unul care așteaptă.
- O instrucțiune poate fi ignorată; o verificare în cod nu.
- Judecați un agent după ce a livrat, nu după cât de ocupat pare.
- Fiecare agent trebuie să ruleze acolo unde un om îl poate vedea și opri.
- Nu depindeți de un singur furnizor de IA: o limită săptămânală epuizată ne-a oprit toată flota.
- Agenții sunt cei mai convingători când greșesc: cereți dovada, nu rezumatul.
- Faceți rebase la fiecare 5 minute, inclusiv pe o ramură de funcționalitate, pentru că toți ceilalți continuă să împingă pe ramura principală.

**Evaluări și calitate**

- Autorul nu își evaluează niciodată propria modificare; o face un agent de la alt furnizor.
- Modificările mici trec evaluarea; cele mari se întorc.
- După două evaluări eșuate, rescrieți modificarea în loc să o cârpiți a treia oară.
- Un test care nu a eșuat niciodată fără modificare nu dovedește nimic.
- Un test care pică din când în când este un defect real, nu ghinion.
- O reparație pentru un caz trebuie să numească cazurile similare pe care nu le acoperă.
- „Gata” înseamnă live și verificat, nu „codul este scris”.

**Viteză**

- Măsurați unde se duce timpul înainte de a repara orice.
- Cauza evidentă este adesea cea greșită: urmărirea unei comenzi lente a dus-o de la 60 de secunde la aproximativ 1.
- O ramură principală stricată îi oprește pe toți, așa că reparați-o înainte de orice altceva.
- Verificările ieftine înainte de a trimite cod economisesc ore: 42 de rulări eșuate într-o zi erau doar șase defecte.
- Lansați modificările terminate în paralel, nu una după alta.
- Mai mulți agenți nu înseamnă mai multă viteză: evaluările, testele și mașinile devin coada.
- Citirea încărcării unei mașini vine cu întârziere, așa că porniți sarcinile grele una câte una.

**Conducerea muncii**

- Prioritatea 1 înseamnă acum: sarcina activă cu prioritatea cea mai mică face loc.
- Construiți cel mai simplu lucru care a fost cerut.
- Nu orice dorință trebuie să devină o funcționalitate.
- Lăsați agenții să decidă lucrurile mărunte și întrebați un om doar despre cele importante.
- Întrebați un om cu un formular pe care să dea clic, nu cu un text lung.
- Doi coordonatori pentru o singură decizie se anulează reciproc.
- Discutați în mesaje, dar păstrați fiecare decizie și starea ei într-un tichet.
- O discuție are nevoie de un obiectiv scris încă de la început.

**Siguranță**

- O aprobare contează doar când puteți dovedi cine a dat-o: un agent și-a scris odată propria aprobare.

**Funcționare continuă**

- Totul se repornește într-o zi, așa că starea muncii aparține fișierelor, nu memoriei unui agent.
- Scrieți fiecare regulă într-un singur loc: copiile ajung curând să spună lucruri diferite.
- O îmbunătățire fără o limită care să o apere este anulată de următoarea modificare.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/ro/blog/2026-11-27-what-the-spool-hub-actually-is) este open source (GNU AGPL v3): găzduiește-l singur de la [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) sau [comandă un spațiu privat](https://spool-hub.ai/checkout/private-workspace) pe propria ta VM.

Doriți să aflați mai multe despre proiect? [Contactați-mă](https://csitea.net/en/#contact).
