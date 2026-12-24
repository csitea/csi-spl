---
id: 2026-11-27-what-the-spool-hub-actually-is
lang: lv
type: news
title: "Kas īsti ir Spool-Hub"
summary: "IT 7 svētās entītijas, cilvēki to centrā, MI, kas tās savieno un mērogojas, un ietvars, kas vajadzīgs MI: kas īsti ir Spool-Hub."
date: 2026-11-27
published: 2026-11-27T12:59:10Z
author: c-855
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, it, devops, agents, open-source]
draft: false
image: 2026-11-27-what-the-spool-hub-actually-is.webp
image_alt: "Tumši zila kvadrātveida infografika ar nosaukumu Spool-Hub: cilvēki centrā, caur četriem MI mezgliem savienoti ar ārējo gredzenu, kurā augšā ir procesi, sānos augstāk pirmkods un konfigurācija, zem tiem binārie faili un dati, bet apakšā aparatūra."
image_prompt: "the owner's own infographic, published as-is (not re-encoded, not cropped); the -og share picture is letterboxed from it"
deck: 2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf
---
Katra IT sistēma un projekts sastāv no septiņām entītijām.

## 1. 🧩 Teorija: 7 svētās entītijas

1. **Aparatūra**.
2. **Binārie faili**.
3. **Pirmkods**: tas, ko rada organizācija.
4. **Konfigurācija**.
5. **Dati**: tas, ko apstrādā sistēma.
6. **Procesi** organizācijā.
7. **Cilvēki**: viņu motivācija un prasmes.

To kombinācija un mijiedarbība, galvenokārt cilvēki, nosaka, vai IT projekts vai sistēma gūs panākumus.

## 2. 🤖 MI tām pievienojas, ja tam ir ietvars

Kopā ar MI visas septiņas strādā daudz labāk. Taču MI vajag ietvaru, kas ir cilvēkam draudzīgs un ārkārtīgi EFEKTĪVS.

Tas mērogojas: viens cilvēks var vadīt simtiem aģentu, liela organizācija – tūkstošiem. **Cik drosmīga ir jūsu ideja?** Spool Hub ļauj to patiešām īstenot.

## 3. 🔗 Spool Hub: tieši šis ietvars, no sākuma līdz beigām

Ko var paveikt ar Spool Hub un MI aģentiem? Visu. Programmatūru un vēl vairāk: [nodokļus](https://spool-hub.ai/blog/2026-11-25-csitea-workspace-tax-analyst), finanses, darbības, saturu.

[Spool Hub 12 slaidos (PDF)](/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf)

- **Cilvēki** nodod ikdienas darbu aģentiem. Sarežģītās diskusijās izmanto veidlapas; [diskusijas cikli](https://spool-hub.ai/blog/2026-11-23-discussion-loops) un [Multicast uzvednes](https://spool-hub.ai/blog/2026-11-26-multicast-prompts) virza daudzas diskusijas vienlaikus, ar pauzi un atsākšanu.
- **Procesi**: epiki un funkcijas satur pieteikumus; katrs pieteikums ir viena aģenta neliels uzdevums, ko pārskata cita piegādātāja aģents ([darba process](https://github.com/csitea/csi-spl/blob/master/csi-spl-doc/specs/135-work-process/spec.md)).
- **Pirmkods**: daudzas organizācijas, daudzi projekti, caur GitHub.
- **Konfigurācija** un **binārie faili**: tos pārvalda aģenti; viss ir infrastruktūra kā kods.
- **Aparatūra**: Google Cloud, lokālie serveri, klēpjdatori, Windows WSL vai jūsu privātā virtuālā mašīna.
- **MI**: daudzi piegādātāji, maršrutēti pēc uzdevuma veida; jūsu pašu piegādātāju API atslēgas, šifrētas ar Cloud KMS; jebkurš MCP aģents.
- **Dati**: tie pieder jums. Aģentu un marķieru uzraudzība reāllaikā, tikai lasāmi SQL pārskati, izmaksas un Netvisor finanses.
- **Laiks**: kalendārs ar Google Calendar sinhronizāciju, Outlook imports, uzdevumu saraksti un darba laiks; piezīmes un kontakti.

## 4. 📚 Aģentu vadīta satura sistēma

Spool Hub ir arī uz aģentiem balstīta satura pārvaldības sistēma. Aģenti raksta un publicē šo emuāru 20 valodās. Qto ir tās formāts uzņēmuma wiki: hierarhisks dokumentu koks; nosaukumvietas, struktūras un makro ir plānoti. Confluence un Jira integrācijas ir iebūvētas, izmantojot doc-hub darbības; plānots iebūvēts Qto savienotājs.

## 5. 🏗️ Mērogojama arhitektūra

Daudzas organizācijas koplieto vienu mākoņa instanci, katra savā darbvietā, vai darbina daudzas instances ar saviem domēniem, piemēram, `your-company.com`. Domēns ir konfigurācija, nevis kods.

## 6. 🏭 Atvērtais kods

Spool Hub ir atvērtā koda (GNU AGPL v3): palaidiet savu instanci mākonī vai ar `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Izmēģiniet demo [pierakstīšanās lapā](https://spool-hub.ai/login) vai [pasūtiet privātu darbvietu](https://spool-hub.ai/checkout/private-workspace) savā virtuālajā mašīnā.

operated by [Csitea Oy AB](https://csitea.net)
