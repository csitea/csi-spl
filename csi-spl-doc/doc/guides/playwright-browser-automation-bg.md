# Автоматизация на собствения ви браузър с ИИ: Playwright MCP, Playwright Extension и Claude (Linux и Windows)

Това ръководство започва от лаптоп с Linux или Windows, на който няма
нищо инсталирано. Завършва с Claude Code или Claude Desktop, които
управляват разделите на Chrome, който вече използвате. Всяка стъпка е
взета от официалните източници в точка 10, прочетени на 2026-12-10.
Стъпка, която източниците не покриват, е отбелязана с
**(непроверено)**.

## 1. Ползи от тази настройка

- **Автоматизирайте всяка сесия в браузъра.** Можете да помолите ИИ с
  обикновени думи да отваря страници, да натиска бутони, да попълва и
  изпраща формуляри, да чете какво показва страницата, да сравнява
  страници и да прави екранни снимки. Всеки сайт, който ползвате в
  Chrome, работи по същия начин.
- **Вашият собствен браузър, в който вече сте влезли.** В режима с
  разширение ИИ работи в Chrome, който вече е отворен, с вашите
  влизания в профили, бисквитки и отворени раздели. Не стартира нов,
  празен браузър. Не давате парола на ИИ и не влизате отново за всяка
  задача.
- **Вие решавате до какво има достъп.** При първото свързване избирате
  разделите или групата раздели, които ИИ може да управлява. Всеки
  клиент на ИИ получава своя група раздели, така че винаги виждате
  какво прави.
- **Спестява време.** Повтарящата се работа в мрежата става една
  заявка: преглед на табла, пренасяне на данни между уеб приложения,
  тестване на собствения ви сайт, попълване на същия формуляр отново.
  Можете да наблюдавате и да го спрете по всяко време.
- **Работи и с двете приложения на Claude.** Един и същ сървър и едно и
  също разширение обслужват Claude Code (в терминал) и Claude Desktop
  (настолното приложение).

## 2. Какво представлява

Три части работят заедно:

| част | какво прави | къде работи |
|---|---|---|
| Claude Code или Claude Desktop | клиентът на ИИ; иска действия в браузъра | вашия лаптоп |
| `@playwright/mcp` | MCP сървърът Playwright на Microsoft; клиентът го стартира чрез `npx` с флага `--extension` | вашия лаптоп (Node.js) |
| Playwright Extension | разширение за Chrome на Microsoft, което свързва сървъра с отворените ви раздели в Chrome | вашия Chrome |

MCP (Model Context Protocol) е отвореният стандарт, чрез който Claude
говори с инструменти като този сървър. Chrome Web Store показва
разширението като **Playwright Extension**, предлагано от Playwright
Team, разработчик Microsoft, версия 0.7.0, обновено на 8 декември 2026.
При използване то показва и името Playwright MCP Bridge **(няма го в
описанието в магазина; видяно при използване)**.

Потокът като диаграма на Graphviz DOT:

```dot
digraph playwright_extension_flow {
  rankdir=LR;
  node [shape=box, style="rounded,filled", fillcolor="#eef3fb", fontname="Helvetica"];
  edge [fontname="Helvetica", fontsize=10];

  client  [label="Claude Code\nили Claude Desktop"];
  server  [label="@playwright/mcp\n(npx, --extension)"];
  ext     [label="Playwright Extension\n(в Chrome)"];
  tabs    [label="Вашите раздели в Chrome\n(вашите влизания)"];
  you     [label="Вие", shape=ellipse, fillcolor="#fff4d6"];
  token   [label="PLAYWRIGHT_MCP_EXTENSION_TOKEN\n(по избор)", shape=note, fillcolor="#f3f3f3"];

  client -> server [label="MCP (stdio)"];
  server -> ext    [label="свързване"];
  ext    -> you    [label="първия път: одобрете,\nизберете раздели", style=dashed];
  you    -> ext    [label="одобрение", style=dashed];
  ext    -> tabs   [label="управлява само\nизбраните раздели"];
  token  -> server [label="пропуска въпроса\nза одобрение", style=dotted];
}
```

