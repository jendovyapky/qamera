# Hledáček × editor (film P800C, ProRAW 12, zoom 2×)

Rozbor 22. 12. 2026. Podklady: dvě dvojice screenshotů, deník appky a kód ve stavu `15ee48b`. Kód jsem neměnil(a).

## Závěr
- **Dvojice z 11:46 má skoro stejné barvy i jas.** Po sesazení obou obrazů je rozdíl ΔE 2,4, jas +0,8 L*. Editor má jen víc drobného kontrastu.
- **Dvojice 11:32 / 11:34 se opravdu liší, ale není to stejný záběr.** Hledáček je o 4 minuty novější a kamera v něm exponovala o 0,7 EV víc.
- **Všechny čtyři screenshoty jsou z 0.8.100 (117).** V deníku z té doby není žádný řádek z 0.8.101 ani 0.8.102. O tom, jestli pomohla oprava 0.18.144, tedy neříkají nic.
- Skutečné chyby v cestě fotky existují (níže), ale tyhle dva obrázky z nich „úplně jiný vzhled“ nedokazují.

## Měření

### Dvojice 11:46 (stejná scéna, fotka chvíli po screenshotu)
| Plocha | Editor RGB | Hledáček RGB |
|---|---|---|
| dveře uprostřed | 205 181 156 | 204 179 152 |
| zeď vlevo | 151 125 115 | 151 125 114 |
| růžová | 171 11 77 | 168 7 77 |
| modrá zeď | 0 65 102 | 0 65 100 |
| černý panel | 31 25 23 | 30 24 20 |

Hledáček tu nemá zvednutou černou, takže mléčný závoj v něm není.
Drobný kontrast (do 1 px) má editor 7,7 a hledáček 5,8, tedy o třetinu vyšší; do 12 px už jen o 9 %.
Obraz pro kontrolu je mimo repo, ve složce poznámek: `hledacek-vs-editor-1146.png` (nahoře editor, dole hledáček).

### Dvojice 11:32 / 11:34
| | čas | ISO | závěrka |
|---|---|---|---|
| fotka (hledáček před spouští) | 11:30:52 | 381 | 1/50 |
| screenshot hledáčku | 11:34 | 617–626 | 1/50 |

To je +0,7 EV. Na plochách vychází hledáček světlejší zhruba o 0,5–1,2 EV (ruční výběr ploch, hrubý odhad). Jiný je i záběr a snímek filmu na monitoru.

## Příčiny podle vlivu

### 1. Srovnává se jiný okamžik (jistota vysoká)
Automatika mezi 11:30 a 11:34 změnila ISO. Srovnávat jde jen screenshot pořízený těsně před spouští, na nehybné scéně.

### 2. Expozice RAW se při 2× měří z jiného výřezu (potvrzené v kódu i v deníku)
- `CameraEngine.measureMean` měří snímek hledáčku, který je už přiblížený 2×.
- `RawDevelop.develop` (řádek s `targetMean`) ten jas nastaví jako průměr **celého nepřiblíženého** RAW.
- Chybu pak dorovná `CaptureSave.gains` / `applyGains`, ale až na 8bitovém obrazu za ramenem.

Zisky z deníku (zelená):
| Zoom | zisky |
|---|---|
| 1× (4 fotky) | 1,04 · 1,03 · 0,94 · 0,96 |
| 2× (7 fotek) | 1,02 · 1,00 · 1,46 · 1,24 · 1,14 · 0,60 · 0,68 |

U obou zkoumaných fotek se RAW nejdřív zesvětlil o 0,55–0,73 EV moc a pak ztmavil. Střed po srovnání sedí, ale strop světel klesne z +3,5 EV asi na +2,8 až +2,9 EV. Nebe a lampy pak můžou být plošší než v hledáčku.

**Oprava:** předat do `RawCapture` a `RawDevelop.develop` stejný výřez, jaký používá `CaptureSave.cropRect` (`ar`, `z`, `va`), a průměr `ls` počítat jen v něm. Zisky pak vyjdou blízko 1. Zbylé zisky násobit ve float před ramenem, ne přes 8bitovou tabulku; `bloblog` je dostane stejně.

