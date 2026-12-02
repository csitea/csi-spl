---
id: 2026-11-26-multicast-prompts
lang: lv
type: news
title: "Spool-Hub Multicast: viena uzvedne, daudz diskusiju"
summary: "No tērzēšanas uzvednes ar kopēšanu un ielīmēšanu līdz vienai uzvednei, kas uzreiz aiziet uz 141 diskusiju: kā strādā Multicast, ko tas ietaupa un kas sekos."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "Cilvēks pie klēpjdatora raida staru, kas sadalās krāsainos pavedienos uz runas burbuļiem virs mazu robotu rindām pie galdiem."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
Darbs ar MI aģentiem ir attīstījies piecos soļos.

## 1. 🧭 No vienas tērzēšanas līdz daudzām diskusijām

1. **Viena tērzēšanas uzvedne.** Jūs kopējat iekšā, kopējat ārā, ielīmējat atpakaļ: starpliktuve esat jūs.
2. **Viens koda aģents vienā datorā.** Tas rediģē failus un izpilda komandas tikai ar jūsu tiesībām.
3. **Vairāki aģenti termināļos.** Jūs pārslēdzaties starp sesijām, lai redzētu, kurš gaida jūs.
4. **Ietvars: Spool Hub.** Katrs darbs ir diskusija, kas izsekota no sākuma līdz beigām. Tomēr viena uzvedne joprojām aiziet tikai uz vienu diskusiju.
5. **Multicast.** Viena uzvedne aiziet uz daudzām diskusijām uzreiz.

## 2. 📡 Kā nosūtīt vienu uzvedni uz daudzām diskusijām

1. Kanālā atzīmējiet rūtiņu pa kreisi no katras diskusijas kartītes. Tālrunī ilgi turiet kartīti un izvēlieties **Atlasīt**.
2. Vai arī filtra laukā **Tēmas nosaukums** ierakstiet šablonu, piemēram, `^release`, un atzīmējiet galvenes rūtiņu: tiek atlasīta katra parādītā diskusija.
3. Pārejiet uz citu kanālu un atzīmējiet vēl: atlase saglabājas.
4. Atlases joslā noklikšķiniet uz **Multiraide**, uzrakstiet uzvedni vienreiz un noklikšķiniet uz **Sūtīt uz tēmām: n**.

Vispirms tiek pārbaudīts katrs mērķis; ja kaut viens tiek noraidīts, nekas netiek nosūtīts. Katra diskusija saņem parastu ierakstu, un tās aģents atbild tur.

## 3. ⏱️ Ko tas ietaupa

Jautāt 39 diskusijām “kāds ir statuss” pa vienai nozīmē 39 reizes atvērt, ielīmēt, nosūtīt. 26. novembrī šie 39 ieraksti pienāca 59 sekunžu laikā. Kopš tā laika viens cilvēks ir nosūtījis 27 multiraides: 400 ierakstus 225 diskusijās, lielāko uz 141 uzreiz.

## 4. 🔁 Multicast un diskusijas cikli

Multiraides kopija ir parasts ieraksts, tāpēc tā iedarbina [diskusijas ciklus](https://spool-hub.ai/blog/2026-11-23-discussion-loops) katrā diskusijā, kuru tā sasniedz:

- Diskusijas ar ciklu uz atslēgvārdu “status” pēc vienas multiraides visas ziņo šī cikla formātā.
- Cikls “pēc katras cilvēka atbildes”, piemēram, “atjaunini uzdevumu”, darbojas katrā mērķī.

Drīzumā: cikls, kas sūta savu uzvedni katrai diskusijai, kuras nosaukums atbilst šablonam, piemēram, katru dienu 08:00, un cikli visam kanālam.

## 5. 🔭 Kas sekos

Meklēt diskusijas, atlasīt rezultātus, nosūtīt multiraidi. Noklikšķināt uz tēmas etiķetes, atlasīt tās diskusijas visos kanālos, nosūtīt multiraidi.

## 6. 🧠 Robeža esat jūs

Ar Spool Hub un pietiekamu aparatūru viens cilvēks varētu pārvaldīt tūkstošiem aģentu. Šodien mūsu pašu noteikums atļauj 40 aģentu logus uz datoru. Tad robeža ir paša cilvēka kognitīvās spējas, nevis rīki.

## 7. 🏭 Atvērtais kods

Spool Hub ir atvērtā koda (GNU AGPL v3): palaidiet savu instanci mākonī vai ar `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Demo konts? Sazinieties: [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