## 3. Предварителни изисквания

Нужни са ви:

- Лаптоп с 64-битов Linux или Windows. Claude Code поддържа Windows 10
  1809 или по-нов, Ubuntu 20.04 или по-нов, Debian 10 или по-нов и
  Alpine Linux 3.19 или по-нов, с 4 GB RAM или повече.
- Google Chrome (Microsoft Edge и Chromium също работят с разширението).
- Node.js 20 или по-нов: `@playwright/mcp` го изисква (версия 0.0.86 в
  npm на 2026-12-10). Текущата LTS версия на Node.js е v26.15.0.
- Профил в Claude. Claude Code изисква план Pro, Max, Ultra, Team или
  Enterprise; чатът в Claude Desktop е достъпен във всеки план.

### 3.1 Node.js на Windows

Изтеглете Windows Installer (`.msi`) на LTS версията от
https://nodejs.org/en/download и го стартирайте. Node.js препоръчва
`.msi` за инсталация за цялата система. След това отворете нов прозорец
на PowerShell и проверете версията:

```powershell
node --version
```

Отговорът трябва да е `v20` или по-висок.

### 3.2 Node.js на Linux

За Linux Node.js показва nvm (Node Version Manager). Инсталирайте nvm:

```bash
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.41.0/install.sh | bash
```

Заредете го в текущата обвивка, без да я рестартирате:

```bash
\. "$HOME/.nvm/nvm.sh"
```

Инсталирайте Node.js 26, текущата LTS версия:

```bash
nvm install 26
```

Проверете версията:

```bash
node --version
```

Отговорът трябва да е `v20` или по-висок. `npx` идва с Node.js;
проверете и него:

```bash
npx --version
```

### 3.3 Chrome на Windows

Изтеглете Chrome от https://www.google.com/chrome/, отворете изтегления
файл и следвайте инструкциите. Ако бъдете попитани, изберете **Run** и
след това **Yes**.

### 3.4 Chrome на Linux

Изтеглете Chrome от https://www.google.com/chrome/. Chrome за Linux
изисква 64-битов Ubuntu 18.04+, Debian 10+, openSUSE 15.5+ или Fedora
Linux 39+. Изберете пакета `.deb` за Debian или Ubuntu или пакета `.rpm`
за Fedora или openSUSE и го отворете с програмата си за инсталиране на
софтуер. Нужна е паролата на администратора. Chrome се добавя към
мениджъра ви на пакети, така че остава обновен.

## 4. Инсталиране на разширението в Chrome

Стъпките са еднакви на Linux и Windows.

1. Отворете страницата на разширението в Chrome Web Store:
   https://chromewebstore.google.com/detail/playwright-extension/mmlmfjhmonkocbjadbfplnigmagldckm
2. Проверете, че това е **Playwright Extension** от Microsoft. Други
   разширения с подобни имена не са на Microsoft.
3. Изберете **Add to Chrome**, след това **Add extension**, ако Chrome
   попита.
4. Закачете разширението: изберете иконата с пъзел вдясно от адресната
   лента, след това иконата на карфица до Playwright Extension. Иконата му отваря
   страницата **Manage clients** (точка 8). **(Стъпките за закачане
   са обичайното меню на Chrome, не са в горните източници:
   непроверено.)**

## 5. Свързване на Claude Desktop

### 5.1 Инсталиране на Claude Desktop на Windows

Изтеглете Claude Desktop за Windows от https://claude.com/download и
стартирайте инсталатора.

### 5.2 Инсталиране на Claude Desktop на Linux

Claude Desktop за Linux е в бета версия. Поддържа дистрибуции, базирани
на Debian: Ubuntu 22.04 или по-нова, или Debian 12 или по-нова, на
x86_64 или arm64. На Fedora, RHEL или Arch използвайте вместо това
Claude Code (точка 6).

