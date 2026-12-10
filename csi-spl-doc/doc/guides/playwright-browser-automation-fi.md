# Oman selaimesi automatisointi tekoälyllä: Playwright MCP, Playwright Extension ja Claude (Linux ja Windows)

Tämä opas alkaa Linux- tai Windows-kannettavasta, johon ei ole
asennettu mitään. Se päättyy siihen, että Claude Code tai Claude
Desktop ohjaa jo käyttämäsi Chromen välilehtiä. Jokainen vaihe on
otettu luvussa 10 luetelluista virallisista lähteistä, jotka luettiin
2026-12-10. Vaihe, jota lähteet eivät kata, on merkitty
**(tarkistamaton)**.

## 1. Tämän asennuksen hyödyt

- **Automatisoi mikä tahansa selainistunto.** Voit pyytää tekoälyä
  tavallisella kielellä avaamaan sivuja, napsauttamaan, täyttämään ja
  lähettämään lomakkeita, lukemaan mitä sivu näyttää, vertailemaan
  sivuja ja ottamaan kuvakaappauksia. Mikä tahansa sivusto, jota
  käytät Chromessa, toimii samalla tavalla.
- **Oma selaimesi, johon olet jo kirjautunut.** Laajennustilassa
  tekoäly toimii siinä Chromessa, joka sinulla on jo auki, sinun
  kirjautumistesi, evästeidesi ja avoimien välilehtiesi kanssa. Se ei
  käynnistä uutta, tyhjää selainta. Et anna tekoälylle salasanaa etkä
  kirjaudu uudelleen jokaista tehtävää varten.
- **Sinä päätät, mihin se saa koskea.** Ensimmäisellä yhteydellä
  valitset välilehdet tai välilehtiryhmän, joita tekoäly saa ohjata.
  Jokainen tekoälyasiakas saa oman välilehtiryhmänsä, joten näet aina,
  mitä se tekee.
- **Se säästää aikaa.** Toistuvasta verkkotyöstä tulee yksi pyyntö:
  koontinäyttöjen tarkistaminen, tietojen kopiointi verkkosovellusten
  välillä, oman sivustosi testaaminen, saman lomakkeen täyttäminen
  uudelleen. Voit seurata sitä ja pysäyttää sen milloin tahansa.
- **Toimii molempien Claude-sovellusten kanssa.** Sama palvelin ja
  sama laajennus palvelevat Claude Codea (päätteessä) ja Claude
  Desktopia (työpöytäsovellus).

## 2. Mikä se on

Kolme osaa toimii yhdessä:

| osa | mitä se tekee | missä se toimii |
|---|---|---|
| Claude Code tai Claude Desktop | tekoälyasiakas; se pyytää toimintoja selaimessa | kannettavallasi |
| `@playwright/mcp` | Microsoftin Playwright MCP -palvelin; asiakas käynnistää sen `npx`:llä ja lipulla `--extension` | kannettavallasi (Node.js) |
| Playwright Extension | Microsoftin Chrome-laajennus, joka yhdistää palvelimen avoimiin Chrome-välilehtiisi | Chromessasi |

MCP (Model Context Protocol) on avoin standardi, jolla Claude puhuu
tämän palvelimen kaltaisille työkaluille. Chrome Web Store näyttää
laajennuksen nimellä **Playwright Extension**, tarjoajana Playwright
Team, kehittäjänä Microsoft, versio 0.7.0,
päivitetty 8. joulukuuta 2026. Käytössä se näyttää myös nimen Playwright MCP Bridge **(ei
kaupan kuvauksessa; nähty käytössä)**.

Kulku Graphviz DOT -kaaviona:

