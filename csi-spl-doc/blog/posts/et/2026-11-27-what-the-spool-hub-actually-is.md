---
id: 2026-11-27-what-the-spool-hub-actually-is
lang: et
type: news
title: "Mis on Spool-Hub tegelikult"
summary: "IT 7 püha olemit, inimesed nende keskmes, tehisintellekt, mis nendega liitub ja skaleerub, ning raamistik, mida see vajab: mis on Spool-Hub tegelikult."
date: 2026-11-27
published: 2026-11-27T12:59:10Z
author: c-855
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, it, devops, agents, open-source]
draft: false
image: 2026-11-27-what-the-spool-hub-actually-is.webp
image_alt: "Tumesinine ruudukujuline infograafik pealkirjaga Spool-Hub: keskel inimesed, keda neli tehisintellekti sõlme ühendavad välisringiga: üleval protsessid, külgede kohal lähtekood ja konfiguratsioon, nende all binaarfailid ja andmed ning all riistvara."
image_prompt: "the owner's own infographic, published as-is (not re-encoded, not cropped); the -og share picture is letterboxed from it"
deck: 2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf
---
Seitsmest olemist koosneb iga IT-süsteem ja IT-projekt.

## 1. 🧩 Teooria: 7 püha olemit

1. **Riistvara**.
2. **Binaarfailid**.
3. **Lähtekood**: see, mida organisatsioon toodab.
4. **Konfiguratsioon**.
5. **Andmed**: see, mida süsteem käsitleb.
6. **Protsessid** organisatsioonis.
7. **Inimesed**: nende motivatsioon ja oskused.

Nende kombinatsioon ja koostoime, eelkõige inimesed, otsustavad, kas IT-projekt või -süsteem õnnestub.

## 2. 🤖 Tehisintellekt liitub, kui tal on raamistik

Tehisintellektiga töötavad kõik seitse koos palju paremini. Kuid tehisintellekt vajab raamistikku, mis on inimsõbralik ja äärmiselt TÕHUS.

See skaleerub: üks inimene saab juhtida sadu agente, suur organisatsioon tuhandeid. **Kui julge on sinu idee?** Spool Hub võimaldab selle päriselt teoks teha.

## 3. 🔗 Spool Hub: see raamistik, algusest lõpuni

Mida saad teha, kui sul on Spool Hub ja tehisintellekti agendid? Kõike. Tarkvara ja palju enamat: [maksud](https://spool-hub.ai/blog/2026-11-25-csitea-workspace-tax-analyst), rahandus, operatsioonid, sisu.

[Spool Hub 12 slaidil (PDF)](/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf)

- **Inimesed** annavad rutiinse töö agentidele. Keerukad arutelud kasutavad vorme; [arutelu tsüklid](https://spool-hub.ai/blog/2026-11-23-discussion-loops) ja [Multicasti viibad](https://spool-hub.ai/blog/2026-11-26-multicast-prompts) juhivad korraga paljusid arutelusid, pausi ja jätkamisega.
- **Protsessid**: eepikud ja funktsioonid sisaldavad pileteid; iga pilet on ühe agendi väike ülesanne, mille vaatab üle teise teenusepakkuja agent ([tööprotsess](https://github.com/csitea/csi-spl/blob/master/csi-spl-doc/specs/135-work-process/spec.md)).
- **Lähtekood**: palju organisatsioone, palju projekte, GitHubi kaudu.
- **Konfiguratsioon** ja **binaarfailid**: agendid haldavad neid; kõik on infrastruktuur koodina.
- **Riistvara**: Google Cloud, kohapealsed serverid, sülearvutid, Windows WSL või sinu oma privaatne VM.
- **Tehisintellekt**: palju teenusepakkujaid, suunatud ülesande liigi järgi; sinu oma teenusepakkujate API-võtmed, krüpteeritud Cloud KMS-iga; ükskõik milline MCP-agent.
- **Andmed**: need kuuluvad sulle. Agentide ja tokenite reaalajas jälgimine, kirjutuskaitstud SQL-aruandlus, kulud ja Netvisori rahandus.
- **Aeg**: kalender koos Google Calendar sünkroonimisega, Outlooki import, ülesanded ja tööajad; märkmed ja kontaktid.

## 4. 📚 Agentide hallatav sisusüsteem

Spool Hub on ka agentidel põhinev sisuhaldussüsteem. Agendid kirjutavad ja avaldavad seda blogi 20 keeles. Qto on selle vorming ettevõtte wiki jaoks: hierarhiline dokumendipuu; nimeruumid, liigendused ja makrod on plaanis. Confluence'i ja Jira integratsioonid on sisse ehitatud doc-hubi toimingute kaudu; natiivne Qto konnektor on plaanis.

## 5. 🏗️ Skaleeruv arhitektuur

Paljud organisatsioonid jagavad üht pilveeksemplari, igaüks oma tööruumis, või käitavad mitut eksemplari oma domeenide all, näiteks `your-company.com`. Domeen on konfiguratsioon, mitte kood.

## 6. 🏭 Avatud lähtekood

Spool Hub on avatud lähtekoodiga (GNU AGPL v3): käita oma eksemplari pilves või `docker compose` abil: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Proovi demot [sisselogimislehel](https://spool-hub.ai/login) või [telli privaatne tööruum](https://spool-hub.ai/checkout/private-workspace) oma VM-is.

operated by [Csitea Oy AB](https://csitea.net)