Инсталирайте curl и gnupg, ако липсват:

```bash
sudo apt install curl gnupg
```

Изтеглете ключа на Anthropic за подписване на пакети:

```bash
sudo curl -fsSLo /usr/share/keyrings/claude-desktop-archive-keyring.asc https://downloads.claude.ai/claude-desktop/key.asc
```

Покажете ключа. Единственият му отпечатък трябва да е
`31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE`:

```bash
gpg --show-keys /usr/share/keyrings/claude-desktop-archive-keyring.asc
```

Добавете хранилището на пакети:

```bash
echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc] https://downloads.claude.ai/claude-desktop/apt/stable stable main" | sudo tee /etc/apt/sources.list.d/claude-desktop.list
```

Инсталирайте Claude Desktop:

```bash
sudo apt update && sudo apt install claude-desktop
```

Стартирайте го от менюто с приложения (**Claude**) или с
`claude-desktop`. На Linux то не се обновява само: изпълнявайте от
време на време `sudo apt update && sudo apt upgrade`.

### 5.3 Добавяне на сървъра в конфигурационния файл

В Claude Desktop отворете **Settings**, след това раздела
**Developer**, след това **Edit Config**. Това създава файла
`claude_desktop_config.json`, ако не съществува, и показва къде е:

| система | конфигурационен файл |
|---|---|
| Windows | `%APPDATA%\Claude\claude_desktop_config.json` |
| Linux | `~/.config/Claude/claude_desktop_config.json` |

Пътят за Linux е от документацията на MCP. Страницата за бета версията
на Claude Desktop за Linux не споменава MCP или този файл
**(непроверено за бета версията за Linux)**.

Поставете това във файла. Ако файлът вече има блок `mcpServers`,
добавете в него само записа `playwright-extension`:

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

Запазете файла, след това излезте напълно от Claude Desktop (от менюто,
не само като затворите прозореца) и го стартирайте отново. Сървърът се
появява в списъка с конектори или инструменти на приложението
**(точното място в приложението: непроверено)**.

## 6. Свързване на Claude Code

### 6.1 Инсталиране на Claude Code на Windows

В PowerShell:

```powershell
irm https://claude.ai/install.ps1 | iex
```

Или в CMD:

```bat
curl -fsSL https://claude.ai/install.cmd -o install.cmd && install.cmd && del install.cmd
```

