---
id: 2026-11-27-what-the-spool-hub-actually-is
lang: lt
type: news
title: "Kas iš tikrųjų yra Spool-Hub"
summary: "7 šventos IT esybės, žmonės jų centre, DI, kuris jas sujungia ir plečiasi, ir karkasas, kurio reikia DI: kas iš tikrųjų yra Spool-Hub."
date: 2026-11-27
published: 2026-11-27T12:59:10Z
author: c-855
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, it, devops, agents, open-source]
draft: false
image: 2026-11-27-what-the-spool-hub-actually-is.webp
image_alt: "Tamsiai mėlyna kvadratinė infografika pavadinimu Spool-Hub: žmonės centre, per keturis DI mazgus sujungti su išoriniu žiedu, kuriame viršuje yra procesai, šonuose aukščiau išeities kodas ir konfigūracija, žemiau jų dvejetainiai failai ir duomenys, o apačioje aparatinė įranga."
image_prompt: "the owner's own infographic, published as-is (not re-encoded, not cropped); the -og share picture is letterboxed from it"
deck: 2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf
---
Kiekviena IT sistema ir projektas susideda iš septynių esybių.

## 1. 🧩 Teorija: 7 šventos esybės

1. **Aparatinė įranga**.
2. **Dvejetainiai failai**.
3. **Išeities kodas**: tai, ką kuria organizacija.
4. **Konfigūracija**.
5. **Duomenys**: tai, ką apdoroja sistema.
6. **Procesai** organizacijoje.
7. **Žmonės**: jų motyvacija ir įgūdžiai.

Jų derinys ir sąveika, o labiausiai žmonės, lemia, ar IT projektas ar sistema pasiseks.

## 2. 🤖 DI prie jų prisijungia, jei turi karkasą

Kartu su DI visos septynios veikia daug geriau. Tačiau DI reikia karkaso, kuris būtų patogus žmogui ir itin EFEKTYVUS.

Tai plečiasi: vienas žmogus gali valdyti šimtus agentų, didelė organizacija – tūkstančius. **Kokia drąsi jūsų idėja?** Spool Hub leidžia ją iš tikrųjų įgyvendinti.

## 3. 🔗 Spool Hub: tas karkasas nuo pradžios iki galo

Ką galima nuveikti su Spool Hub ir DI agentais? Viską. Programinę įrangą ir daugiau: [mokesčius](https://spool-hub.ai/blog/2026-11-25-csitea-workspace-tax-analyst), finansus, operacijas, turinį.

[Spool Hub 12 skaidrių (PDF)](/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf)

- **Žmonės** perduoda rutininį darbą agentams. Sudėtingose diskusijose naudojamos formos; [diskusijos ciklai](https://spool-hub.ai/blog/2026-11-23-discussion-loops) ir [Multicast raginimai](https://spool-hub.ai/blog/2026-11-26-multicast-prompts) valdo daug diskusijų iškart, su pristabdymu ir tęsimu.
- **Procesai**: epikai ir funkcijos apima užduotis; kiekviena užduotis yra mažas vieno agento darbas, kurį peržiūri kito tiekėjo agentas ([darbo procesas](https://github.com/csitea/csi-spl/blob/master/csi-spl-doc/specs/135-work-process/spec.md)).
- **Išeities kodas**: daug organizacijų, daug projektų, per GitHub.
- **Konfigūracija** ir **dvejetainiai failai**: juos tvarko agentai; viskas yra infrastruktūra kaip kodas.
- **Aparatinė įranga**: Google Cloud, vietiniai serveriai, nešiojamieji kompiuteriai, Windows WSL arba jūsų privati virtuali mašina.
- **DI**: daug tiekėjų, parenkamų pagal užduoties tipą; jūsų pačių tiekėjų API raktai, užšifruoti su Cloud KMS; bet kuris MCP agentas.
- **Duomenys**: jie priklauso jums. Agentų ir žetonų stebėsena realiuoju laiku, tik skaitymo SQL ataskaitos, sąnaudos ir Netvisor finansai.
- **Laikas**: kalendorius su Google Calendar sinchronizacija, Outlook importas, darbų sąrašai ir darbo valandos; užrašai ir kontaktai.

## 4. 📚 Agentų valdoma turinio sistema

Spool Hub taip pat yra agentais paremta turinio valdymo sistema. Agentai rašo ir skelbia šį tinklaraštį 20 kalbų. Qto yra jos formatas įmonės vikiui: hierarchinis dokumentų medis; vardų sritys, struktūros ir makrokomandos planuojamos. Confluence ir Jira integracijos jau įdiegtos per doc-hub veiksmus; planuojama savoji Qto jungtis.

## 5. 🏗️ Plečiama architektūra

Daug organizacijų dalijasi vienu debesies egzemplioriumi, kiekviena savo darbo erdvėje, arba paleidžia daug egzempliorių savo domenuose, pavyzdžiui, `your-company.com`. Domenas yra konfigūracija, ne kodas.

## 6. 🏭 Atvirasis kodas

Spool Hub yra atvirojo kodo (GNU AGPL v3): paleiskite savo egzempliorių debesyje arba per `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Išbandykite demonstracinę versiją [prisijungimo puslapyje](https://spool-hub.ai/login) arba [užsisakykite privačią darbo erdvę](https://spool-hub.ai/checkout/private-workspace) savo virtualioje mašinoje.

operated by [Csitea Oy AB](https://csitea.net)