```dot
digraph playwright_extension_flow {
  rankdir=LR;
  node [shape=box, style="rounded,filled", fillcolor="#eef3fb", fontname="Helvetica"];
  edge [fontname="Helvetica", fontsize=10];

  client  [label="Claude Code\ntai Claude Desktop"];
  server  [label="@playwright/mcp\n(npx, --extension)"];
  ext     [label="Playwright Extension\n(Chromessa)"];
  tabs    [label="Chrome-välilehtesi\n(kirjautumisesi)"];
  you     [label="Sinä", shape=ellipse, fillcolor="#fff4d6"];
  token   [label="PLAYWRIGHT_MCP_EXTENSION_TOKEN\n(valinnainen)", shape=note, fillcolor="#f3f3f3"];

  client -> server [label="MCP (stdio)"];
  server -> ext    [label="yhteys"];
  ext    -> you    [label="ensimmäisellä kerralla: hyväksy,\nvalitse välilehdet", style=dashed];
  you    -> ext    [label="hyväksyntä", style=dashed];
  ext    -> tabs   [label="ohjaa vain\nvalittuja välilehtiä"];
  token  -> server [label="ohittaa\nhyväksyntäkyselyn", style=dotted];
}
```

## 3. Edellytykset

Tarvitset:

- Kannettavan, jossa on 64-bittinen Linux tai Windows. Claude Code
  tukee Windows 10 1809:ää tai uudempaa, Ubuntu 20.04:ää tai uudempaa,
  Debian 10:tä tai uudempaa ja Alpine Linux 3.19:ää tai uudempaa,
  vähintään 4 Gt:n RAM-muistilla.
- Google Chromen (myös Microsoft Edge ja Chromium toimivat laajennuksen
  kanssa).
- Node.js 20:n tai uudemman: `@playwright/mcp` vaatii sen (versio
  0.0.86 npm:ssä 2026-12-10). Node.js:n nykyinen LTS on v26.15.0.
- Claude-tilin. Claude Code vaatii Pro-, Max-, Ultra-, Team- tai
  Enterprise-tilauksen; Claude Desktopin keskustelu on käytettävissä
  kaikissa tilauksissa.

### 3.1 Node.js Windowsissa

Lataa LTS-version Windows Installer (`.msi`) osoitteesta
https://nodejs.org/en/download ja suorita se. Node.js suosittelee
`.msi`-tiedostoa koko järjestelmän asennukseen. Avaa sitten uusi
PowerShell-ikkuna ja tarkista versio:

```powershell
node --version
```

Vastauksen on oltava `v20` tai suurempi.

### 3.2 Node.js Linuxissa

Linuxille Node.js näyttää nvm:n (Node Version Manager). Asenna nvm:

```bash
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.41.0/install.sh | bash
```

Lataa se nykyiseen komentotulkkiin käynnistämättä sitä uudelleen:

```bash
\. "$HOME/.nvm/nvm.sh"
```

Asenna Node.js 26, nykyinen LTS:

```bash
nvm install 26
```

Tarkista versio:

```bash
node --version
```

Vastauksen on oltava `v20` tai suurempi. `npx` tulee Node.js:n mukana;
tarkista myös se:

```bash
npx --version
```

### 3.3 Chrome Windowsissa

Lataa Chrome osoitteesta https://www.google.com/chrome/, avaa ladattu
tiedosto ja seuraa ohjeita. Jos sinulta kysytään, valitse **Run** ja
sitten **Yes**.

### 3.4 Chrome Linuxissa

Lataa Chrome osoitteesta https://www.google.com/chrome/. Linuxin
Chrome vaatii 64-bittisen Ubuntu 18.04+:n, Debian 10+:n, openSUSE
15.5+:n tai Fedora Linux 39+:n. Valitse `.deb`-paketti Debianille tai
Ubuntulle tai `.rpm`-paketti Fedoralle tai openSUSElle ja avaa se
ohjelmistojen asennusohjelmalla. Tarvitset ylläpitäjän salasanan.
Chrome lisää itsensä paketinhallintaasi, joten se pysyy ajan tasalla.

## 4. Laajennuksen asentaminen Chromeen

Vaiheet ovat samat Linuxissa ja Windowsissa.