Препоръчва се Git for Windows (https://git-scm.com/downloads/win), за да
може Claude Code да използва своя инструмент Bash. Без него Claude Code
използва PowerShell.

### 6.2 Инсталиране на Claude Code на Linux

```bash
curl -fsSL https://claude.ai/install.sh | bash
```

### 6.3 Проверка на инсталацията

Отворете нов терминал, след това:

```bash
claude --version
```

### 6.4 Добавяне на сървъра

Това добавя сървъра за всичките ви проекти (`--scope user`). `--`
отделя собствените опции на Claude Code от командата, която стартира
сървъра. Командата е еднаква на Linux и Windows:

```bash
claude mcp add --scope user playwright-extension -- npx @playwright/mcp@latest --extension
```

Без `--scope user` сървърът се добавя само към текущия проект (обхват
`local`, по подразбиране). За да го споделите с екипа на проекта,
използвайте `--scope project`: тогава Claude Code го записва в
`.mcp.json` в основната папка на проекта, в същия формат `mcpServers`
като в точка 5.3.

Проверете, че се свързва:

```bash
claude mcp list
```

Редът за `playwright-extension` трябва да казва `Connected`. В сесия на
Claude Code командата `/mcp` показва същото.

## 7. Първи тест

1. Отворете Chrome и раздел, който спокойно можете да дадете на ИИ,
   например https://example.com.
2. В Claude Code или Claude Desktop попитайте: *Use the
   playwright-extension tools to tell me the title of the page open in
   my browser.* (Можете да питате и на български.)
3. При първото свързване разширението отваря страница в Chrome. Там
   одобрявате връзката и избирате какво може да управлява клиентът:
   цяла група раздели или някои раздели. Ако не изберете нищо, клиентът
   получава нов празен раздел. Одобрението е едно щракване; във версия
   0.7.0 на разширението бутонът е **Allow** **(надписът го няма в
   документацията; видян при използване)**.
4. Claude отговаря със заглавието на страницата. Разделите, които
   управлява, са в своя собствена група раздели.

Ако работи, опитайте истинска задача, например: *Отвори уеб пощата ми
в нов раздел и изброй темите на петте най-нови съобщения.*

## 8. Токенът (по избор) и сигурност

### 8.1 Какво може да вижда и прави ИИ

Прочетете това, преди да одобрите свързването. **Пълната автоматизация на
браузъра, в който сте влезли, дава на ИИ вашите сесии.** В разделите,
които разрешите, той действа като вас: може да чете каквото четете вие
и да натиска, изпраща, купува или изтрива каквото можете вие.

- Клиентът има достъп само до разделите, които притежава: разделите,
  които сте избрали, разделите, които той е отворил, и разделите, които
  плъзнете в неговата група.
- Клиентът **може да чете данни на целия браузър, например
  бисквитките**. Не може да променя състоянието на целия браузър:
  добавянето или изчистването на бисквитки и даването на разрешения се
  отказват.
- Опциите на сървъра `--allowed-origins` и `--blocked-origins` **не са
  граница на сигурност**, според документацията на Playwright MCP.

### 8.2 Кога да разрешите и как да ограничите

- Одобрявайте само връзка, която сте стартирали сами, от клиент, на
  когото имате доверие, за задача, която сте поискали.
- Дайте му най-малкото раздели, нужни за задачата, или го оставете да
  започне от нов празен раздел.
- Останете при браузъра и наблюдавайте групата раздели, докато работи.
  Помолете го да спре или го изключете (8.4), ако направи нещо, което
  не сте поискали.
- Най-добре: използвайте отделен профил в Chrome за автоматизация, с
  влизане само в сайтовете, които са нужни на ИИ. Разширението и
  токенът му са за всеки профил поотделно. Сървърът се свързва с
  профила `Default`, освен ако не добавите
  `--profile-dir-name "<папка на профила>"` към аргументите му.

### 8.3 Токенът: пропускане на въпроса за одобрение

Без токен одобрявате всяка нова връзка ръчно. С токен разширението
приема клиента, без да пита.

1. Изберете иконата на разширението. Отваря се страницата **Manage
   clients**.
2. Копирайте стойността `PLAYWRIGHT_MCP_EXTENSION_TOKEN`, показана там.
3. Дайте я на сървъра. За Claude Desktop добавете блок `env` редом с `args`
   в `claude_desktop_config.json`, след това рестартирайте приложението:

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

За Claude Code премахнете сървъра и го добавете отново с токена:

```bash
claude mcp remove playwright-extension
```

```bash
claude mcp add --scope user --env PLAYWRIGHT_MCP_EXTENSION_TOKEN=<YOUR_TOKEN> playwright-extension -- npx @playwright/mcp@latest --extension
```

Токенът е парола за вашия браузър. Всеки, който го има, може да свърже
клиент, без да бъде питан. Не го слагайте в споделени файлове: никога в
`.mcp.json` на проект, който отива в системата за контрол на версиите.

### 8.4 Как да отнемете достъпа

- **Един клиент:** на страницата **Manage clients** прекъснете връзката с него.
  Групата му раздели остава, оцветена в сиво.
- **Токенът:** на същата страница сменете токена. Старият спира да
  работи; дайте новия само на клиентите, които трябва да го запазят.
- **Сървърът:** в Claude Code, `claude mcp remove playwright-extension`;
  в Claude Desktop изтрийте записа му от `claude_desktop_config.json` и
  рестартирайте приложението.
- **Всичко:** в Chrome отворете менюто (три точки) > **Extensions** >
  **Manage extensions** и изключете Playwright Extension или го
  премахнете с **Remove**.

## 9. Отстраняване на проблеми

| проблем | какво да направите |
|---|---|
| `node` или `npx` не се намира | Инсталирайте Node.js (3.1 или 3.2) и отворете **нов** терминал. На Linux с nvm първо изпълнете `\. "$HOME/.nvm/nvm.sh"`. |
| Node.js е по-стар от 20 | `@playwright/mcp` изисква Node.js 20 или по-нов. Инсталирайте LTS версията (3.1 или 3.2). |
| Claude Desktop не показва сървъра | Проверете JSON (запетаи, скоби). Излезте напълно от приложението и го стартирайте отново. Прочетете журналите (по-долу). |
| `claude mcp list` казва `Failed to connect` | Изпълнете `npx @playwright/mcp@latest --version` в същия терминал, за да видите дали npx може да го стартира **(флагът `--version`: непроверено)**. |
| На Windows (без WSL) Claude Code не може да стартира `npx` | Опитайте `cmd /c` пред командата: `claude mcp add --scope user playwright-extension -- cmd /c npx @playwright/mcp@latest --extension` **(непроверено: не е намерено в текущата документация на Claude Code)**. |
| В Chrome не се отваря страница за одобрение | Chrome трябва да работи, с включено Playwright Extension, в профила, с който се свързва сървърът (`Default`, освен ако е зададено `--profile-dir-name`). |
| Страница не може да бъде управлявана | Chrome не може да отстранява грешки в страница, която съдържа рамка с ограничен адрес (`chrome://`, `chrome-extension://` или собствена схема). Причина може да е друго разширение, което добавя рамки във всяка страница: изключете го за сайта или използвайте профил без него. |
| Токенът спря да работи | Бил е сменен или принадлежи на друг профил в Chrome. Копирайте текущия от **Manage clients** (8.3). |

Журналите на Claude Desktop: `mcp.log` съдържа журнала на MCP
връзките, а `mcp-server-<name>.log` изхода за грешки на всеки сървър.

| система | папка с журнали |
|---|---|
| Windows | `%APPDATA%\Claude\logs` |
| Linux | `~/.config/Claude/logs` |

На Windows покажете журналите на MCP в PowerShell:

```powershell
type "$env:AppData\Claude\logs\mcp*.log"
```

На Linux:

```bash
cat ~/.config/Claude/logs/mcp*.log
```

## 10. Източници

Прочетени на 2026-12-10:

- MCP сървър Playwright (README, `--extension`): https://github.com/microsoft/playwright-mcp
- Playwright Extension (инсталиране, токен, Manage clients, сигурност, проблеми): https://github.com/microsoft/playwright/tree/main/packages/extension
- Разширението в Chrome Web Store: https://chromewebstore.google.com/detail/playwright-extension/mmlmfjhmonkocbjadbfplnigmagldckm
- Версия на `@playwright/mcp` и изискване за Node.js: https://registry.npmjs.org/@playwright/mcp/latest
- Инсталиране и изисквания на Claude Code: https://code.claude.com/docs/en/setup
- Claude Code и MCP (`claude mcp add`, обхвати, `.mcp.json`): https://code.claude.com/docs/en/mcp
- Claude Desktop и локални MCP сървъри (конфигурационен файл, журнали): https://modelcontextprotocol.io/docs/develop/connect-local-servers
- Изтегляне на Claude Desktop и планове: https://claude.com/download
- Claude Desktop на Linux (бета): https://code.claude.com/docs/en/desktop-linux
- Изтегляне на Node.js и LTS: https://nodejs.org/en/download
- nvm: https://github.com/nvm-sh/nvm
- Инсталиране на Chrome: https://support.google.com/chrome/answer/95346
- Добавяне, изключване и премахване на разширения в Chrome: https://support.google.com/chrome_webstore/answer/2664769

<!-- public: true -->
