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

## Later rounds, straight from tools/sum.py (median [min..max])

Fair mode, /channel/alerts, repeat then first visit (u, v); direct comparison of preload and one frame file (w)
```
repeat cmap         n=6 firstMsg 1239 [1157..1364] bars 1026 [958..1143] busy 739 [707..832] longtask>50 312 [253..380] parse+compile 178 [161..194] bg 37 [30..95] js 0/0KB
repeat group        n=6 firstMsg 843 [775..874] bars 631 [578..655] busy 602 [576..684] longtask>50 177 [165..193] parse+compile 174 [164..187] bg 14 [9..31] js 0/0KB
repeat n471         n=6 firstMsg 1221 [1106..1288] bars 1047 [943..1118] busy 624 [581..670] longtask>50 200 [152..274] parse+compile 24 [17..45] bg 347 [277..526] js 0/0KB
repeat plain        n=6 firstMsg 1249 [1126..1306] bars 1039 [926..1078] busy 765 [716..804] longtask>50 316 [265..346] parse+compile 189 [180..198] bg 36 [15..78] js 0/0KB
repeat rare         n=6 firstMsg 1235 [1162..1363] bars 1016 [942..1113] busy 786 [732..836] longtask>50 278 [191..387] parse+compile 190 [172..196] bg 27 [17..40] js 0/0KB
first  cmap         n=6 firstMsg 5125 [4936..5622] bars 4945 [4734..5382] busy 631 [586..699] longtask>50 186 [146..252] parse+compile 143 [138..186] bg 11 [10..14] js 189/513KB
first  group        n=6 firstMsg 4217 [4101..5392] bars 3466 [3429..3939] busy 710 [664..737] longtask>50 154 [138..199] parse+compile 159 [148..165] bg 8 [7..10] js 121/590KB
first  n471         n=6 firstMsg 5287 [4862..5499] bars 4973 [4634..5099] busy 541 [507..584] longtask>50 118 [105..132] parse+compile 15 [15..16] bg 105 [99..128] js 189/523KB
first  plain        n=6 firstMsg 5151 [5097..5465] bars 4949 [4836..5214] busy 610 [578..672] longtask>50 182 [142..205] parse+compile 148 [134..165] bg 12 [11..12] js 189/515KB
first  rare         n=6 firstMsg 4928 [4748..5228] bars 4748 [4574..4945] busy 625 [572..673] longtask>50 180 [154..206] parse+compile 145 [140..153] bg 11 [10..12] js 187/511KB

first  base         n=9 firstMsg 5188 [4991..5594] bars 5010 [4801..5267] busy 608 [571..698] longtask>50 185 [156..224] parse+compile 148 [135..156] bg 11 [10..14] js 189/515KB
first  early        n=9 firstMsg 4679 [4611..4739] bars 4502 [4445..4558] busy 542 [506..598] longtask>50 86 [85..100] parse+compile 138 [134..145] bg 12 [11..17] js 188/513KB
first  group        n=9 firstMsg 4448 [3918..4758] bars 3580 [3402..3941] busy 706 [584..772] longtask>50 150 [139..229] parse+compile 161 [141..178] bg 8 [7..10] js 126/599KB
first  groupearly   n=9 firstMsg 3919 [3817..4213] bars 3764 [3662..4048] busy 484 [455..523] longtask>50 83 [78..100] parse+compile 137 [131..140] bg 8 [7..9] js 85/475KB

all p+q rounds, n=12
repeat base         n=12 firstMsg 1274 [1228..1385] bars 1056 [1009..1146] busy 777 [694..878] longtask>50 298 [246..381] parse+compile 182 [168..225] bg 32 [12..48] js 0/0KB
repeat early        n=12 firstMsg 1231 [1190..1254] bars 1047 [1004..1075] busy 740 [633..936] longtask>50 236 [137..429] parse+compile 182 [152..240] bg 55 [25..123] js 0/0KB
repeat hint         n=12 firstMsg 1259 [1210..1321] bars 1068 [1029..1124] busy 693 [610..779] longtask>50 250 [154..344] parse+compile 16 [10..38] bg 448 [344..578] js 0/0KB
repeat hint3        n=12 firstMsg 1276 [1204..1327] bars 1060 [989..1111] busy 730 [655..785] longtask>50 264 [214..368] parse+compile 94 [82..121] bg 88 [63..119] js 0/0KB
first  base         n=12 firstMsg 5331 [5090..5581] bars 5073 [4842..5396] busy 648 [571..672] longtask>50 192 [179..206] parse+compile 148 [135..161] bg 12 [11..17] js 189/515KB
first  early        n=12 firstMsg 4681 [4615..4911] bars 4498 [4428..4730] busy 569 [538..599] longtask>50 94 [87..104] parse+compile 138 [132..162] bg 13 [12..16] js 188/513KB
first  hint         n=12 firstMsg 5211 [4964..5489] bars 4821 [4705..5217] busy 562 [516..615] longtask>50 140 [101..188] parse+compile 11 [10..20] bg 118 [112..150] js 189/519KB
first  hint3        n=12 firstMsg 5269 [4884..5651] bars 5053 [4706..5319] busy 600 [530..630] longtask>50 154 [124..193] parse+compile 79 [73..94] bg 47 [46..51] js 189/515KB
```

4x mode, start page / (m first, n repeat)
```
first  group        n=6 firstMsg 2770 [2720..2968] bars 2773 [2720..2968] busy 897 [862..993] longtask>50 613 [582..676] parse+compile 322 [295..334] bg 5 [5..9] js 33/347KB
first  lazyhyd      n=6 firstMsg 6659 [6157..7098] bars 6782 [6160..7613] busy 1926 [1793..2158] longtask>50 954 [844..1138] parse+compile 371 [322..426] bg 12 [12..14] js 246/663KB
first  plain        n=6 firstMsg 4144 [3734..4479] bars 4144 [3736..4479] busy 1170 [1018..1271] longtask>50 777 [604..828] parse+compile 335 [278..353] bg 9 [8..10] js 145/416KB
repeat group        n=6 firstMsg 1142 [937..1307] bars 1142 [937..1308] busy 918 [849..1023] longtask>50 620 [475..729] parse+compile 329 [268..347] bg 10 [6..26] js 0/0KB
repeat lazyhyd      n=6 firstMsg 1892 [1825..1951] bars 1893 [1827..1951] busy 1360 [1357..1494] longtask>50 710 [613..773] parse+compile 377 [356..410] bg 31 [14..111] js 0/0KB
repeat plain        n=6 firstMsg 1778 [1684..2180] bars 1778 [1684..2181] busy 1411 [1339..1457] longtask>50 735 [691..865] parse+compile 332 [319..352] bg 35 [23..48] js 0/0KB
```

## One frame file and releases
Today two files hold the names of the others and change with nearly every release: 93 KB + 39 KB = 132 KB gzip.
With one frame file they are 91 KB + 128 KB = 219 KB. Computed from one build each, not from real releases.
The frame file holds 201 of our source files. In the last 7 days 32 of 155 commits under csi-spl-wui/src and i18n touched one of them.
In the 6 CI steps above, 2 touched one. With stable file names only those would re-download the frame file ; built once: with the frame file and stable names, a small settings edit changed 2 of 859 files, 3 KB gzip.