1. Avaa laajennuksen sivu Chrome Web Storessa:
   https://chromewebstore.google.com/detail/playwright-extension/mmlmfjhmonkocbjadbfplnigmagldckm
2. Tarkista, että se on Microsoftin **Playwright Extension**. Muut
   samankaltaisesti nimetyt laajennukset eivät ole Microsoftin.
3. Valitse **Add to Chrome** ja sitten **Add extension**, jos Chrome
   kysyy.
4. Kiinnitä laajennus: valitse palapelikuvake osoiterivin oikealla
   puolella ja sitten nasta Playwright Extensionin vierestä. Sen kuvake
   avaa **Manage clients** -sivun (luku 8). **(Kiinnitysvaiheet ovat
   Chromen tavallinen valikko, eivät yllä olevissa lähteissä:
   tarkistamaton.)**

## 5. Claude Desktopin kytkeminen

### 5.1 Claude Desktopin asentaminen Windowsiin

Lataa Claude Desktop Windowsille osoitteesta https://claude.com/download
ja suorita asennusohjelma.

### 5.2 Claude Desktopin asentaminen Linuxiin

Claude Desktop Linuxille on beetavaiheessa. Se tukee Debian-pohjaisia
jakeluja: Ubuntu 22.04 tai uudempi tai Debian 12 tai uudempi, x86_64-
tai arm64-alustalla. Käytä Fedorassa, RHELissä tai Archissa sen sijaan
Claude Codea (luku 6).

Asenna curl ja gnupg, jos ne puuttuvat:

```bash
sudo apt install curl gnupg
```

Lataa Anthropicin pakettien allekirjoitusavain:

```bash
sudo curl -fsSLo /usr/share/keyrings/claude-desktop-archive-keyring.asc https://downloads.claude.ai/claude-desktop/key.asc
```

Näytä avain. Sen ainoan sormenjäljen on oltava
`31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE`:

```bash
gpg --show-keys /usr/share/keyrings/claude-desktop-archive-keyring.asc
```

Lisää APT-ohjelmistolähde:

```bash
echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc] https://downloads.claude.ai/claude-desktop/apt/stable stable main" | sudo tee /etc/apt/sources.list.d/claude-desktop.list
```

Asenna Claude Desktop:

```bash
sudo apt update && sudo apt install claude-desktop
```

Käynnistä se sovellusvalikosta (**Claude**) tai komennolla
`claude-desktop`. Se ei päivity itsestään Linuxissa: suorita aika ajoin
`sudo apt update && sudo apt upgrade`.

### 5.3 Palvelimen lisääminen asetustiedostoon

Avaa Claude Desktopissa **Settings**, sitten **Developer**-välilehti ja
sitten **Edit Config**. Tämä luo tiedoston `claude_desktop_config.json`,
jos sitä ei ole, ja näyttää, missä se on:

| järjestelmä | asetustiedosto |
|---|---|
| Windows | `%APPDATA%\Claude\claude_desktop_config.json` |
| Linux | `~/.config/Claude/claude_desktop_config.json` |

Linuxin polku on MCP:n dokumentaatiosta. Claude Desktopin Linux-beetan
sivu ei mainitse MCP:tä eikä tätä tiedostoa **(tarkistamaton
Linux-beetassa)**.

Laita tämä tiedostoon. Jos tiedostossa on jo `mcpServers`-lohko, lisää
siihen vain `playwright-extension`-merkintä:

```json
{
  "mcpServers": {
    "playwright-extension": {
      "command": "npx",
      "args": [
        "@playwright/mcp@latest",
        "--extension"
      ]
    }
  }
}
```

Tallenna tiedosto, sulje sitten Claude Desktop kokonaan (valikosta, ei
vain ikkunan sulkemalla) ja käynnistä se uudelleen. Palvelin näkyy
sovelluksen liitin- tai työkaluluettelossa **(tarkka paikka
sovelluksessa: tarkistamaton)**.

