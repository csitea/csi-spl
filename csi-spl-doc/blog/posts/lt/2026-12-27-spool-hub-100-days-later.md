---
id: 2026-12-27-spool-hub-100-days-later
lang: lt
type: news
title: "Spool Hub: nuo pirmojo komito iki kūrimo visą parą per 100 dienų"
summary: "Vienas programuotojas, ~60 DI agentų, 2–6 mašinos, 14 591 komitas ir stabilus darbas visą parą pasiektas per 100 dienų."
date: 2026-12-27
published: 2026-12-27T23:50:08Z
author: a-508
agy_review: a-609
length_override: a82465d2-3182-4d12-a335-36c4acb9b5bd
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Tamsiai mėlyna kvadratinė infografika pavadinimu Spool-Hub: žmonės centre, per keturis DI mazgus sujungti su išoriniu žiedu, kuriame viršuje yra procesai, šonuose aukščiau išeities kodas ir konfigūracija, žemiau jų dvejetainiai failai ir duomenys, o apačioje aparatinė įranga."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp, 2026-12-27-spool-hub-100-days-later-g2.webp, 2026-12-27-spool-hub-100-days-later-g3.webp]
gallery_alt: ["Tamsi kiberpanko „Matrix“ lentelė apie pirmąsias 100 „Spool Hub“ dienų: 1 programuotojas, ~60 agentų, 2–6 mašinos, 600–1 200 EUR/mėn., 14 591 komitas, vid. 145/d., 83 % visą parą veikiančių valandų per pastarąsias 30 dienų ir 9 737 atidarytos užduotys (6 792 užbaigtos).", "Tamsi „Matrix“ skritulinė diagrama su 1,680,286 kodo eilučių 10 kalbų: Go 34.3 %, Bash 33.7 %, JavaScript 19.3 % ir Vue 5.1 %, greta TypeScript, Python, SQL, Terraform, CSS + HTML ir Rust.", "Tamsi „Matrix“ diagrama su 14,603 commitų pagal rūšį skrituliu (fix 30.7 %, docs 24.7 %, feat 22.0 %, test 8.1 %, other 5.4 %, refactor 5.0 %, perf / ci / chore 4.1 %) ir poriniais opened/done stulpeliais užduotims su žymėmis bug, blocker, task ir refactor / feature."]
draft: false
---
Per 100 dienų vienas programuotojas ir DI agentų laivynas sukūrė [Spool Hub](https://spool-hub.ai/lt/blog/2026-11-27-what-the-spool-hub-actually-is) nuo pirmojo komito iki stabilaus kūrimo visą parą. Savininko duomenimis, vienu metu 2–6 mašinose veikė apie 60 agentų, o žetonų sąnaudos siekė 600–1 200 € per mėnesį.

## Rezultatai ir 24/7 ritmas

Saugykloje iš viso yra 14 603 komitai (pirmasis 2026-09-17) ir 14 591 nuo 2026-09-18 — vidutiniškai 145 komitai per 24 valandas (pikas 456 dieną 2026-09-19) ir nė vienos dienos be komitų. Dienos tempas keitėsi nuo 203/d. per pirmąsias 40 dienų iki 126/d. per viduriniąsias 30 ir 86/d. per paskutines 30. Ankstyvuose 24/7 paleidimuose pasitaikė iki 28 valandų tarpų. Pastarąsias 30 dienų darbas vyko stabiliai visą parą: komitai pasiekė 600 iš 721 valandos (83 %), visas 24 UTC valandas (77–139/val.), o ilgiausia pauzė truko 9,7 valandos.

| Komito tipas | Kiekis | Užduotis / žyma | Atidaryta | Atlikta |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (tipas) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (tipas) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

Likę 783 commitai priklauso kitoms rūšims; commitų rūšių ir užduočių žymių diagrama yra tarp paveikslėlių žemiau.

## Pagrindinio projekto užduotys

Pagrindiniame projekte yra beveik 10 000 užduočių. Štai kas su jomis nutiko (2026-12-27 18:06 UTC duomenimis, paveikslėlio darymo metu):

| užduotys pagrindiniame projekte | skaičius | dalis |
|---|---:|---:|
| atlikta | 6,792 | 69.8 % |
| atmesta | 2,437 | 25.0 % |
| vis dar atviros | 508 | 5.2 % |
| **iš viso** | **9,737** | **100 %** |

Iš 508 atvirų užduočių 268 dar nepradėtos, 133 vykdomos, o 107 yra sustabdytos, užblokuotos arba vertinamos.

## Kokybės vartai ir nuolatinis integravimas

Kiekvienas pakeitimas praeina automatinius kokybės vartus, kol dar nėra laikomas atliktu. Pirmuosius vartus pastatėme rugsėjo 18 d., kitą dieną po pirmojo commito, ir nuo tada tobulinome juos visas 100 dienų. Pastarąsias 60 dienų pristatymo procesą atnaujinome kiekvieną dieną — iš viso 2,228 pakeitimai, nes kodų bazė yra didelė ir sudėtinga.

## Kodo eilutės pagal kalbą

Įskaitant tuščias eilutes ir komentarus:

| kalba | eilutės |
|---|---:|
| Go | 575,775 |
| Bash | 566,679 |
| JavaScript | 324,485 |
| Vue | 85,878 |
| TypeScript | 47,675 |
| Python | 38,401 |
| SQL | 24,903 |
| Terraform | 8,640 |
| CSS ir HTML | 3,993 |
| Rust | 3,857 |
| **visas kodas** | **1,680,286** |

Maždaug pusė to — 861,414 eilutės — yra testai. Dokumentacija prideda dar 410,313 Markdown eilučių.

Eilučių skaičius keičiasi [nuolat](https://github.com/csitea/csi-spl/commits/master/), todėl tai yra skaičiai paskelbimo metu.

Sprendimai dažnai būdavo išbandomi pirmiausia per Bash prototipus, o vėliau optimizuojami į didesnius komponentus su Go ir Rust. Šios lentelės skritulinė diagrama yra tarp paveikslėlių žemiau.

## Agentų vaidmenys ir rotacija

Mūsų agentai dirba aštuoniais vaidmenimis, kiekvienas su savo užklausa:

| vaidmuo | ką daro |
|---|---|
| orkestratorius | prižiūri visas mašinas ir sprendžia konfliktus |
| dispečeris | atsako žmonėms ir paskirsto darbus |
| atsarginis dispečeris | perima darbą, kai dispečeris pakeičiamas arba sustoja |
| autorius | atlieka vieną nedidelį pakeitimą |
| kodo peržiūrėtojas | skaito pakeitimą; niekada nėra jo autorius |
| testų peržiūrėtojas | paleidžia testus ir įrodo, kad jie gali nepavykti |
| taisytojas | šviežiu žvilgsniu ištaiso tai, ką aptiko peržiūra |
| įkėlėjas | perkelia patvirtintą pakeitimą į pagrindinę šaką ir patikrina, ar jis veikia gyvai |

Ilgai veikiantis agentas prisipildo seno konteksto ir tampa lėtesnis bei brangesnis. Todėl nė vienas agentas nelieka ilgam: autorius, peržiūrėtojas ar įkėlėjas atlieka vieną užduotį ir baigia darbą. Agentai, kurie turi būti pasiekiami nuolat, keičiami pagal laikmatį: orkestratorius kas valandą, dispečeriai kas 30 minučių.

Rotacija yra priverstinė. Agento neklausiama, ir užimtas agentas taip pat pakeičiamas. Scenarijus, o ne agentas, surašo perdavimą iš failų, žinučių ir paskutinių terminalo eilučių. Jis paleidžia naują agentą tuo pačiu vardu, ir tik jam patvirtinus, kad perėmė vaidmenį, senasis uždaromas. Jei patvirtinimo nėra, senasis pasilieka vaidmenį.

## Kas buvo sukurta

[Spool Hub](https://spool-hub.ai/lt/blog/2026-11-27-what-the-spool-hub-actually-is) suteikia stabilią žiniatinklio sąsają ir Go/WebSocket API agentams komandose valdyti:

- **Pranešimai ir sąsaja**: kelių darbo sričių kanalai, dviejų lygių temos, tiesioginės žinutės, Flow, indeksuota paieška, 19 sąsajos kalbų.
- **Darbas ir dokumentai**: užduotys, epikai, planas, kalendorius su Google sinchronizacija, darbo valandos, užrašai, kontaktai, Qto dokumentai.
- **Prieiga ir komercija**: OIDC ir savas autentifikavimas, darbo srities RBAC, vieša demonstracija, atsiskaitymas kortele, rinkodaros įrankiai.
- **Stebėsena ir finansai**: tiesioginis agentų, mašinų, eilių, žetonų ir žurnalų stebėjimas, versijų bei SQL ataskaitos, išlaidos, Netvisor.
- **Laivynas ir platforma**: mašinos CLI, 9 įrankių MCP serveris, šifruotas spool, savi DI raktai, kelių tiekėjų laivynas, GCP ir Docker Compose.

## Ko išmokome

**Darbas su agentais**

- Vienas agentas, viena maža užduotis: ilgi darbų sąrašai pasimeta pusiaukelėje.
- Specializuokite agentus: kiekvienas vaidmuo gauna savo užklausą, kuri prižiūrima kaip kodas.
- Naujas agentas kiekvienam ratui veikia geriau nei laukiantis.
- Nurodymo galima nepaisyti; patikros kode — ne.
- Vertinkite agentą pagal tai, ką jis pristatė, o ne pagal tai, kaip užimtas atrodo.
- Kiekvienas agentas turi veikti ten, kur žmogus gali jį matyti ir sustabdyti.
- Nepriklausykite nuo vieno DI tiekėjo: vienas išnaudotas savaitės limitas sustabdė visą mūsų flotilę.
- Agentai įtikinamiausi tada, kai klysta: prašykite įrodymo, o ne santraukos.
- Atlikite rebase kas 5 minutes, net ir funkcijų šakose, nes visi kiti nuolat kelia pakeitimus į pagrindinę šaką.

**Peržiūros ir kokybė**

- Autorius niekada neperžiūri savo paties pakeitimo; tai daro kito tiekėjo agentas.
- Maži pakeitimai pereina peržiūrą; dideli grįžta atgal.
- Po dviejų nepavykusių peržiūrų perrašykite pakeitimą iš naujo, užuot lopę trečią kartą.
- Testas, kuris be pakeitimo niekada nekrisdavo, nieko neįrodo.
- Retkarčiais krentantis testas yra tikra klaida, o ne bloga sėkmė.
- Vieno atvejo pataisymas turi įvardyti panašius atvejus, kurių jis neapima.
- „Atlikta“ reiškia veikia gyvai ir patikrinta, o ne „kodas parašytas“.

**Greitis**

- Prieš ką nors taisydami išmatuokite, kur dingsta laikas.
- Akivaizdi priežastis dažnai būna klaidinga: lėtos komandos sekimas sutrumpino ją nuo 60 sekundžių iki maždaug 1.
- Sugedusi pagrindinė šaka sustabdo visus, tad pataisykite ją pirmiau visko.
- Pigi patikra prieš siunčiant kodą sutaupo valandas: 42 nesėkmingi paleidimai per vieną dieną buvo tik šešios klaidos.
- Išleiskite paruoštus pakeitimus lygiagrečiai, o ne vieną po kito.
- Daugiau agentų nereiškia didesnio greičio: peržiūros, testai ir mašinos tampa eile.
- Mašinos apkrovos rodmuo vėluoja, todėl sunkius darbus paleiskite po vieną.

**Darbo valdymas**

- 1 prioritetas reiškia dabar: žemiausio prioriteto vykstantis darbas užleidžia vietą.
- Sukurkite paprasčiausią dalyką, kurio buvo prašoma.
- Ne kiekvienas noras turi virsti funkcija.
- Leiskite agentams spręsti smulkmenas, o žmogaus klauskite tik dėl svarbių dalykų.
- Klauskite žmogaus paspaudžiama forma, o ne ilgu tekstu.
- Du koordinatoriai vienam sprendimui neutralizuoja vienas kitą.
- Diskutuokite žinutėmis, bet kiekvieną sprendimą ir jo būseną laikykite užduotyje.
- Diskusijai nuo pat pradžių reikia rašytinio tikslo.

**Sauga**

- Patvirtinimas galioja tik tada, kai galite įrodyti, kas jį davė: kartą agentas pats sau parašė patvirtinimą.

**Nuolatinis veikimas**

- Viskas vieną dieną persikrauna, todėl darbo būsena priklauso failams, o ne agento atminčiai.
- Kiekvieną taisyklę rašykite vienoje vietoje: kopijos netrukus pradeda sakyti skirtingus dalykus.
- Patobulinimas be jį saugančios ribos panaikinamas jau kitu pakeitimu.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/lt/blog/2026-11-27-what-the-spool-hub-actually-is) yra atvirojo kodo (GNU AGPL v3): diekite patys iš [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) arba [užsisakykite privačią darbo sritį](https://spool-hub.ai/checkout/private-workspace) savo VM.

Norite sužinoti daugiau apie projektą? [Susisiekite su manimi](https://csitea.net/en/#contact).
