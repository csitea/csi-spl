# SPL-9955: web app loads and starts less code, raw numbers (c-334, work in progress)

Tree 7fd169ad94, node 22.24.0, Chrome 158, box csi-ysg-deb-box (shared, load 5..17). Median [min..max].
Installed: nuxt 4.6.4, vite 8.3.8, vue 3.5.45, rolldown 1.2.19. Nothing in the app was changed or pushed.

Two lab modes, both phone 390x844, HTTP/2, `/channel/alerts` with mock data:
- "4x": CPU 4x + 150 ms + 1.6 Mbit/s. Chrome slows only the MAIN thread, so background compile looks free.
- "fair": no CPU slowdown, 2 cores, first visits still on the slow network. All threads equally fast.
Neither is a real phone.

## Sizes (gzip bytes, 1 build each; JS named up front)
| build | 200.html | index.html |
|---|---|---|
| plain (baseline) | 157860 (br 137022), 3 files | 340521 (br 299435), 110 files |
| lazy hydration (top bar, sidebar) | 158020 | 260191, 67 files |
| rarely used parts lazy | 157813 | 331272, 103 files |
| messages first (late) | 157858 | 340466 |
| one shell chunk (group) | 155424 | 304080, 6 files |
| nuxt 4.7.1 + vue 3.5.48 | 160604 | 347609 |
| chunkImportMap (html grows 6.5 -> 22.3 KB) | 156476 | 338201 |

## 4x mode
| build | visit | n | first message ms | bars ms | main thread busy ms | parse+compile ms |
|---|---|---|---|---|---|---|
| base | first | 6 | 6843 [6310..7220] | - | 2197 [2090..2409] | 526 |
| early preload | first | 6 | 6655 [5934..7366] | - | 2230 [2125..2458] | 518 |
| compile hints, 188 files | first | 6 | 6072 [5603..6777] | - | 1737 [1563..2012] | 29 |
| hints + early | first | 6 | 5840 [5519..6779] | - | 1622 [1465..1670] | 22 |
| base | repeat | 6 | 3060 [2748..3382] | - | 2150 [1901..2234] | 517 |
| compile hints | repeat | 6 | 2399 [2255..2440] | - | 1454 [1378..1556] | 27 |
| plain | first | 6 | 6893 [6621..7188] | 6141 [5867..6447] | 2250 [2109..2274] | 501 |
| lazy hydration | first | 6 | 5170 [4972..5769] | 6284 [5916..7512] | 1474 [1444..1671] | 392 |
| messages first | first | 6 | 5652 [5280..6126] | 7709 [6800..8301] | 1450 [1380..1488] | 376 |
| plain | repeat | 6 | 2979 [2721..3768] | 2216 [2099..2726] | 2091 [1904..2763] | 539 |
| lazy hydration | repeat | 6 | 2217 [2088..2306] | 2573 [2474..2669] | 1366 [1204..1465] | 406 |
| messages first | repeat | 6 | 2043 [1955..2211] | 3183 [3044..3300] | 1262 [1152..1352] | 366 |

"busy" stops at the first message, so for the last two builds part of the work moved later, not away.

## Fair mode
| build | visit | n | first message ms | busy ms | parse+compile main / background ms |
|---|---|---|---|---|---|
| base | first | 8 | 5331 [5217..5581] | 648 | 148 / 12 |
| early preload | first | 8 | 4707 [4632..4909] | 572 | 140 / 13 |
| hints, 188 files | first | 8 | 5199 [4964..5489] | 564 | 11 / 118 |
| hints, 3 entry files | first | 8 | 5269 [5086..5453] | 600 | 79 / 47 |
| base | repeat | 8 | 1266 [1228..1309] | 777 | 187 / 28 |
| early preload | repeat | 8 | 1229 [1190..1248] | 752 | 180 / 55 |
| hints, 188 files | repeat | 8 | 1270 [1221..1321] | 730 | 16 / 427 |
| hints, 3 entry files | repeat | 8 | 1259 [1238..1327] | 730 | 91 / 81 |

Reading: compile hints give no first-message gain in fair mode; the 4x gain is mostly the lab. Early preload is a clear
gain in fair mode (ranges do not touch) and unclear in 4x mode.

## Fetched without a click (n=1 each, 4x mode)
/channel/alerts: 219 files 549 KB before the first screen, then 70 files 152 KB. /lobby: 213/543, then 73/154. /: 170/448, then 190/359.
Live start page (curl): 110 modulepreload, 20 stylesheets, 188 prefetch links held in a template, 318 distinct names.
Live /lobby and /channel/general: 3 modulepreload, 1 stylesheet, 190 held prefetch links.

## Release cost (first screen ~130 files, 362 KB gz; 7 CI bundles, 6 steps)
Changed KB: 139, 133, 152, 0, 178, 167. With a delta: 0.8, 0.7, 3.4, 0, 8.5, 5.7.
Small settings edit: 98 KB in 3 files today, 3 KB in 2 files with chunkImportMap (n=1).
Live /_nuxt file: br and gzip only; asked for zstd it answers uncompressed, asked for dcb/dcz it answers br.