## 6. Claude Coden kytkeminen

### 6.1 Claude Coden asentaminen Windowsiin

PowerShellissä:

```powershell
irm https://claude.ai/install.ps1 | iex
```

Tai CMD:ssä:

```bat
curl -fsSL https://claude.ai/install.cmd -o install.cmd && install.cmd && del install.cmd
```

Git for Windowsia (https://git-scm.com/downloads/win) suositellaan,
jotta Claude Code voi käyttää Bash-työkaluaan. Ilman sitä Claude Code
käyttää PowerShelliä.

### 6.2 Claude Coden asentaminen Linuxiin

```bash
curl -fsSL https://claude.ai/install.sh | bash
```

### 6.3 Asennuksen tarkistaminen

Avaa uusi pääte ja sitten:

```bash
claude --version
```

### 6.4 Palvelimen lisääminen

Tämä lisää palvelimen kaikkiin projekteihisi (`--scope user`). `--`
erottaa Claude Coden omat valinnat komennosta, joka käynnistää
palvelimen. Komento on sama Linuxissa ja Windowsissa:

```bash
claude mcp add --scope user playwright-extension -- npx @playwright/mcp@latest --extension
```

Ilman `--scope user` -valintaa palvelin lisätään vain nykyiseen
projektiin (laajuus `local`, oletus). Jos haluat jakaa sen projektin
tiimin kanssa, käytä `--scope project`: Claude Code kirjoittaa sen
silloin projektin juuren `.mcp.json`-tiedostoon samassa
`mcpServers`-muodossa kuin luvussa 5.3.

Tarkista, että se yhdistää:

```bash
claude mcp list
```

Rivillä `playwright-extension` pitäisi lukea `Connected`. Claude Code
-istunnossa komento `/mcp` näyttää saman.

## 7. Ensimmäinen testi

1. Avaa Chrome ja välilehti, jonka voit hyvin antaa tekoälyn käyttöön,
   esimerkiksi https://example.com.
2. Kysy Claude Codessa tai Claude Desktopissa: *Use the
   playwright-extension tools to tell me the title of the page open in
   my browser.* (Voit kysyä myös suomeksi.)
3. Ensimmäisellä yhteydellä laajennus avaa Chromessa sivun. Siellä
   hyväksyt yhteyden ja valitset, mitä asiakas saa ohjata: kokonaisen
   välilehtiryhmän tai joitakin välilehtiä. Jos et valitse mitään,
   asiakas saa uuden tyhjän välilehden. Hyväksyntä on yksi napsautus;
   laajennuksen versiossa 0.7.0 painikkeessa lukee **Allow** **(teksti
   ei ole dokumentaatiossa; nähty käytössä)**.
4. Claude vastaa sivun otsikolla. Sen ohjaamat välilehdet ovat omassa
   välilehtiryhmässään.

Jos se toimii, kokeile oikeaa tehtävää, esimerkiksi: *Avaa
verkkosähköpostini uudessa välilehdessä ja luettele viiden uusimman
viestin aiheet.*

## 8. Token (valinnainen) ja tietoturva

### 8.1 Mitä tekoäly voi nähdä ja tehdä

Lue tämä ennen kuin hyväksyt yhteyden. **Kirjautuneen selaimesi täysi
automatisointi antaa tekoälylle istuntosi.** Sallimissasi
välilehdissä se toimii sinuna: se voi lukea sen, minkä sinä voit
lukea, ja napsauttaa, lähettää, ostaa tai poistaa sen, minkä sinä
voit.

- Asiakas pääsee vain omistamiinsa välilehtiin: valitsemiisi
  välilehtiin, itse avaamiinsa välilehtiin ja välilehtiin, jotka vedät
  sen ryhmään.
- Asiakas **voi lukea koko selaimen tietoja, kuten evästeitä**. Se ei
  voi muuttaa koko selaimen tilaa: evästeiden lisääminen tai
  tyhjentäminen ja käyttöoikeuksien myöntäminen estetään.
- Palvelimen valinnat `--allowed-origins` ja `--blocked-origins` **eivät
  ole tietoturvaraja** Playwright MCP:n dokumentaation mukaan.

### 8.2 Milloin sallia ja miten rajoittaa

- Hyväksy vain yhteys, jonka olet itse aloittanut, luotettavasta
  asiakkaasta, pyytämääsi tehtävää varten.
- Anna sille vähiten välilehtiä, joita tehtävä tarvitsee, tai anna sen
  aloittaa uudesta tyhjästä välilehdestä.
- Pysy selaimen ääressä ja seuraa välilehtiryhmää sen työskennellessä.
  Pyydä sitä lopettamaan tai katkaise sen yhteys (8.4), jos se tekee
  jotain, mitä et pyytänyt.
- Paras: käytä automaatiolle erillistä Chrome-profiilia, joka on
  kirjautunut vain niille sivustoille, joita tekoäly tarvitsee.
  Laajennus ja sen token ovat profiilikohtaisia. Palvelin yhdistää
  profiiliin `Default`, ellet lisää sen argumentteihin
  `--profile-dir-name "<profiilin kansio>"`.

### 8.3 Token: hyväksyntäkyselyn ohittaminen

Ilman tokenia hyväksyt jokaisen uuden yhteyden käsin. Tokenin kanssa
laajennus hyväksyy asiakkaan kysymättä.

1. Valitse laajennuksen kuvake. **Manage clients** -sivu avautuu.
2. Kopioi siellä näkyvä `PLAYWRIGHT_MCP_EXTENSION_TOKEN`-arvo.
3. Anna se palvelimelle. Lisää Claude Desktopissa `env`-lohko `args`-
   lohkon viereen tiedostossa `claude_desktop_config.json` ja käynnistä
   sovellus uudelleen:

```json
{
  "mcpServers": {
    "playwright-extension": {
      "command": "npx",
      "args": [
        "@playwright/mcp@latest",
        "--extension"
      ],
      "env": {
        "PLAYWRIGHT_MCP_EXTENSION_TOKEN": "<YOUR_TOKEN>"
      }
    }
  }
}
```

Poista Claude Codessa palvelin ja lisää se uudelleen tokenin kanssa:

```bash
claude mcp remove playwright-extension
```

```bash
claude mcp add --scope user --env PLAYWRIGHT_MCP_EXTENSION_TOKEN=<YOUR_TOKEN> playwright-extension -- npx @playwright/mcp@latest --extension
```

Token on kuin selaimesi salasana. Kuka tahansa, jolla se on, voi yhdistää
asiakkaan ilman kysymystä. Pidä se poissa jaetuista tiedostoista: älä
koskaan laita sitä projektin `.mcp.json`-tiedostoon, joka menee
versionhallintaan.

### 8.4 Miten käyttöoikeus perutaan

- **Yksi asiakas:** katkaise sen yhteys **Manage clients** -sivulla.
  Sen välilehtiryhmä jää harmaana.
- **Token:** vaihda token samalla sivulla. Vanha lakkaa toimimasta;
  anna uusi vain niille asiakkaille, joiden pitää säilyttää se.
- **Palvelin:** Claude Codessa `claude mcp remove playwright-extension`;
  Claude Desktopissa poista sen rivit tiedostosta
  `claude_desktop_config.json` ja käynnistä sovellus uudelleen.
- **Kaikki:** avaa Chromessa valikko (kolme pistettä) > **Extensions** >
  **Manage extensions** ja poista Playwright Extension käytöstä tai
  poista se valinnalla **Remove**.

## 9. Vianmääritys

| ongelma | mitä tehdä |
|---|---|
| `node` tai `npx` ei löydy | Asenna Node.js (3.1 tai 3.2) ja avaa **uusi** pääte. Linuxissa nvm:n kanssa suorita ensin `\. "$HOME/.nvm/nvm.sh"`. |
| Node.js on vanhempi kuin 20 | `@playwright/mcp` vaatii Node.js 20:n tai uudemman. Asenna LTS (3.1 tai 3.2). |
| Claude Desktop ei näytä palvelinta | Tarkista JSON (pilkut, sulkeet). Sulje sovellus kokonaan ja käynnistä se uudelleen. Lue lokit (alla). |
| `claude mcp list` sanoo `Failed to connect` | Suorita samassa päätteessä `npx @playwright/mcp@latest --version` nähdäksesi, voiko npx käynnistää sen **(`--version`-lippu: tarkistamaton)**. |
| Windowsissa (ilman WSL:ää) Claude Code ei pysty käynnistämään `npx`:ää | Kokeile `cmd /c` komennon eteen: `claude mcp add --scope user playwright-extension -- cmd /c npx @playwright/mcp@latest --extension` **(tarkistamaton: ei löytynyt Claude Coden nykyisestä dokumentaatiosta)**. |
| Chromeen ei avaudu hyväksyntäsivua | Chromen on oltava käynnissä, Playwright Extension päällä, siinä profiilissa, johon palvelin yhdistää (`Default`, ellei `--profile-dir-name` ole asetettu). |
| Sivua ei voi ohjata | Chrome ei voi debugata sivua, jossa on kehys rajoitetulla osoitteella (`chrome://`, `chrome-extension://` tai oma skeema). Syynä voi olla toinen laajennus, joka lisää kehyksiä jokaiselle sivulle: poista se käytöstä sivustolla tai käytä profiilia ilman sitä. |
| Token lakkasi toimimasta | Se on vaihdettu, tai se kuuluu toiseen Chrome-profiiliin. Kopioi nykyinen **Manage clients** -sivulta (8.3). |

Claude Desktopin lokit: `mcp.log` sisältää MCP-yhteyksien lokin ja
`mcp-server-<name>.log` kunkin palvelimen virhetulosteen.

| järjestelmä | lokikansio |
|---|---|
| Windows | `%APPDATA%\Claude\logs` |
| Linux | `~/.config/Claude/logs` |

Näytä MCP-lokit Windowsissa PowerShellissä:

```powershell
type "$env:AppData\Claude\logs\mcp*.log"
```

Linuxissa:

```bash
cat ~/.config/Claude/logs/mcp*.log
```

## 10. Lähteet

Luettu 2026-12-10:

- Playwright MCP -palvelin (README, `--extension`): https://github.com/microsoft/playwright-mcp
- Playwright Extension (asennus, token, Manage clients, tietoturva, vianmääritys): https://github.com/microsoft/playwright/tree/main/packages/extension
- Laajennus Chrome Web Storessa: https://chromewebstore.google.com/detail/playwright-extension/mmlmfjhmonkocbjadbfplnigmagldckm
- `@playwright/mcp`-versio ja Node.js-vaatimus: https://registry.npmjs.org/@playwright/mcp/latest
- Claude Coden asennus ja vaatimukset: https://code.claude.com/docs/en/setup
- Claude Code ja MCP (`claude mcp add`, laajuudet, `.mcp.json`): https://code.claude.com/docs/en/mcp
- Claude Desktop ja paikalliset MCP-palvelimet (asetustiedosto, lokit): https://modelcontextprotocol.io/docs/develop/connect-local-servers
- Claude Desktopin lataus ja tilaukset: https://claude.com/download
- Claude Desktop Linuxissa (beeta): https://code.claude.com/docs/en/desktop-linux
- Node.js:n lataus ja LTS: https://nodejs.org/en/download
- nvm: https://github.com/nvm-sh/nvm
- Chromen asentaminen: https://support.google.com/chrome/answer/95346
- Chrome-laajennusten lisääminen, käytöstä poisto ja poistaminen: https://support.google.com/chrome_webstore/answer/2664769

<!-- public: true -->
