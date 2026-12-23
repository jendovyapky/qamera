import SwiftUI

/* Okno „Co je nového“ v appce bez webu: ukáže se jednou po aktualizaci (po intru), nový uživatel ho nevidí.
   Ke každé verzi appky, kterou Honza dostane, dopsat položky nahoru (krátce, česky, <b>…</b> = tučně). */
enum AppNews {
    static let list: [(v: String, items: [String])] = [
        ("0.8.105", [
            "<b>Záběry se neztratí</b> – když appka při natáčení spadne nebo dojde místo, natočená část klipu zůstane. Role zmizí, až když jsou uložené všechny snímky.",
            "<b>Vložení úprav a recepty</b> už do jiné fotky nepřenášejí expozici a bílou z focení (u fotek vyfocených od téhle verze).",
            "Export z editoru počká na masky a hloubku. Žlutý bod zmizí, až fotku opravdu uložíš, a nedostane ho fotka, kterou jen otevřeš.",
            "Importované fotky nemají přehnanou záři a náhledy v galerii ukazují správný film.",
            "Smazaný nebo přejmenovaný vlastní film nezmění staré fotky.",
        ]),
        ("0.8.104", [
            "<b>Nový vzhled foťáku</b> – světlo, samospoušť a přední kamera jsou nahoře na jedno ťuknutí, expozice je na žlutém displeji a film je jen kazeta u spouště.",
            "<b>Výběr filmu po skupinách</b> – Barevné, Kino, Černobílé a Moje. Osm vzorků ukáže, jak film nakreslí pleť, nebe nebo zeleň.",
            "<b>Pomůcky u palce</b> – dlaždice místo dlouhého seznamu, zapnuté svítí žlutě.",
            "<b>Editor</b> – fotka od kraje ke kraji, větší náhledy filmů a u úprav hodnota, když ji změníš. Ťuknutí na fotku ji otevře přes celou obrazovku.",
            "<b>Galerie po dnech</b> – větší fotky, filmy jako kazety, pod lupou hledání podle filmu, data i barvy. Žlutý bod = upravená fotka, kterou jsi ještě neexportoval.",
        ]),
        ("0.8.103", [
            "Fotka se zoomem má stejný jas jako hledáček.",
        ]),
        ("0.8.102", [
            "Blob karta je v editoru v Efektech vedle Hloubky.",
        ]),
        ("0.8.101", [
            "Filtr před objektivem už nerozlévá barvu světel (LED) do bílé a nezamlží hledáček.",
            "Editor zase vypadá jako hledáček – 10bitový originál je zatím vypnutý.",
        ]),
        ("0.8.100", [
            "<b>Světla bez stropu</b> – nové fotky si navíc ukládají 10bitový originál. Když fotku ztmavíš, slunce a nebe kolem něj zůstanou měkké místo šedého fleku.",
        ]),
        ("0.8.99", [
            "<b>Klip se neztratí</b> – při hovoru, zamčení nebo odchodu z appky se natočené uloží. Objektiv se během natáčení přepnout nedá.",
            "<b>Přední kamera a světlo</b> jsou zpátky v Pomůckách.",
            "Záře v editoru, exportu a hledáčku je stejná, masky drží nastavenou sílu, Blob karta a arch mají i masky, Bokeh a Fusion.",
            "Mist filtr už nedělá z malých světel tmavé tečky. Černobílé filmy mají grain podle citlivosti (PAN50 nejjemnější).",
        ]),
        ("0.8.98", [
            "<b>Mist filtry</b> – Glimmerglass, Black Pro-Mist a CineBloom jako sklo před objektivem: záře kolem světel podle fyzikálního modelu ze spektrafilmu. Ve foťáku v Pomůckách, v editoru v nastavení filmu (se sílou).",
            "<b>Nové filmy LPUR a LTUR</b> – ve stylu LomoChrome Purple (zeleň do fialova) a Turquoise (nebe do oranžova).",
        ]),
        ("0.8.97", [
            "<b>Fotka z klipu</b> – v klipu ťukni na FOTKA, najdi snímek a ulož ho. Bere se z originálu, takže film i úpravy jdou měnit jako u každé fotky.",
            "<b>Správné datum ve Fotkách</b> – export se zařadí podle toho, kdy jsi fotil, ne kdy jsi exportoval.",
            "<b>Nevyvolané záběry</b> – když se klip nepovede vyvolat, najdeš ho v galerii: + → Úložiště. Jde zkusit znovu, uložit do Fotek nebo smazat.",
            "Hlídání místa před natáčením a menší zátěž, když se telefon přehřívá.",
        ]),
        ("0.8.96", [
            "<b>Věrnější LED a neony</b> – film dostane i syté barvy, které se dřív ořízly. Platí pro nové fotky, hledáček a klipy; běžné barvy a starší fotky zůstávají stejné.",
        ]),
        ("0.8.95", [
            "<b>Galerie se rozevře z náhledu</b> ve foťáku a fotky naskočí postupně, zavření se vrátí zpátky do náhledu.",
            "<b>Blob karta z editoru</b> – ikona v horní liště, vezme fotku i s aktuálními úpravami.",
            "Blob karta: větší karta, změna tvaru s prolnutím, jezdec posuvníků už nepřesahuje dráhu.",
        ]),
        ("0.8.94", [
            "<b>Blob karta</b> – podrž fotku v galerii → Blob karta. Fotka v tvaru (kytky, hvězdy, ptáci…), barvy z fotky, Dissolve, MIX, kreslený tvar i tvar z fotky, export PNG do Fotek.",
        ]),
        ("0.8.93", [
            "<b>Bodové měření</b> – zapneš v Pomůckách. Ťuknutí změří bod a ukáže, jak vyjde ve fotce (světla, střed, stíny).",
            "<b>Úpravy klipu</b> – v režimu KLIP teplota, kontrast, saturace, grain a halation živě v hledáčku i v klipu.",
            "<b>Film scan</b> – z fotky, která se ti líbí, najde nejbližší film a přidá jen posun barev. Uložíš ho jako vlastní film.",
            "<b>Dlouhá expozice z ruky</b> – gyroskop srovnává snímky, rozmazání třesem je menší.",
            "<b>Klip se vyvolá i na pozadí</b>, když z appky odejdeš.",
            "<b>Návrat po pádu</b> – appka otevře, kde jsi byl, úpravy v editoru se ukládají průběžně.",
            "<b>Export z DNG ve velkém</b> – fotka s uloženým 48Mpx DNG se exportuje v plném rozlišení (až 8192 px).",
            "<b>Zkratky a Akční tlačítko</b> – akce „Foťák Qamera“ otevře foťák s vybraným filmem a režimem, klidně rovnou vyfotí.",
            "<b>Sdílení filmu</b> – vlastní film pošleš jako soubor .qfilm, otevřením se přidá do Qamery.",
            "Haptika po zaostření, „zrno“ se teď všude jmenuje grain.",
        ]),
    ]
    static var current: String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "?" }
    /// co ukázat (nil = nic): položky pro aktuální verzi, jen po aktualizaci
    static func pending(force: Bool = false) -> (String, [String])? {
        let d = UserDefaults.standard, cur = current
        let seen = d.string(forKey: "newsSeen")
        guard let e = list.first(where: { $0.v == cur }) ?? (force ? list.first : nil) else { if seen == nil { d.set(cur, forKey: "newsSeen") }; return nil }
        if force { return (e.v, e.items) }
        if seen == cur { return nil }
        d.set(cur, forKey: "newsSeen")
        // nový uživatel (prázdná galerie a ještě nic neviděl) okno nedostane
        if seen == nil, GalleryStore.summary().n == 0 { return nil }
        return (e.v, e.items)
    }
}
