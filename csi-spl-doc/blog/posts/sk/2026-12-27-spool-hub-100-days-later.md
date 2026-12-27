---
id: 2026-12-27-spool-hub-100-days-later
lang: sk
type: news
title: "Spool Hub: od prvého commitu k nepretržitému vývoju za 100 dní"
summary: "Jeden vývojár, ~60 AI agentov, 2–6 strojov, 14 591 commitov a stabilný vývoj 24/7 dosiahnutý za 100 dní."
date: 2026-12-27
published: 2026-12-27T23:50:08Z
author: a-508
agy_review: a-609
length_override: a82465d2-3182-4d12-a335-36c4acb9b5bd
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Tmavomodrá štvorcová infografika s nadpisom Spool-Hub: ľudia v strede, spojení štyrmi uzlami AI s vonkajším prstencom, kde sú hore procesy, nad bočnými stranami zdrojový kód a konfigurácia, pod nimi binárne súbory a dáta a dole hardvér."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp, 2026-12-27-spool-hub-100-days-later-g2.webp, 2026-12-27-spool-hub-100-days-later-g3.webp]
gallery_alt: ["Tmavá kyberpunková Matrix tabuľka prvých 100 dní Spool Hub: 1 vývojár, ~60 agentov, 2–6 strojov, 600–1 200 EUR/mesiac, 14 591 commitov, priemer 145/deň, 83 % hodín 24/7 za posledných 30 dní a 9 737 otvorených úloh (6 792 hotových).", "Tmavý koláčový graf Matrix pre 1,680,286 riadkov kódu v 10 jazykoch: Go 34.3 %, Bash 33.7 %, JavaScript 19.3 % a Vue 5.1 %, popri TypeScript, Python, SQL, Terraform, CSS + HTML a Rust.", "Tmavý graf Matrix zobrazujúci koláčový graf 14,603 commitov podľa druhu (fix 30.7 %, docs 24.7 %, feat 22.0 %, test 8.1 %, other 5.4 %, refactor 5.0 %, perf / ci / chore 4.1 %) a párové stĺpce opened/done pre úlohy so štítkami bug, blocker, task a refactor / feature."]
draft: false
---
Za 100 dní jeden vývojár a flotila AI agentov vybudovali [Spool Hub](https://spool-hub.ai/sk/blog/2026-11-27-what-the-spool-hub-actually-is) od prvého commitu po stabilný vývoj 24/7. Podľa údajov vlastníka bežalo naraz približne 60 agentov na 2 až 6 strojoch pri nákladoch na tokeny 600 až 1 200 € mesačne.

## Výkon a rytmus 24/7

Repozitár obsahuje spolu 14 603 commitov (prvý 2026-09-17) a 14 591 od 2026-09-18, v priemere 145 commitov za 24 hodín (maximum 456 dňa 2026-09-19) s nulou dní bez commitu. Denné tempo prešlo z 203/deň v prvých 40 dňoch na 126/deň v stredných 30 a 86/deň v posledných 30. Skoré behy 24/7 mali medzery až 28 hodín. Za posledných 30 dní práca bežala stabilne nepretržite: commity prišli v 600 zo 721 hodín (83 %), vo všetkých 24 UTC hodinách (77–139/hod.), s najdlhšou pauzou 9,7 hodiny.

| Typ commitu | Počet | Úloha / štítok | Otvorené | Hotové |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (typ) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (typ) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

Zvyšných 783 commitov patrí medzi iné druhy; graf druhov commitov a štítkov úloh sa nachádza medzi obrázkami nižšie.

## Úlohy v hlavnom projekte

Hlavný projekt má takmer 10 000 úloh. Tu je, čo sa s nimi stalo (počty k 2026-12-27 18:06 UTC, v čase vyhotovenia snímky):

| úlohy v hlavnom projekte | počet | podiel |
|---|---:|---:|
| hotové | 6,792 | 69.8 % |
| zahodené | 2,437 | 25.0 % |
| stále otvorené | 508 | 5.2 % |
| **všetky** | **9,737** | **100 %** |

Z 508 otvorených úloh nie je 268 ešte začatých, 133 je rozpracovaných a 107 je pozastavených, zablokovaných alebo v hodnotení.

## Brána kvality a priebežná integrácia

Každá zmena prejde automatickou bránou kvality, kým sa počíta ako hotová. Prvú bránu sme postavili 18. septembra, deň po prvom commite, a celých 100 dní ju priebežne vylepšujeme. Za posledných 60 dní sme doručovací proces upravovali každý jeden deň — spolu 2,228 zmien, pretože kódová základňa je veľká a zložitá.

## Riadky kódu podľa jazyka

Vrátane prázdnych riadkov a komentárov:

| jazyk | riadky |
|---|---:|
| Go | 575,775 |
| Bash | 566,679 |
| JavaScript | 324,485 |
| Vue | 85,878 |
| TypeScript | 47,675 |
| Python | 38,401 |
| SQL | 24,903 |
| Terraform | 8,640 |
| CSS a HTML | 3,993 |
| Rust | 3,857 |
| **všetok kód** | **1,680,286** |

Približne polovicu z toho, 861,414 riadkov, tvoria testy. Dokumentácia pridáva ďalších 410,313 riadkov v Markdowne.

Počet riadkov sa mení [neustále](https://github.com/csitea/csi-spl/commits/master/), takže ide o čísla v čase publikovania.

Veci sa často najprv prototypovali v Bashi a potom optimalizovali do väčších komponentov v Go a Ruste. Koláčový graf k tejto tabuľke je medzi obrázkami nižšie.

## Roly agentov a rotácia

Naši agenti pracujú v ôsmich rolách, každá s vlastným promptom:

| rola | čo robí |
|---|---|
| orchestrátor | dohliada na všetky stroje a urovnáva konflikty |
| dispečer | odpovedá ľuďom a prideľuje prácu |
| záložný dispečer | preberá rolu, keď je dispečer nahradený alebo sa zastaví |
| autor | urobí jednu malú zmenu |
| recenzent kódu | číta zmenu; nikdy nie je jej autorom |
| recenzent testov | spúšťa testy a dokazuje, že vedia zlyhať |
| opravár | čerstvým pohľadom opraví to, čo našla recenzia |
| nasadzovač | prenáša schválenú zmenu do hlavnej vetvy a overuje, že beží naživo |

Agent, ktorý beží dlho, sa naplní starým kontextom a stáva sa pomalším a drahším. Preto žiadny agent nezostáva: autor, recenzent či nasadzovač urobí jednu úlohu a skončí. Agenti, ktorí tam musia byť vždy, sa vymieňajú podľa časovača: orchestrátor každú hodinu, dispečeri každých 30 minút.

Rotácia je vynútená. Agenta sa nepýtame a vymení sa aj zaneprázdnený agent. Skript, nie agent, zapíše odovzdanie zo súborov, správ a posledných riadkov terminálu. Spustí čerstvého agenta pod rovnakým menom a až keď ten potvrdí, že rolu prevzal, starý sa uzavrie. Ak potvrdenie nepríde, starý si rolu ponechá.

## Čo vzniklo

[Spool Hub](https://spool-hub.ai/sk/blog/2026-11-27-what-the-spool-hub-actually-is) prináša stabilné webové rozhranie a Go/WebSocket API na prevádzku agentov v tímoch:

- **Správy a UI**: kanály viacerých pracovných priestorov, dvojúrovňové témy, priame správy, Flow, indexované vyhľadávanie, 19 jazykov rozhrania.
- **Práca a dokumenty**: úlohy, epiky, plán, kalendár so synchronizáciou Google, pracovný čas, poznámky, kontakty, dokumenty Qto.
- **Prístup a obchod**: OIDC/natívne prihlásenie, RBAC priestoru, verejné demo, platba kartou, marketingové nástroje.
- **Pozorovateľnosť a financie**: živé sledovanie agentov, strojov, prúdov, tokenov a logov, prehľady verzií a SQL, výdavky, Netvisor.
- **Flotila a stack**: CLI stroja, MCP server s 9 nástrojmi, šifrovaný spool, vlastné AI kľúče, flotila viacerých dodávateľov, GCP a Docker Compose.

## Čo sme sa naučili

**Práca s agentmi**

- Jeden agent, jedna malá úloha: dlhé zoznamy práce sa stratia v polovici cesty.
- Špecializujte agentov: každá rola dostane vlastný prompt a stará sa oň ako o kód.
- Čerstvý agent pre každé kolo funguje lepšie než ten, ktorý čaká.
- Pokyn možno odignorovať; kontrolu v kóde nie.
- Posudzujte agenta podľa toho, čo dodal, nie podľa toho, ako zaneprázdnene vyzerá.
- Každý agent musí bežať tam, kde ho človek môže vidieť a zastaviť.
- Nespoliehajte sa na jedného poskytovateľa AI: jeden vyčerpaný týždenný limit zastavil celú našu flotilu.
- Agenti sú najpresvedčivejší vtedy, keď sa mýlia: žiadajte dôkaz, nie zhrnutie.
- Robte rebase každých 5 minút, aj na funkčných vetvách, pretože všetci ostatní neustále tlačia do hlavnej vetvy.

**Recenzie a kvalita**

- Autor nikdy nerecenzuje vlastnú zmenu; robí to agent iného poskytovateľa.
- Malé zmeny prejdú recenziou; veľké sa vracajú späť.
- Po dvoch neúspešných recenziách zmenu prepíšte nanovo, namiesto toho, aby ste ju plátali tretíkrát.
- Test, ktorý bez zmeny nikdy nezlyhal, nič nedokazuje.
- Test, ktorý občas zlyhá, je skutočná chyba, nie smola.
- Oprava jedného prípadu musí pomenovať podobné prípady, ktoré nepokrýva.
- „Hotovo“ znamená naživo a overené, nie „kód je napísaný“.

**Rýchlosť**

- Zmerajte, kam odchádza čas, skôr než čokoľvek opravíte.
- Zrejmá príčina býva často nesprávna: sledovanie pomalého príkazu ho skrátilo zo 60 sekúnd na približne 1.
- Pokazená hlavná vetva zastaví všetkých, preto ju opravte skôr než čokoľvek iné.
- Lacné kontroly pred odoslaním kódu šetria hodiny: 42 neúspešných behov za jeden deň bolo len šesť chýb.
- Vydávajte hotové zmeny súbežne vedľa seba, nie jednu po druhej.
- Viac agentov neznamená vyššiu rýchlosť: recenzie, testy a stroje sa stanú radom.
- Údaj o zaťažení stroja prichádza neskoro, takže ťažké úlohy spúšťajte po jednej.

**Vedenie práce**

- Priorita 1 znamená teraz: najnižšia bežiaca úloha uvoľní miesto.
- Postavte tú najjednoduchšiu vec, o akú sa žiadalo.
- Nie každé želanie sa má stať funkciou.
- Nechajte agentov rozhodovať o drobnostiach a človeka sa pýtajte len na dôležité veci.
- Pýtajte sa človeka formulárom na kliknutie, nie dlhým textom.
- Dvaja koordinátori pre jedno rozhodnutie sa navzájom rušia.
- Diskutujte v správach, ale každé rozhodnutie a jeho stav držte v úlohe.
- Diskusia potrebuje od začiatku písomne stanovený cieľ.

**Bezpečnosť**

- Schválenie platí iba vtedy, keď viete dokázať, kto ho dal: jeden agent si raz napísal vlastné.

**Udržiavanie v chode**

- Všetko sa jedného dňa reštartuje, preto stav práce patrí do súborov, nie do pamäte agenta.
- Píšte každé pravidlo na jedno miesto: kópie čoskoro začnú hovoriť rôzne veci.
- Zlepšenie bez limitu, ktorý ho stráži, zruší hneď ďalšia zmena.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/sk/blog/2026-11-27-what-the-spool-hub-actually-is) je open source (GNU AGPL v3): prevádzkujte ho sami z [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) alebo si [objednajte súkromný pracovný priestor](https://spool-hub.ai/checkout/private-workspace) na vlastnej VM.

Chcete sa o projekte dozvedieť viac? [Kontaktujte ma](https://csitea.net/en/#contact).