### 3. Barva se srovnává podle snímku starého asi 2 s (riziko, vliv nezměřený)
`viewRef` se bere před zastavením kamery, RAW vzniká 1,6 s po spoušti. Na monitoru běželo video, takže se obsah mohl změnit. U fotky 11:30 vyšly zisky 0,574 / 0,602 / 0,785, tedy modrá o 0,38 EV víc než zelená; u 11:46 jen o 0,10 EV. Strop ±0,6 EV na barvu takový posun pustí.

**Oprava:**
1. RAW session dostane bílou z hledáčku vždy, ne jen při zámku (dnes `wbLockNow`).
2. Barevnou část zisku omezit na ±0,15 EV.
3. Když se `viewRef` a RAW liší rozložením jasu, ne jen posunem, použít jen společný zisk bez barvy.

Bod 1 je potřeba ověřit na telefonu: jestli se zisky propíšou do bílé v DNG.

### 4. Editor je ostřejší a kontrastnější v detailu (změřené, příčina pravděpodobná)
- Hledáček při 2× s open gate má skutečných jen asi 960×720 bodů zvětšených na 1512×1134. Fotka má 2016×1512.
- RAW filtr nechává výchozí doostření Applu: deník `ostrost 1.00 kontrast 0.10 detail 0.50`.

**Oprava:** pro nové fotky vypnout ostrost, kontrast a detail (`RawDevelop.rawFilter`, dnes jen v `clean`). Nejdřív porovnat pokus A × B z jednoho DNG, ať fotka nezměkne moc. Rozlišení hledáčku je dané formátem s logem; bez open gate má 16:9 4K a při 2× bude ostřejší.

### 5. Mist v 0.8.100 počítal každou cestou jinak (v kódu potvrzené, na screenshotech ho nevidím)
V 0.8.100 hledáček přičítal energii z mapy světel (`uHE` 4), editor s 10bit zdrojem ne (`uHE` 0). Se zapnutým filtrem to dělalo závoj jen v hledáčku. **0.18.144 to srovnala** pro obě cesty. Jestli byl filtr zapnutý, z deníku poznat nejde.

### 6. Záře u nejjasnějších světel (v kódu, vliv malý)
Průchod `qhi` má pro hledáček režim 1 (strop 0,985) a pro fotku režim 2 (strop 0,9995). U přepálené lampy tak může mít fotka až asi dvojnásobnou energii bloomu.
**Oprava:** stejný strop pro obě cesty. Zdroj hledáčku je taky ve float.

## Co příčinou není
- **P:** hledáček i fotka ho berou ze stejného `CamBrain` (film, bílá, mist, `exp`). EV kamery bylo 0 a `eb` taky 0.
- **Barevný prostor:** obě plochy Metalu jsou sRGB a zdroj z P3 převádí stejný průchod. Potvrzuje to shoda ploch z 11:46.
- **Vinětace, tabulka filmu, hodnoty shaderu:** stejná cesta, plochy sedí.

## Doporučený postup
1. Nainstalovat 0.8.102 a zopakovat test: nehybná scéna bez videa, screenshot hledáčku a hned spoušť, jednou 1× a jednou 2×, mist vypnutý.
2. Opravit bod 2 (výřez při měření). Je nejjistější a týká se každé fotky s digitálním zoomem.
3. Zapisovat do deníku mist, `P.exp`, `P.awb`, `eb`, `viewMean`, průměr výřezu RAW a zbytkový rozdíl po ziscích. Příště půjde příčinu určit bez screenshotů.
4. Potom body 3, 4 a 6. Změny jen pro nové fotky.

10bit zdroj (`useLog`) bych kvůli těmhle screenshotům natrvalo nezavrhoval(a): fotka z 11:46 vznikla s ním a s hledáčkem v ploše sedí. Bílé fleky v Bokehu jsou samostatný problém, ten jsem neřešil(a).

## Omezení
Měřeno ze screenshotů, ne z originálů. Sesazení má chybu 1–4 px. Žena na monitoru se mezi snímky trochu pohnula.
