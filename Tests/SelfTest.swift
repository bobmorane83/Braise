import AppKit
import CryptoKit

/// Partie Intel de l'app, traduite par Rosetta sur un Mac Apple Silicon.
let isTranslated: Bool = {
    var v: Int32 = 0, size = MemoryLayout<Int32>.size
    return sysctlbyname("sysctl.proc_translated", &v, &size, nil, 0) == 0 && v == 1
}()

/// Compilé seulement par `./test.sh`, jamais dans l'app publiée.
extension AppDelegate {
    /// Parcourt la vraie interface, avec des réglages à part. `shots` : dossier d'images facultatif.
    func selfTest(shots: URL?) {
        var ok = true, steps: [(wait: Double, run: () -> Void)] = []
        func check(_ name: String, _ v: Bool) { print(v ? "ok    " : "ÉCHEC ", name); ok = ok && v }
        func then(_ wait: Double, _ f: @escaping () -> Void) {
            steps.append((wait, f))
        }
        func shoot(_ v: NSView, _ name: String) {
            guard let shots else { return }
            for look in [NSAppearance.Name.aqua, .darkAqua] {
                let old = v.window?.appearance
                v.window?.appearance = NSAppearance(named: look)
                let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: rep)
                let img = NSImage(size: v.bounds.size, flipped: false) { r in
                    NSColor(white: look == .aqua ? 0.96 : 0.15, alpha: 1).setFill()
                    r.fill()
                    rep.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    return true
                }
                try? pngData(img, scale: 2).write(to: shots.appendingPathComponent("\(name)-\(look == .aqua ? "clair" : "sombre").png"))
                v.window?.appearance = old
            }
        }
        // Sous Rosetta, le premier lancement traduit l'app : la barre met plus longtemps à être prête.
        setvbuf(stdout, nil, _IOLBF, 0)   // chaque ligne sort tout de suite, même vers un fichier
        then(ProcessInfo.processInfo.environment["BRAISE_DEPART"].flatMap(Double.init) ?? (isTranslated ? 6 : 1)) {
            self.popover.behavior = .applicationDefined   // un clic ailleurs ne doit pas fausser le test
            check("une seule icône par défaut", self.config.bar == [.auto] && self.items.count == 1)
            let missing = Metric.allCases.filter { !self.config.available.contains($0) }.map(\.title)
            print("       absents de ce Mac :", missing.isEmpty ? "aucun" : missing.joined(separator: ", "))
            self.items[.auto]?.button?.performClick(nil)
            let w = self.items[.auto]?.button?.window
            print("       icône \(w?.frame ?? .zero), visible : \(w?.occlusionState.contains(.visible) ?? false), panneau ouvert : \(self.popover.isShown)")
        }
        // BRAISE_COURT=1 : saute le parcours des mesures pour répéter le reste rapidement.
        for m in Metric.allCases where ProcessInfo.processInfo.environment["BRAISE_COURT"] == nil {
            then(1) { if self.config.available.contains(m) { self.panel.press(m) } }
            then(!m.hasApps ? 0.8 : m == .net || m == .band ? 4 : 2.6) {   // les applis demandent deux relevés
                guard self.config.available.contains(m), let r = self.readings[m] else { return }
                check("\(m.title) \(r.display(m).replacingOccurrences(of: "\n", with: " ")), \(self.panel.detailCount) détails, \(m.hasApps ? "\(self.panel.listed?.count ?? -1) applis" : "sans applis")",
                      self.popover.isShown && self.shown == m && self.panel.detailCount > 0 && (!m.hasApps || self.panel.listed != nil))
                if !self.popover.isShown { print("         panneau fermé") }
                for d in r.details { print("         \(d.name) : \(d.name.hasPrefix("IP") ? "(masquée)" : d.value)") }
                if [.cpu, .net, .band, .wifi, .disk, .battery].contains(m) { shoot(self.panel.view, "panneau-\(m.rawValue)") }
            }
        }
        then(0.5) { self.openSettings() }
        then(1.5) {
            check("réglages ouverts, panneau refermé", self.settingsOpen && !self.popover.isShown)
            shoot(self.settings!.window.contentView!, "reglages")
            self.settings!.toggle(.auto)
            check("dernière icône protégée", self.items.count == 1)
            self.settings!.toggle(.metric(.ram))
            for t in Ember.themes {
                self.settings!.choosePalette(t.name)
                check("thème \(t.name)", self.config.palette == t.name && Ember.hex(Ember.color(1)) == t.hex[2] && Ember.hex(Ember.color(0)) == t.hex[0])
            }
            self.settings!.setCustom("00FF00FF", "0000FFFF")
            check("couleurs personnalisées (\(self.config.palette ?? "–"), chargé \(Ember.hex(Ember.color(1)) ?? "–"))", self.config.palette == "00FF00FF-0000FFFF" && Ember.hex(Ember.color(1)) == "0000FFFF")
            var worst = CGFloat.infinity
            for t in Ember.themes.map(\.name) + ["00FF00FF-0000FFFF", "FFFFFFFF-000000FF"] {
                Ember.palette = Ember.palette(t)
                for (look, ground) in [(NSAppearance.Name.aqua, Ember.paper), (.darkAqua, Ember.slate)] {
                    NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
                        for i in 0...10 { worst = min(worst, Ember.contrast(Ember.ink(Double(i) / 10).usingColorSpace(.sRGB)!, ground)) }
                    }
                }
            }
            Ember.palette = Ember.palette(self.config.palette)
            check("chiffres teintés lisibles, contraste minimal \(decimal(worst, 1))", worst >= 3.95)
            let plain = self.config.parts(.metric(.ram))
            self.settings!.togglePart(.metric(.ram), .tinted)
            check("teinte activée, reste inchangé", self.config.parts(.metric(.ram)) == plain.union(.tinted) && !self.config.parts(.metric(.cpu)).contains(.tinted))
            check("seuils de qualité", Quality.signal(-55) == .good && Quality.signal(-70) == .fair && Quality.signal(-82) == .poor
                  && Quality.internet([20, 30, 25]) == .good && Quality.internet([20, nil, 25]) == .fair && Quality.internet([180, 170]) == .fair
                  && Quality.internet([20, nil, nil]) == .poor && Quality.internet([nil]) == .poor && Quality.internet([]) == .unknown)
            self.settings!.choosePalette("Océan")
            check("liaison désactivée par défaut", self.config.link == .off && self.readings[.band]?.link == nil)
            self.settings!.chooseLink(.wifi)
            let base = self.items[.metric(.ram)]!.button!.image!.size.width
            for d in Density.allCases {
                self.settings!.chooseDensity(.metric(.ram), d)
                let now = self.items[.metric(.ram)]!.button!.image!.size.width
                check("densité \(d.title.lowercased()) : \(d.count(in: 38)) colonnes en barre, \(d == .normal ? 20 : d.count(in: 117)) en tuile, \(Int(now)) points",
                      self.config.density(.metric(.ram)) == d && self.config.density(.metric(.cpu)) == .normal && abs(now - base) <= 1 && d.count(in: 117) <= Density.samples)
            }
            check("ajout de la mémoire", Set(self.items.keys) == [.auto, .metric(.ram)])
            self.settings!.toggle(.auto)
            check("retrait du mode automatique", Set(self.items.keys) == [.metric(.ram)])
            let flat = self.items[.metric(.ram)]!.button!.image!.size
            self.settings!.togglePart(.metric(.ram), .stacked)
            let stack = self.items[.metric(.ram)]!.button!.image!.size
            check("valeur sous le libellé : \(Int(flat.width)) → \(Int(stack.width)) points", stack.width < flat.width && stack.height > flat.height)
            let w = stack.width
            self.settings!.togglePart(.metric(.ram), .columns)
            check("colonnes masquées, icône plus étroite", self.items[.metric(.ram)]!.button!.image!.size.width < w)
            let bare = self.items[.metric(.ram)]!.button!.image!.size.width
            self.settings!.chooseBackdrop("Prune")
            check("fond prune", self.config.background == "45203AFF" && self.items[.metric(.ram)]!.button!.image!.size.width == bare + 16)
            self.settings!.chooseBackdrop("Aucun")
            check("fond retiré", self.config.background == nil && self.items[.metric(.ram)]!.button!.image!.size.width == bare)
            self.settings!.chooseBackdrop("Nuit")
            self.settings!.chooseIcon(.metric(.ram), "Couches")
            check("icône à la place du libellé", self.config.icon(.metric(.ram), .ram) == "square.stack.3d.up" && self.config.icon(.metric(.cpu), .cpu) == nil)
            self.settings!.chooseIcon(.metric(.ram), "Texte")
            check("retour au texte, même largeur", self.config.icon(.metric(.ram), .ram) == nil && self.items[.metric(.ram)]!.button!.image!.size.width == bare + 16)
            self.settings!.chooseIcon(.auto, "Icône")
            check("icône en mode automatique", self.config.icon(.auto, .gpu) == "display")
            check("Wi-Fi : icône seule par défaut", self.config.icon(.metric(.wifi), .wifi) == "wifi" && self.config.parts(.metric(.wifi)) == .label)
            self.settings!.chooseIcon(.metric(.cpu), "Puce")
            let n = self.panel.tileCount
            self.settings!.togglePanel(.gpu)
            check("tuile retirée du panneau", self.panel.tileCount == n - 1)
            self.store.removeObject(forKey: "panel")
            self.config.bar = self.config.bar.filter { $0 != .auto } + Slot.all.filter { $0 != .auto && self.config.has($0) && !self.config.bar.contains($0) }
        }
        then(2.5) {
            let l = self.readings[.band]?.link
            check("signal Wi-Fi : \(l?.quality.title ?? "–")", l != nil && l!.quality != .unknown)
            for d in l?.details ?? [] { print("         \(d.name) : \(d.value)") }
            self.settings!.chooseLink(.internet)
        }
        then(8) {
            self.readings[.battery]?.charging = false   // en charge, la pile verte remplace l'icône choisie
            let l = self.readings[.band]?.link
            check("liaison Internet : \(l?.quality.title ?? "–")", l != nil && l!.quality != .unknown)
            for d in l?.details ?? [] { print("         \(d.name) : \(d.value)") }
            check("tout afficher : \(self.items.count) icônes", self.items.count == self.config.available.count)
            for s in self.config.bar { print("         \(s.title) à x=\(Int(self.items[s]?.button?.window?.frame.minX ?? -1))") }
            check("menu réduit à l'essentiel", self.buildMenu().items.map(\.title) == ["Réglages…", "Mises à jour…", "Quitter Braise"])
            shoot(self.settings!.window.contentView!, "reglages-tout")
            let s = self.settings!
            for i in self.config.bar {
                let own = self.items[i]?.button?.image?.size ?? .zero, c = s.cell(i)!
                if c.scale < 1 { print("         \(i.title) réduit à \(percent(Double(c.scale)))") }
                c.performClick(nil)
                check("fiche \(i.title) : seule ouverte, dessin de \(Int(own.width)) points à taille réelle", s.selection == i && s.openSheets == 1 && c.isOn && c.scale == 1)
            }
            for i in [Slot.auto, .metric(.cpu), .metric(.band), .metric(.fan)] { s.select(i); shoot(s.window.contentView!, "fiche-\(i.key)") }
            s.select(nil)
            check("fiche Général", s.selection == nil && s.openSheets == 1)
            shoot(s.window.contentView!, "fiche-general")
            for m in [Metric.cpu, .temp, .fan] {
                let v = NSImageView(frame: NSRect(x: 0, y: 0, width: 130, height: 26))
                v.image = Ember.statusImage(m, history: [0.1, 0.2, 0.4, 0.7, 1, 0.8, 0.5, 0.3], value: m == .cpu ? "38 %" : m == .temp ? "47 °C" : "2350 tr/min",
                                            parts: [.all, .stacked])
                let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.contentView = v
                shoot(v, "empile-\(m.rawValue)")
            }
            let tight = Parts([.label, .value, .stacked])
            func width(_ m: Metric, _ v: String, _ p: Parts, _ least: CGFloat = 0) -> CGFloat { Ember.statusImage(m, history: [], value: v, minWidth: least, parts: p).size.width }
            let layouts: [Parts] = [.all, tight, [.all, .stacked], [.value], [.label, .value], [.columns, .value]]
            check("largeur constante quelle que soit la valeur", Metric.allCases.allSatisfy { m in
                layouts.allSatisfy { p in Set(["–", "2", m.widest, "123456789 tr/min"].map { width(m, $0, p) }).count == 1 } })
            check("toutes les icônes existent", Metric.allCases.allSatisfy { m in
                m.icons.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil } })
            let (above, beside) = (Ember.statusImage(.ram, history: [], value: "5 %", parts: tight, icon: "memorychip").size,
                                   Ember.statusImage(.ram, history: [], value: "5 %", parts: [.label, .value], icon: "memorychip").size)
            check("icône empilée ou à gauche : \(Int(above.width)) et \(Int(beside.width)) points", above.width < beside.width && above.height > beside.height)
            check("légende du stockage", PanelController.ratio("611 Go", "995 Go") == "611 / 995 Go" && PanelController.ratio("611 Go", "2,0 To") == "611 Go / 2,0 To")
            // Barre de stockage presque vide, moyenne, pleine, dans chaque thème.
            let bars = NSImageView(frame: NSRect(x: 0, y: 0, width: 440, height: 180))
            bars.image = NSImage(size: bars.frame.size, flipped: false) { _ in
                let old = Ember.palette
                for (i, t) in Ember.themes.enumerated() {
                    Ember.palette = Ember.palette(t.name)
                    for (j, v) in [0.04, 0.5, 0.97].enumerated() {
                        Ember.gauge(v, in: NSRect(x: 8 + CGFloat(j) * 145, y: 150 - CGFloat(i) * 34, width: 117, height: 20), [("611 / 995 Go", .center)], size: 10.5)
                    }
                }
                Ember.palette = old
                return true
            }
            let stage5 = NSWindow(contentRect: bars.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage5.isReleasedWhenClosed = false
            stage5.contentView = bars
            shoot(bars, "stockage")
            // Liste de points d'accès fictifs.
            let points = AccessPointList(frame: NSRect(x: 0, y: 0, width: 443, height: 158))
            func ap(_ id: String, _ n: String, _ l: Double, _ now: Bool = false) -> AccessPoint {
                AccessPoint(id: "aa:bb:cc:dd:0\(id):1\(id)", name: n, level: l, band: l > 0.5 ? "5 GHz" : "2,4 GHz", channel: l > 0.5 ? 36 : 6, secured: true, current: now) }
            let near = [ap("1", "Maison", 0.9, true), ap("2", "Maison", 0.55), ap("3", "Atelier", 0.4), ap("4", "Un nom de réseau vraiment très long pour cette ligne", 0.2)]
            let stage6 = NSWindow(contentRect: points.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage6.isReleasedWhenClosed = false
            stage6.contentView = points
            points.show(near, access: .granted, searched: true, joining: near[2].id, hovering: false)
            shoot(points, "points-acces")
            points.show([near[3], near[1], near[0]], access: .granted, searched: true, joining: nil, hovering: true)
            check("liste stable sous le pointeur", points.order == [near[0], near[1], near[3]].map(\.id))
            points.show([near[3], near[1], near[0]], access: .granted, searched: true, joining: nil, hovering: false)
            check("liste triée sinon", points.order == [near[3], near[1], near[0]].map(\.id))
            points.show([], access: .unasked, searched: false, joining: nil, hovering: false)
            check("sans autorisation, aucune ligne", points.count == 0)
            check("arcs Wi-Fi selon la réception", [-50.0, -65, -66, -75, -76, -85, -86, -110].map { SystemSampler.arcs(SystemSampler.reception($0)) } == [3, 3, 2, 2, 1, 1, 0, 0]
                  && SystemSampler.arcs(0) == nil)
            check("largeur constante avec icône", Metric.allCases.allSatisfy { m in m.icons.allSatisfy { i in layouts.allSatisfy { p in
                Set([("–", []), ("5 %", [0.05]), (m.widest, [1])].map { (v: String, h: [Double]) in
                    Ember.statusImage(m, history: h, value: v, parts: p, icon: i.symbol).size.width }).count == 1 } } })
            // Planche des icônes : à côté de la valeur, empilées, puis les états du Wi-Fi.
            let board = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 230))
            func lay(_ imgs: [NSImage], _ y: CGFloat) {
                var x: CGFloat = 6
                for i in imgs { let v = NSImageView(frame: NSRect(x: x, y: y, width: i.size.width, height: 24)); v.image = i; board.addSubview(v); x += i.size.width + 10 }
            }
            for k in 0..<3 {
                let set = Metric.allCases.filter { $0.icons.count > k && $0 != .wifi && $0 != .band }
                lay(set.map { Ember.statusImage($0, history: [], value: "5", parts: .label, icon: $0.icons[k].symbol) }, 200 - CGFloat(k) * 26)
                lay(set.prefix(9).map { Ember.pill(Ember.statusImage($0, history: [], value: "38 %", parts: tight, icon: $0.icons[k].symbol), Ember.color(hex: k == 1 ? "F3E3C8FF" : "16294DFF")) }, 120 - CGFloat(k) * 28)
            }
            let air: [[Double]] = [[0.9], [0.6], [0.4], [0.1], [0], []]
            lay(air.map { Ember.statusImage(.wifi, history: $0, value: "", parts: .label, icon: "wifi") }
                + air.map { Ember.statusImage(.wifi, history: $0, value: "\(Int(($0.last ?? 0) * 100)) %", parts: tight.union(.tinted), icon: "wifi") }
                + [Ember.statusImage(.wifi, history: [0.6], value: "60 %", icon: "wifi"), Ember.statusImage(.cpu, history: [0.3, 0.6], value: "60 %", icon: "cpu")], 28)
            let stage4 = NSWindow(contentRect: board.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage4.isReleasedWhenClosed = false
            stage4.contentView = board
            shoot(board, "icones")
            check("largeur constante en mode automatique", layouts.allSatisfy { p in
                let room = AutoPicker.watched.map { width($0, "", p) }.max()!
                return AutoPicker.watched.allSatisfy { width($0, "5 %", p, room) == room } })
            // Toutes les valeurs que Braise peut écrire doivent tenir sans être réduites.
            let digits: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)]
            check("place réservée suffisante pour les débits", (0...9).allSatisfy { e in [1.0, 9.94, 99.4].allSatisfy { k in
                let s = formatValue(.net, min(k * pow(10, Double(e)), 999e6)) as NSString
                return s.size(withAttributes: digits).width <= (Metric.net.widest as NSString).size(withAttributes: digits).width } })
            let strip = NSImageView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
            strip.image = Ember.row([(.cpu, "38 %"), (.ram, "73 %"), (.net, "2 Ko/s"), (.temp, "47 °C"), (.power, "6,2 W")].map { (m: Metric, v: String) in
                Ember.pill(Ember.statusImage(m, history: [], value: v, parts: tight), Ember.color(hex: "16294DFF")) }, gap: 4).image
            // Graphes fictifs aux trois densités, icônes puis tuiles.
            let wave = (0..<Density.samples).map { 0.45 + 0.35 * sin(Double($0) / 4) + 0.15 * sin(Double($0) * 1.7) }
            let two = wave.map { (down: $0, up: 1 - $0) }
            let demo = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 170))
            for (i, d) in Density.allCases.enumerated() {
                for (k, m) in [Metric.cpu, .band].enumerated() {
                    let icon = NSImageView(frame: NSRect(x: 10 + i * 157, y: 138 - k * 28, width: 145, height: 24))
                    icon.image = Ember.statusImage(m, history: wave, value: m == .cpu ? "38 %" : "↓ 12 Mo/s\n↑ 340 Ko/s", split: two, density: d)
                    demo.addSubview(icon)
                }
                let t = TileView(.cpu, frame: NSRect(x: 10 + i * 157, y: 8, width: 141, height: 92))
                t.history = wave; t.value = "38 %"; t.density = d
                demo.addSubview(t)
            }
            let stage = NSWindow(contentRect: demo.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage.isReleasedWhenClosed = false
            stage.contentView = demo
            shoot(demo, "densite")
            let themed = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 200)), current = Ember.palette
            // Une image par thème, figée tout de suite : la palette est lue au moment du dessin.
            for (i, t) in Ember.themes.enumerated() {
                Ember.palette = Ember.palette(t.name)
                let img = Ember.pill(Ember.statusImage(.cpu, history: (0..<12).map { Double($0) / 11 }, value: "38 %", count: 12), Ember.color(hex: "3A414DFF"))
                let v = NSImageView(frame: NSRect(x: 10, y: 165 - i * 34, width: 190, height: 30))
                v.image = NSImage(data: pngData(img, scale: 3)).map { $0.size = img.size; return $0 }
                themed.addSubview(v)
            }
            Ember.palette = current
            for (i, q) in [Quality.good, .fair, .poor, .unknown].enumerated() {
                let v = NSImageView(frame: NSRect(x: 210, y: 165 - i * 34, width: 150, height: 30))
                v.image = Ember.statusImage(.band, history: [], value: "↓ 12 Mo/s\n↑ 340 Ko/s", split: two, density: .high, link: q)
                themed.addSubview(v)
            }
            let tb = TileView(.band, frame: NSRect(x: 330, y: 100, width: 141, height: 92))
            tb.value = "↓ 12 Mo/s\n↑ 340 Ko/s"; tb.split = two; tb.link = Link(quality: .good, details: [])
            themed.addSubview(tb)
            let stage2 = NSWindow(contentRect: themed.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage2.isReleasedWhenClosed = false
            stage2.contentView = themed
            shoot(themed, "themes")
            // Chiffres teintés : chaque thème, du calme au chargé, sur fond clair et sombre.
            let inkView = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 210))
            for (i, t) in Ember.themes.enumerated() {
                Ember.palette = Ember.palette(t.name)
                for (g, ground) in ["3A414DFF", "FFFFFFFF"].enumerated() {
                    let row = Ember.row([(0.05, "5 %"), (0.4, "40 %"), (0.7, "70 %"), (1.0, "100 %")].map { l, v in
                        Ember.pill(Ember.statusImage(.ram, history: [l], value: v, parts: [.label, .value, .stacked, .tinted]), Ember.color(hex: ground)) }, gap: 4).image
                    let v = NSImageView(frame: NSRect(x: 5 + g * 215, y: 175 - i * 34, width: 210, height: 30))
                    v.image = NSImage(data: pngData(row, scale: 3)).map { $0.size = row.size; return $0 }
                    inkView.addSubview(v)
                }
            }
            Ember.palette = current
            let bandInk = Ember.pill(Ember.statusImage(.band, history: [], value: "↓ 12 Mo/s\n↑ 340 Ko/s", split: [(0.95, 0.1)], parts: [.label, .value, .tinted], link: .good), Ember.slate)
            let bv = NSImageView(frame: NSRect(x: 435, y: 175, width: 120, height: 30))
            bv.image = bandInk
            inkView.addSubview(bv)
            let stage3 = NSWindow(contentRect: inkView.frame, styleMask: .borderless, backing: .buffered, defer: false)
            stage3.isReleasedWhenClosed = false
            stage3.contentView = inkView
            shoot(inkView, "teintes")
            let holder = NSWindow(contentRect: strip.frame, styleMask: .borderless, backing: .buffered, defer: false)
            holder.isReleasedWhenClosed = false
            holder.contentView = strip
            shoot(strip, "serre")
            for b in Ember.backgrounds {
                let v = NSImageView(frame: NSRect(x: 0, y: 0, width: 150, height: 30))
                v.image = Ember.pill(Ember.statusImage(.cpu, history: [0.1, 0.2, 0.4, 0.7, 1, 0.8, 0.5, 0.3], value: "38 %", parts: [.all, .stacked]), Ember.color(hex: b.hex))
                let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.contentView = v
                shoot(v, "fond-\(b.name)")
            }
            // L'icône seule, avec un trafic fictif dans les deux sens.
            let v = NSImageView(frame: NSRect(x: 0, y: 0, width: 150, height: 26))
            v.image = Ember.statusImage(.band, history: [], value: "↓ 12 Mo/s\n↑ 340 Ko/s",
                                        split: [(0.2, 0.1), (0.5, 0.2), (0.8, 0.3), (1, 0.5), (0.7, 0.9), (0.4, 0.6), (0.6, 0.3), (0.8, 0.5)])
            let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = v
            shoot(v, "barre-band")
            self.settings!.slide(30)
            check("séparation 30 : icônes élargies", self.group == nil && self.config.bar.allSatisfy { s in
                self.items[s]!.length == self.items[s]!.button!.image!.size.width + 30 })
            self.config.bar = [.metric(.cpu), .metric(.ram), .metric(.band)]
            self.settings!.slide(4)
            let sum = self.config.bar.count - 1
            let loose = self.group!.button!.image!.size.width
            self.settings!.toggleCompact()
            let tightW = self.group!.button!.image!.size.width
            check("mode compact : \(Int(loose)) → \(Int(tightW)) points", self.config.compact && tightW < loose - 25 && self.segments.count == 3)
            self.settings!.slide(20)
            let wider = self.group!.button!.image!.size.width
            self.settings!.slide(0)
            let closer = self.group!.button!.image!.size.width
            check("mode compact : séparation réglable (\(Int(closer)), \(Int(tightW)), \(Int(wider)) points)", wider == tightW + 22 && closer == tightW - 18 && self.config.gap == 4)
            self.settings!.toggleCompact()
            let back = self.config.spacing
            self.settings!.toggleCompact()
            check("mode compact : chaque mode garde sa séparation", back == 4 && self.config.spacing == 0)
            self.settings!.slide(9)
            check("mode compact : zones de clic dans l'ordre", zip(self.segments, self.segments.dropFirst()).allSatisfy { $0.frame.maxX < $1.frame.minX }
                  && self.segments[0].frame.minX >= 8 && self.segments[2].frame.maxX <= tightW - 8)
            check("débits abrégés", Metric.abridged("↓ 12 Mo/s\n↑ 676 o/s") == "↓ 12 M\n↑ 676 o" && Metric.abridged("1.8 MB/s") == "1.8 M" && Metric.abridged("38 %") == "38 %")
            check("largeur constante en compact", Metric.allCases.allSatisfy { m in Set(["–", m.widest, formatValue(m, 1), "123456789 W"].map {
                Ember.statusImage(m, history: [], value: $0, compact: true).size.width }).count == 1 })
            shoot(self.settings!.window.contentView!, "reglages-compact")
            // Chaque réglage de chaque valeur doit se voir dans la barre, compact ou non.
            var dead: [String] = []
            let kept = self.config.bar
            for m in Metric.allCases where self.config.available.contains(m) {
                let s = Slot.metric(m), parts = self.config.parts(s), icon = self.store.string(forKey: "icon." + s.key)
                self.config.bar = [s, .metric(m == .cpu ? .ram : .cpu)]
                self.config.setParts(.all, s)
                func bar() -> Data { pngData(self.group!.button!.image!) }
                for on in [true, false] {
                    self.config.gap = 4; self.config.compact = on
                    self.config.setIcon("", s)
                    let text = bar()
                    for p in [Parts.label, .columns, .value] { self.config.setParts(Parts.all.subtracting(p), s); if bar() == text { dead.append("\(m.title) \(p.rawValue) \(on)") } }
                    self.config.setParts(.all, s)
                    for i in m.icons { self.config.setIcon(i.symbol, s); if bar() == text { dead.append("\(m.title) \(i.name) \(on)") } }
                }
                self.config.compact = true
                self.store.set(icon, forKey: "icon." + s.key)
                self.config.setParts(parts, s)
            }
            self.config.bar = kept
            check("chaque libellé, icône, graphe et valeur a un effet \(dead)", dead.isEmpty)
            let lined = pngData(self.group!.button!.image!)
            self.settings!.toggleDividers()
            check("compact sans séparateur : même largeur, traits retirés", !self.config.dividers && self.group!.button!.image!.size.width == tightW && pngData(self.group!.button!.image!) != lined)
            shoot(self.settings!.window.contentView!, "reglages-compact-sans")
            self.settings!.toggleDividers()
            self.settings!.toggleCompact()
            check("séparation 4 : une icône groupée", self.group != nil && self.items.isEmpty && self.segments.count == 3
                  && self.group!.button!.image!.size.width == self.segments.reduce(CGFloat(sum * 4)) { $0 + $1.frame.width })
        }
        then(1.5) {
            let b = self.group!.button!, inset = (b.bounds.width - b.image!.size.width) / 2
            check("chaque info garde son clic", self.segments.allSatisfy { self.segment(at: $0.frame.midX + inset, in: b)?.slot == $0.slot })
            shoot(self.settings!.window.contentView!, "reglages-serre")
            // Glisse la 3e valeur jusqu'au bord gauche de l'aperçu, avec de vrais événements souris.
            let p = self.settings!.preview
            func mouse(_ t: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: t, location: p.convert(NSPoint(x: x, y: p.bounds.midY), to: nil), modifierFlags: [], timestamp: 0,
                                   windowNumber: p.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            let from = p.frames()[2].frame.midX, to = p.frames()[0].frame.minX
            p.mouseDown(with: mouse(.leftMouseDown, from))
            p.mouseDragged(with: mouse(.leftMouseDragged, p.frames()[1].frame.midX - 30))
            check("en cours de glisser : la barre ne bouge pas encore", self.config.bar == [.metric(.cpu), .metric(.ram), .metric(.band)]
                  && p.frames().map(\.slot) == [.metric(.cpu), .metric(.band), .metric(.ram)])
            shoot(self.settings!.window.contentView!, "reglages-glisser")
            p.mouseDragged(with: mouse(.leftMouseDragged, to))
            p.mouseUp(with: mouse(.leftMouseUp, to))
            check("glisser-déposer : bande passante en premier", self.config.bar == [.metric(.band), .metric(.cpu), .metric(.ram)]
                  && self.segments.map(\.slot) == self.config.bar)
            p.mouseDown(with: mouse(.leftMouseDown, p.frames()[1].frame.midX))
            p.mouseUp(with: mouse(.leftMouseUp, p.frames()[1].frame.midX))
            check("simple clic : ordre inchangé", self.config.bar == [.metric(.band), .metric(.cpu), .metric(.ram)])
            self.settings!.window.close()
        }
        // Comme macOS : l'événement arrive au centre de l'icône, seul le pointeur est au bon endroit.
        for k in 0..<3 {
            then(0.8) {
                let b = self.group!.button!, inset = (b.bounds.width - b.image!.size.width) / 2
                let at = b.convert(NSPoint(x: self.segments[k].frame.midX + inset, y: b.bounds.midY), to: nil)
                self.pointer = { b.window?.convertPoint(toScreen: at) ?? .zero }
                let center = b.convert(NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: nil)
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    NSApp.postEvent(NSEvent.mouseEvent(with: t, location: center, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: b.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
                }
            }
            then(1) {
                let want = self.segments[k].slot.metric!
                check("clic sur \(want.title) : panneau sur \(self.shown.title) (clics reçus : \(self.clicks), ouvert : \(self.popover.isShown), bouton x=\(Int(self.group!.button!.window!.frame.minX)), visible : \(self.group!.button!.window!.occlusionState.contains(.visible)))", self.popover.isShown && self.shown == want)
            }
        }
        // Vrai clic droit sur l'icône groupée : le menu ne doit pas prendre la largeur de la barre.
        then(0.8) {
            self.popover.close()
            let b = self.group!.button!, center = b.convert(NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: nil)
            for t in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: t, location: center, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: b.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
        }
        then(1) {
            // La taille du menu lui-même : sa fenêtre compte aussi l'ombre.
            let w = self.openMenu?.size.width ?? 0
            check("menu du clic droit étroit : \(Int(w)) points, barre de \(Int(self.group!.button!.bounds.width))", w > 0 && w < 220)
            self.openMenu?.cancelTracking()
        }
        then(0.5) { check("menu refermé", self.openMenu == nil) }
        then(0.5) {
            self.popover.close()
            self.settings!.slide(16)
            check("séparation 16 : icônes de macOS", self.group == nil && self.items.count == 3)
        }
        func positions() -> [Slot] {
            self.items.sorted { $0.value.button!.window!.frame.minX < $1.value.button!.window!.frame.minX }.map(\.key)
        }
        then(1.5) {
            check("icônes séparées, ordre à l'écran : \(positions().map(\.title).joined(separator: ", "))", positions() == self.config.bar)
            self.config.bar = [.metric(.ram), .metric(.band), .metric(.cpu)]
        }
        then(1.5) {
            check("nouvel ordre à l'écran : \(positions().map(\.title).joined(separator: ", "))", positions() == self.config.bar)
            self.config.bar += [.metric(.disk)]
        }
        then(1.5) {
            check("ajout à droite : \(positions().map(\.title).joined(separator: ", "))", positions() == self.config.bar)
            // Infos séparées, sous un nom à part : les places choisies dans la vraie app ne bougent pas.
            self.ownName = "Braise-test-"
            self.config.gap = 2; self.config.compact = true
            self.openSettings()
            self.settings!.toggleSeparate()
        }
        let chosen: [Slot] = [.metric(.cpu), .metric(.ram), .metric(.band), .metric(.disk)]
        then(1.5) {
            check("infos séparées : une icône chacune, même ordre", self.config.separate && self.group == nil && self.pool.isEmpty && self.own.count == 4 && positions() == self.config.bar)
            self.settings!.slide(2)
            check("infos séparées : écart de 16 points au moins, à part", self.config.spacing == 16 && self.config.gap == 2)
            self.settings!.slide(24)
            check("infos séparées : écart agrandi", self.own.values.allSatisfy { $0.length == $0.button!.image!.size.width + 24 })
            self.settings!.slide(16)
            shoot(self.settings!.window.contentView!, "reglages-separees")
            // macOS note ainsi la place d'une icône déplacée avec ⌘ + glisser : distance au bord droit.
            self.settings!.toggleSeparate()
            check("infos réunies de nouveau", self.group != nil && self.own.isEmpty && self.items.isEmpty)
        }
        then(1) {   // macOS efface les places un peu après le retrait
            for (i, s) in chosen.enumerated() { UserDefaults.standard.set(780 - 30 * i, forKey: self.placeKey(s)) }
            self.settings!.toggleSeparate()
        }
        then(1.5) {
            check("infos séparées : places choisies respectées : \(positions().map(\.title).joined(separator: ", "))", positions() == chosen)
            self.render()
            check("infos séparées : l'aperçu suit la vraie barre", self.settings!.preview.frames().map(\.slot) == chosen && self.config.bar != chosen && !self.settings!.preview.movable)
            self.config.bar.removeAll { $0 == .metric(.ram) }
            self.config.bar += [.metric(.ram)]
            self.settings!.toggleSeparate(); self.settings!.toggleSeparate()
        }
        then(1.5) {
            check("infos séparées : places gardées après retrait et retour : \(positions().map(\.title).joined(separator: ", "))", positions() == chosen)
            // Une seule info déplacée : les autres sont retenues par rapport à elle.
            for s in chosen { UserDefaults.standard.removeObject(forKey: self.placeKey(s)) }
            UserDefaults.standard.set(800, forKey: self.placeKey(.metric(.band)))
            self.render()
            let places = chosen.compactMap { self.store.object(forKey: "place." + $0.key) as? Double }
            check("infos séparées : places retenues ensemble \(places.map { Int($0) })", places.count == 4 && places[2] == 800 && places == places.sorted(by: >) && Set(places).count == 4)
            self.settings!.toggleSeparate()
        }
        then(1) {   // comme après un redémarrage où macOS a tout oublié
            for s in chosen { UserDefaults.standard.removeObject(forKey: self.placeKey(s)) }
            self.settings!.toggleSeparate()
        }
        then(1.5) {
            check("infos séparées : places rendues à macOS : \(positions().map(\.title).joined(separator: ", "))", positions() == chosen)
            self.settings!.window.close()
            self.own[.metric(.band)]!.button!.performClick(nil)
        }
        then(0.8) {
            check("infos séparées : clic sur Bande passante", self.popover.isShown && self.shown == .band)
            self.popover.close()
            self.openSettings()
        }
        then(1) {
            self.settings!.toggleSeparate()
            for s in chosen { UserDefaults.standard.removeObject(forKey: self.placeKey(s)) }
            for k in self.store.dictionaryRepresentation().keys where ["bar", "mode", "panel", "columns", "interval", "background", "gap", "gap.compact", "gap.separate", "separate", "density", "palette", "link", "look", "compact", "dividers", "perScreen", "mainOnly", "screen", "screens", "bubble", "bubble.metrics", "bubble.order", "alerts"].contains(k)
                || k.hasPrefix("bubble.apps.") || k.hasPrefix("alert.") || k.hasPrefix("columns.") || k.hasPrefix("density.") || k.hasPrefix("parts.") || k.hasPrefix("icon.") || k.hasPrefix("place.") { self.store.removeObject(forKey: k) }
            self.apply()
            check("réglages d'une première installation", Set(self.items.keys) == [.auto] && self.config.background == nil)
            self.settings!.window.close()
        }
        // Textes de la fenêtre de réglages : libellés, listes, info-bulles et accessibilité.
        func texts(_ v: NSView) -> [String] {
            var t = [v.toolTip, v.accessibilityLabel()].compactMap { $0 }
            if let f = v as? NSTextField { t.append(f.stringValue) }
            if let p = v as? NSPopUpButton { t += p.itemTitles } else if let b = v as? NSButton { t.append(b.title) }
            return t + v.subviews.flatMap(texts)
        }
        let french = CharacterSet(charactersIn: "éèêàâçôûùîœÉÈÀÇ«»")
        func foreign(_ t: [String]) -> [String] { t.filter { $0.rangeOfCharacter(from: french) != nil && $0 != "Français" } }
        var before: Set<String> = []
        then(1) {
            check("réglages refermés", !self.settingsOpen)
            self.openSettings()
            before = Set(texts(self.settings!.window.contentView!))
            self.settings!.chooseLanguage(.en)
        }
        then(2.5) {
            let now = Set(texts(self.settings!.window.contentView!)), left = foreign(Array(now))
            check("réglages en anglais, sans relancer", self.settingsOpen && self.settings!.window.title == "Braise Settings" && self.config.language == .en)
            check("aucun texte français restant \(left)", left.isEmpty && now.count > 80)
            print("       identiques dans les deux langues :", before.intersection(now).filter { $0.rangeOfCharacter(from: .letters) != nil }.sorted().joined(separator: " | "))
            check("menu en anglais", self.buildMenu().items.map(\.title) == ["Settings…", "Updates…", "Quit Braise"])
            check("nombres anglais", formatValue(.net, 1.8e6) == "1.8 MB/s" && percent(0.5) == "50%" && formatValue(.power, 4.5) == "4.5 W" && formatValue(.fan, 1200) == "1200 rpm")
            let all = self.readings.flatMap { [$0.value.display($0.key)] + $0.value.details.flatMap { [$0.name, $0.value] } }
            check("mesures en anglais \(foreign(all))", foreign(all).isEmpty && !all.contains { $0.contains(" Mo") || $0.contains(" Go") || $0.contains(" %") })
            for (m, r) in self.readings.sorted(by: { $0.key.rawValue < $1.key.rawValue }) { print("        ", m.title, "·", r.details.map(\.name).joined(separator: " | ")) }
            shoot(self.settings!.window.contentView!, "english-settings")
            self.items[.auto]?.button?.performClick(nil)
        }
        then(0.3) {
            var u = Usage(since: Date(timeIntervalSince1970: 0))
            u.feed(["en0": [1000, 100]], boot: "a"); u.feed(["en0": [1500, 150], "en5": [50, 5]], boot: "a")
            check("données : écarts et nouvelle interface", u.down == 1550 && u.up == 155)
            u.feed(["en0": [1600, 160]], boot: "a"); u.feed(["en0": [1600, 160], "en5": [10, 1]], boot: "a")
            check("données : interface rebranchée", u.down == 1660 && u.up == 166)
            u = Usage(u.saved)!
            u.feed(["en0": [2000, 200]], boot: "b")
            check("données : enregistrées, puis Mac redémarré", u.down == 3660 && u.up == 366)
            u.reset(); u.feed(["en0": [2300, 230]], boot: "b")
            check("données : remise à zéro", u.down == 300 && u.up == 30 && abs(u.since.timeIntervalSinceNow) < 5)
            var w = Usage(since: Date()); w.feed(["en0": [(1 << 32) - 10, 0]], boot: "a"); w.reset(); w.feed(["en0": [20, 0]], boot: "a")
            check("données : compteur de 4 Go dépassé", w.down == 30)
            let t = AppTraffic(store: UserDefaults(suiteName: "local.braise.selftest.traffic")!)
            let head = ",bytes_in,bytes_out,\n"
            t.reset()
            t.test(head + "launchd.1,900,90,\nParti.999999,500,50,\n" + head + "launchd.1,1000,190,\nPar")   // ligne coupée en deux
            t.test("ti.999999,2500,60,\nNouveau, un.999998,10,5,\n" + head)
            let top = t.top().apps
            check("applis : écarts seulement, classés \(top.map { "\($0.name) \(Int($0.split!.down))/\(Int($0.split!.up))" })",
                  top.map(\.name).prefix(2) == ["Parti", "launchd"] && top.last?.name == "Nouveau, un" && top[0].split! == (2000, 10) && top[1].split! == (100, 100))
            // Lecture coupée au milieu du « é » : le volume déjà compté ne doit pas revenir.
            t.reset()
            let row = Array("Réseau.999997,5000,0,\n".utf8)
            t.test(row + Array(head.utf8) + Array(row[..<2]))
            t.test(Array(row[2...]) + Array("Réseau.999997,5007,0,\n".utf8))
            check("applis : nom accentué coupé en deux", t.top().apps.map { $0.split!.down } == [5007])
            let before = t.testForget()
            t.test(head + "launchd.1,1000,190,\n" + head + "launchd.1,1000,190,\n" + head)
            check("applis : processus terminés oubliés (\(before) → \(t.testForget()))", before > 1 && t.testForget() == 1)
            // bootpd renaît avec le compteur du précédent, puis launchd le reprend : seuls les ajouts comptent.
            let h = AppTraffic(store: UserDefaults(suiteName: "local.braise.selftest.traffic")!)
            h.reset()
            h.test(head + "bootpd.999996,12000,0,\n" + head + "bootpd.999996,12100,0,\n" + head + "bootpd.999995,12150,0,\n")
            h.test(head + "launchd.1,0,0,\n" + head + "launchd.1,12180,0,\n")
            let inherited = h.top().apps.reduce(0) { $0 + $1.split!.down }
            check("applis : compteur hérité compté une fois (\(Int(inherited)))", inherited == 180)
            UserDefaults.standard.removePersistentDomain(forName: "local.braise.selftest.traffic")
            // Un capteur muet au lancement : ses réglages survivent à un changement, puis il revient.
            let name = "local.braise.selftest.config", shelf = UserDefaults(suiteName: name)!
            shelf.removePersistentDomain(forName: name)
            shelf.set(["cpu", "temp", "ram"], forKey: "bar"); shelf.set(["temp"], forKey: "alerts")
            let c = Config(store: shelf, available: Set(Metric.allCases).subtracting([.temp]))
            let hidden = c.bar == [.metric(.cpu), .metric(.ram)] && c.awaited == [.temp]
            c.bar = [.metric(.ram), .metric(.cpu), .metric(.disk)]; c.alerts = [.cpu]; c.panel = [.cpu]; c.bubbleMetrics = [.cpu]
            c.found([.temp])
            check("capteur absent : réglages gardés", hidden && c.bar == [.metric(.ram), .metric(.cpu), .metric(.temp), .metric(.disk)]
                  && c.alerts == [.cpu, .temp] && c.panel == [.cpu, .temp] && c.bubbleMetrics == [.cpu] && c.awaited.isEmpty)
            shelf.removePersistentDomain(forName: name)
            self.panel.press(.net)
        }
        then(2.5) {
            shoot(self.panel.view, "english-net")
            let d = self.readings[.net]!.details
            check("fiche Données : consommation, sans débit", d.prefix(4).map(\.name) == ["Received", "Sent", "Total", "Since"] && !d.contains { $0.value.hasSuffix("/s") } && !self.panel.reset.isHidden)
            self.panel.reset.performClick(nil)
        }
        then(1.5) {
            let u = Usage(self.store.dictionary(forKey: "usage"))
            check("bouton de remise à zéro", u.map { $0.down < 50_000_000 && abs($0.since.timeIntervalSinceNow) < 10 } ?? false)
            shoot(self.panel.view, "english-net-reset")
        }
        for m in [Metric.wifi, .battery, .disk, .cpu] {
            then(0.8) { self.panel.press(m) }
            then(m.hasApps ? 2.5 : 0.8) { shoot(self.panel.view, "english-\(m.rawValue)") }
        }
        then(0.5) {
            self.popover.close()
            self.config.bar = [.metric(.cpu), .metric(.ram), .metric(.band), .metric(.disk)]
            self.config.compact = true
            check("bulle : nom et icône par défaut", self.config.bubble == .both && self.hoverTimer != nil)
            self.refreshTops(now: true)
        }
        func point(_ b: NSStatusBarButton) { let f = b.window!.frame, p = NSPoint(x: f.midX, y: f.midY); self.pointer = { p } }
        then(2) { self.refreshTops(now: true) }
        then(0.7) { point(self.group!.button!) }
        for style in [BubbleStyle.both, .name, .icon] {
            then(0.2) { self.settings!.chooseBubble(style) }
            then(1) {
                let f = self.bubble.frame, w = self.group!.button!.window!, rows = self.bubble.rows
                check("bulle \(style.title), \(Int(f.width))×\(Int(f.height)) : \(rows.filter { $0.path != nil }.map { "\($0.title) → \($0.name) \($0.value)" })",
                      rows.count == self.tops.values.filter { !$0.isEmpty }.count + (self.accessPoint == nil ? 0 : 1) && rows.prefix(2).map(\.title) == ["CPU", "Memory"]
                      && self.config.bubble == style && f.maxY <= w.frame.minY && w.screen!.frame.contains(f))
                let ap = rows.last
                check("bulle : point d'accès courant (\(ap?.value ?? "–"))", !self.config.available.contains(.wifi) || ap?.title == "Wi-Fi" && ap?.path == nil && ap?.name.isEmpty == false)
                shoot(self.bubble.view, "bulle-\(style.rawValue)")
            }
        }
        then(0.2) { self.group!.button!.performClick(nil) }
        then(0.8) { check("bulle : fermée par le panneau", self.popover.isShown && self.bubble.rows.isEmpty); self.popover.close() }
        then(1.2) {
            check("bulle : attend que la souris bouge", self.bubble.rows.isEmpty)
            let p = self.pointer(); self.pointer = { NSPoint(x: p.x + 2, y: p.y) }
        }
        then(1) { check("bulle : revient ensuite", !self.bubble.rows.isEmpty); self.pointer = { NSPoint(x: 300, y: 300) } }
        then(0.6) {
            check("bulle : fermée en quittant la barre", self.bubble.rows.isEmpty)
            self.config.gap = 16; self.config.compact = false
        }
        then(1.2) {
            self.render()
            let n = self.redraws, before = self.items[.metric(.cpu)]!.button!.image
            self.render()
            check("dessin : rien de changé, même image", self.redraws == n && self.items[.metric(.cpu)]!.button!.image === before)
            self.history[.cpu, default: []].append(self.history[.cpu]?.last ?? 0 > 0.5 ? 0.1 : 0.9)
            self.render()
            check("dessin : une info change, elle seule est redessinée", self.redraws == n + 1 && self.items[.metric(.cpu)]!.button!.image !== before)
            check("ping : espacé si tout va bien, rapproché sinon", LinkProbe.pause([20, 30, 25]) == 15 && LinkProbe.pause([20, 30]) == 5 && LinkProbe.pause([20, 30, 25, nil]) == 5)
            self.topsAt = -100
            point(self.items[.metric(.ram)]!.button!)
        }
        then(1) {
            check("bulle, icônes séparées : mêmes lignes", self.bubble.rows.count >= 2)
            self.settings!.toggleBubble(.cpu); self.settings!.toggleBubble(.band); self.settings!.toggleBubble(.gpu)
            check("colonne Bulle", self.config.bubbleMetrics == [.ram, .gpu, .wifi].filter { self.config.available.contains($0) })
        }
        then(0.5) {
            check("bulle : catégories décochées retirées", self.bubble.rows.first?.title == "Memory" && !self.bubble.rows.contains { ["CPU", "Bandwidth"].contains($0.title) })
            for m in Metric.allCases where self.config.available.contains(m) && !self.config.bubbleMetrics.contains(m) { self.settings!.toggleBubble(m) }
            self.refreshTops(now: true)
        }
        then(2.5) {
            let plain = self.config.available.filter { !$0.hasApps && $0 != .wifi }, rows = self.bubble.rows
            check("bulle : toutes les infos peuvent y être (\(rows.count) lignes)", self.config.bubbleMetrics.count == self.config.available.count
                  && plain.allSatisfy { m in rows.contains { $0.title == m.title && !$0.name.isEmpty && !$0.value.isEmpty } } && self.bubble.frame.minY > 0)
            shoot(self.bubble.view, "bulle-complete")
            let bar = self.items.values.first!.button!.effectiveAppearance.name   // la barre des menus ne doit pas changer
            for l in [Look.dark, .light, .system] {
                self.settings!.chooseLook(l)
                if l != .system {   // clair ou sombre, le texte doit ressortir quel que soit le thème de macOS
                    self.bubble.view.appearance = l.appearance
                    let v = self.bubble.view.subviews[0], rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                    v.cacheDisplay(in: v.bounds, to: rep)
                    var inks: [CGFloat] = []
                    for y in 0..<rep.pixelsHigh { for x in stride(from: rep.pixelsWide * 9 / 10, to: rep.pixelsWide, by: 1) { if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.6 { inks.append(c.brightnessComponent) } } }
                    let mean = inks.reduce(0, +) / CGFloat(max(1, inks.count))
                    check("bulle \(l.title) : texte lisible", !inks.isEmpty && (l == .dark ? mean > 0.6 : mean < 0.4))
                    self.bubble.view.appearance = nil
                }
                let all = [self.popover.appearance, self.bubble.appearance, self.settings!.window.appearance, self.buildMenu().appearance]
                check("thème de l'interface : \(l.title)", self.config.look == l && all.allSatisfy { $0?.name == l.appearance?.name } && self.items.values.first!.button!.effectiveAppearance.name == bar)
            }
        }
        bubbleSteps(then, check, shoot)
        then(0.2) { for m in self.config.bubbleMetrics { self.settings!.toggleBubble(m) } }
        then(0.5) { check("bulle : rien de coché, pas de bulle", self.bubble.rows.isEmpty && self.config.bubbleMetrics.isEmpty); self.settings!.chooseBubble(.off) }
        then(0.2) { check("bulle : arrêtée avec « Aucune »", self.hoverTimer == nil) }
        // Alerte : la mémoire, jamais à 1 % ni à 100 %, passe d'un côté ou de l'autre du seuil.
        var flips: [(time: TimeInterval, on: Bool)] = [], width: CGFloat = 0
        func ram() -> NSImage { self.items[.metric(.ram)]!.button!.image! }
        then(0.2) {
            check("alerte : arrêtée par défaut", self.config.alerts.isEmpty && self.config.alertLevel(.battery) == 20 && !self.config.alertAbove(.battery) && self.config.alertLevel(.cpu) == 80 && self.config.alertAbove(.cpu) && self.config.alertPace(.ram) == .normal && self.config.alertDelay(.ram) == 0 && !self.config.alertInPanel(.ram) && self.blinkTimer == nil)
            width = ram().size.width
            check("alerte : réglable pour toutes les infos", Metric.allCases.allSatisfy { self.settings!.alertText($0) != nil })
            for (m, typed, shown, under, over) in [(Metric.net, "500 KB/s", "0.5 MB/s", 0.4e6, 0.6e6), (.band, "2.5", "2.5 MB/s", 2.4e6, 2.6e6), (.io, "1 GB/s", "1000 MB/s", 900e6, 1100e6), (.temp, "70", "70 °C", 69, 71),
                                                   (.backup, "3", "3 d", 2.9 * 86_400, 3.1 * 86_400), (.fan, "3000 rpm", "3000 rpm", 2999, 3001), (.power, "7,5", "7.5 W", 7.4, 7.6), (.cpu, "50", "50%", 0.49, 0.51), (.gpu, "50", "50%", 0.49, 0.51), (.disk, "1 TB", "1000 GB", 990e9, 1010e9),
                                                   (.wifi, "-60", "-60 dBm", -61, -59), (.battery, "50", "50%", 0.49, 0.51)] {
                self.config.alerts = [m]
                self.settings!.setAlert(m, above: true, typed)
                let a = Reading(level: 0, raw: under), b = Reading(level: 0, raw: over), text = self.settings!.alertText(m)
                let up = !self.config.isAlert(m, a) && self.config.isAlert(m, b)
                self.config.setAlertAbove(false, m)
                check("alerte \(m.title) : « \(typed) » → \(text ?? "–"), sous et sur", text == shown && up && self.config.isAlert(m, a) && !self.config.isAlert(m, b))
            }
            let air = Metric.wifi.alert
            check("alerte Wi-Fi : saisie en dBm", air.parse("70") == -70 && air.parse("-70 dBm") == -70 && air.parse("−65") == -65 && air.parse("-300") == -100 && air.parse("abc") == nil && air.parse("-") == nil
                  && Metric.cpu.alert.parse("-5") == nil && Metric.cpu.alert.parse("25 %") == 25)
            if let w = self.readings[.wifi] {
                check("alerte Wi-Fi : signal réel comparé (\(w.watched.map { "\(Int($0)) dBm" } ?? "–"))", w.watched.map { (-100 ... -1).contains($0) } ?? false)
            }
            self.store.removeObject(forKey: "alert.level.wifi.dbm"); self.store.set(50.0, forKey: "alert.level.wifi")
            check("alerte Wi-Fi : ancien seuil de 50 % repris", self.config.alertLevel(.wifi) == -75)
            self.store.removeObject(forKey: "alert.level.wifi")
            var two = Reading(level: 0, raw: 4e6); two.watched = 2e6
            self.config.alerts = [.band]
            check("alerte bande passante : le plus rapide des deux sens", self.config.isAlert(.band, two))
            self.config.alerts = [.battery]
            self.config.setAlertAbove(false, .battery)
            var cell = Reading(level: 0.1, raw: 0.1)
            let empty = self.config.isAlert(.battery, cell)
            cell.charging = true
            check("alerte batterie : s'arrête pendant la charge", empty && !self.config.isAlert(.battery, cell))
            for (name, p) in [("libellé et valeur", Parts([.label, .value])), ("empilé", [.label, .value, .stacked]), ("valeur seule", [.value]), ("tout", .all)] {
                for icon in [nil] + Metric.battery.icons.map({ Optional($0.symbol) }) {
                    let i = [false, true].map { Ember.statusImage(.battery, history: [0.17], value: "17%", parts: p, charging: $0, icon: icon, compact: true) }
                    check("charge visible, même largeur : \(name), \(icon ?? "texte")", i[0].size == i[1].size && pngData(i[0], scale: 2) != pngData(i[1], scale: 2))
                }
            }
            self.config.alerts = [.disk]
            let free = self.readings[.disk]?.watched
            self.config.setAlertLevel(100_000, .disk)
            let low = self.config.isAlert(.disk, self.readings[.disk])
            self.config.setAlertLevel(0, .disk)
            check("alerte stockage : espace libre réel (\(free.map(formatBytes) ?? "–"))", free != nil && low && !self.config.isAlert(.disk, self.readings[.disk]))
            func ink(_ m: Metric, _ dim: Bool) -> Data { pngData(Ember.statusImage(m, history: [], value: m == .band ? "↓ 5 MB/s\n↑ 1 MB/s" : "42", dim: dim), scale: 2) }
            check("alerte : chaque dessin change", Metric.allCases.allSatisfy { ink($0, false) != ink($0, true) })
            self.config.alerts = []
            check("alerte : case cochée", self.settings!.toggleAlert(.ram) && self.config.alerts == [.ram])
            self.settings!.choosePace(.ram, .fast); self.settings!.setAlert(.ram, above: false, "1")
            check("alerte : sous 1 %, rien ne clignote", self.blinkTimer == nil && !self.isDim(.ram) && self.config.alertPace(.cpu) == .normal)
            var r = Reading(level: 0.2, raw: 0.196)
            self.settings!.setAlert(.ram, above: false, "20")
            let edge = self.config.isAlert(.ram, r)
            r.raw = 0.194
            check("alerte : 20 % n'est pas sous 20 %, 19 % oui", !edge && self.config.isAlert(.ram, r) && !self.config.isAlert(.cpu, r))
            self.settings!.setAlert(.ram, above: true, "80 %")
            r.raw = 0.804
            let top = self.config.isAlert(.ram, r)
            r.raw = 0.806
            check("alerte : 80 % n'est pas sur 80 %, 81 % oui", !top && self.config.isAlert(.ram, r))
            self.settings!.setAlert(.ram, above: true, "250")
            check("alerte : seuil limité à 100 %", self.config.alertLevel(.ram) == 100 && self.blinkTimer == nil)
            self.settings!.setAlert(.ram, above: true, "abc")
            check("alerte : saisie invalide ignorée", self.config.alertLevel(.ram) == 100 && self.settings!.alertText(.ram) == "100%")
            self.settings!.setAlert(.ram, above: false, "100")
            check("alerte : sous 100 %, clignote", self.blinkTimer != nil)
            self.settings!.setAlert(.ram, above: true, "1")
            check("alerte : sur 1 %, clignote, sans toucher aux autres", self.blinkTimer != nil && self.config.alertLevel(.cpu) == 50 && self.config.alertLevel(.battery) == 50)
        }
        // Horloge figée à un instant du clignotement, compté depuis son début.
        func freeze(_ t: Double, _ m: Metric = .ram) { let start = self.lit[m]!; self.clock = { start + t }; self.render() }
        func thaw() { self.clock = { ProcessInfo.processInfo.systemUptime }; self.render() }
        then(0.05) {
            let t = Timer(timeInterval: 0.01, repeats: true) { t in
                flips.append((ProcessInfo.processInfo.systemUptime, self.isDim(.ram)))
                if flips.count >= 330 { t.invalidate() }
            }
            RunLoop.main.add(t, forMode: .common)
        }
        then(4) {
            let turns = zip(flips, flips.dropFirst()).filter { $0.on != $1.on }.map(\.1), spans = zip(turns, turns.dropFirst()).map { (off: $0.on, time: $1.time - $0.time) }
            let on = spans.filter { !$0.off }.map(\.time), off = spans.filter(\.off).map(\.time)
            check("alerte : allumé \(on.map { Int($0 * 1000) }) ms, éteint \(off.map { Int($0 * 1000) }) ms",
                  on.count >= 2 && off.count >= 2 && on.allSatisfy { abs($0 - 0.5) < 0.08 } && off.allSatisfy { abs($0 - 0.3) < 0.08 })
            freeze(0.1); let a = pngData(ram(), scale: 2)
            shoot(self.settings!.window.contentView!, "alerte-fort")
            freeze(0.6); let b = pngData(ram(), scale: 2)
            shoot(self.settings!.window.contentView!, "alerte-faible")
            check("alerte : l'image change, largeur constante", a != b && ram().size.width == width)
            thaw()
            self.settings!.choosePace(.ram, .slow)
            func dark(_ m: Metric, _ t: Double) -> Bool { freeze(t, m); defer { thaw() }; return self.isDim(m) }
            check("alerte : lent, 2 s puis 300 ms", !dark(.ram, 1.9) && dark(.ram, 2.1) && dark(.ram, 2.25) && !dark(.ram, 2.4) && !dark(.ram, 4.2) && dark(.ram, 4.4))
            // Deux infos, deux rythmes : le minuteur suit le plus rapide, chacune garde le sien.
            self.settings!.setAlert(.cpu, above: false, "100"); self.settings!.toggleAlert(.cpu); self.settings!.choosePace(.cpu, .fast)
            check("alerte : un rythme par info", dark(.cpu, 0.6) && !dark(.cpu, 0.9) && !dark(.ram, 0.6) && dark(.ram, 2.1))
            self.settings!.toggleAlert(.cpu)
            self.settings!.toggleAlert(.ram)
            check("alerte : décochée, tout s'arrête", self.blinkTimer == nil && !self.isDim(.ram))
            self.settings!.setDelay(.ram, "2 min")
            let long = self.config.alertDelay(.ram)
            self.settings!.setDelay(.ram, "3 s")
            check("alerte : délai saisi", long == 120 && self.config.alertDelay(.ram) == 3 && self.config.alertDelay(.cpu) == 0)
            self.settings!.toggleAlert(.ram)
            check("alerte : rien avant le délai", self.since[.ram] != nil && self.blinkTimer == nil)
        }
        then(1.5) { self.render(); check("alerte : toujours rien à mi-délai", self.blinkTimer == nil) }
        then(4) {
            check("alerte : clignote après le délai", self.blinkTimer != nil && self.alerting == [.ram])
            self.settings!.setAlert(.ram, above: false, "1"); self.settings!.setAlert(.ram, above: false, "100")
            check("alerte : le délai repart à zéro quand le seuil n'est plus passé", self.blinkTimer == nil && self.since[.ram] != nil)
            self.settings!.setDelay(.ram, "0"); self.settings!.toggleAlertInPanel(.ram)
            check("alerte : aussi dans le panneau", self.config.alertInPanel(.ram) && !self.config.alertInPanel(.cpu))
            self.items[.metric(.cpu)]!.button!.performClick(nil)
        }
        then(1) {
            freeze(2.1)
            check("alerte : pastille éteinte au temps faible", self.popover.isShown && self.panel.alerts == [.ram: false])
            freeze(1)
            check("alerte : pastille allumée au temps fort", self.panel.alerts == [.ram: true])
            shoot(self.panel.view, "panneau-alerte")
            self.config.setAlertInPanel(false, .ram)
            freeze(2.1)
            check("alerte : seulement dans la barre", self.panel.alerts.isEmpty && self.isDim(.ram))
            self.config.setAlertInPanel(true, .ram)
            self.config.bar = [.metric(.cpu)]
            freeze(2.1)
            check("alerte : seulement dans le panneau", self.panel.alerts == [.ram: false])
            thaw()
            self.popover.close()
        }
        then(0.8) {
            self.render()
            check("alerte : arrêtée quand le panneau se ferme", self.blinkTimer == nil)
            self.config.alerts = []
        }
        updateSteps(then, check, shoot)
        backupSteps(then, check, shoot)
        screenSteps(then, check, shoot)
        then(0.5) {
            self.config.language = .fr
            check("mises à jour : fenêtre refaite en français", self.updates?.window.isVisible == true && self.updates?.action.title == "Installer et relancer")
            self.updates?.window.close()
            check("retour au français", percent(0.5) == "50 %" && self.buildMenu().items.first?.title == "Réglages…")
            exit(ok ? 0 : 1)
        }
        // Chaque étape n'est programmée qu'après la précédente : macOS décale les échéances lointaines (~10 %).
        func next(_ i: Int) {
            guard i < steps.count else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + steps[i].wait) { steps[i].run(); next(i + 1) }
        }
        next(0)
    }
}

/// Mises à jour, sans réseau ni notification : les réponses de GitHub sont fabriquées, et l'app remplacée est une copie.
extension AppDelegate {
    static func answer(_ v: String, sum: String = String(repeating: "a", count: 64), size: Int = 1000, link: String? = nil, draft: Bool = false) -> Data {
        let body = "**Nouveautés**\n- **Fenêtre** à part, avec `code`\n\n**Installer** (macOS 13)\n1. Quitter Braise\n2. Ouvrir Braise.\n\nÀ savoir.\n\n---\n\n**What's new**\n- **Separate** window, see [the site](https://github.com)\n\n**Install** (macOS 13)\n1. Quit Braise\n\nGood to know.\n"
        return try! JSONSerialization.data(withJSONObject: ["tag_name": v, "draft": draft, "prerelease": false, "body": body, "assets": [
            ["name": "Braise-\(v).dmg", "size": size, "digest": "sha256:" + sum, "browser_download_url": link ?? "https://github.com/\(Release.repo)/releases/download/\(v)/Braise-\(v).dmg"]]] as [String: Any])
    }
    func updateSteps(_ then: (Double, @escaping () -> Void) -> Void, _ check: @escaping (String, Bool) -> Void, _ shoot: @escaping (NSView, String) -> Void) {
        let shelf = UserDefaults(suiteName: "local.braise.selftest.maj")!
        shelf.removePersistentDomain(forName: "local.braise.selftest.maj")
        var told: [String] = [], installs = 0, restarts = 0, reply: Data? = nil, result: UpdateError? = nil, busy = false
        func make(_ version: String) -> Updater {
            let u = Updater(store: shelf, version: version, target: URL(fileURLWithPath: "/nulle-part/Braise.app"))
            u.fetch = { $0(reply) }
            u.announce = { title, _ in told.append(title) }
            u.perform = { _, done in installs += 1; done(result) }
            u.relaunch = { restarts += 1 }
            u.isBusy = { busy }
            return u
        }
        then(0.2) {
            check("versions comparées par nombres", Release.isNewer("1.10", than: "1.9") && Release.isNewer("1.7.1", than: "1.7") && !Release.isNewer("1.7.0", than: "1.7") && !Release.isNewer("1.6.9", than: "1.7") && !Release.isNewer("v2", than: "1") && !Release.isNewer("2..0", than: "1"))
            check("réponse de GitHub : seule une vraie version est acceptée", Release(Self.answer("1.8")) != nil && Release(Self.answer("1.8", sum: "abc")) == nil && Release(Self.answer("1.8", draft: true)) == nil
                  && Release(Self.answer("../1")) == nil && Release(Self.answer("1.8", size: 0)) == nil && Release(Self.answer("1.8", link: "https://example.com/Braise-1.8.dmg")) == nil && Release(Data("{}".utf8)) == nil)
            let body = Release(Self.answer("1.8"))!.body, english = Release.notes(body)
            Language.current = .fr
            let french = Release.notes(body)
            Language.current = .en
            check("notes : dans la langue, sans la marche à suivre", english == "**What's new**\n- **Separate** window, see [the site](https://github.com)\n\nGood to know." && french == "**Nouveautés**\n- **Fenêtre** à part, avec `code`\n\nÀ savoir.")
            check("notes : mises en forme", Release.styledNotes(english).string == "What's new\n•\tSeparate window, see the site\n\nGood to know.\n")
            let u = make("1.7"), t0 = Date()
            check("mode par défaut : prévenir", u.mode == .notify)
            u.check(now: t0)
            check("hors ligne : erreur, sans annonce, et nouvel essai permis", u.state == .failed(.network) && told.isEmpty && u.checkedAt == nil)
            reply = Self.answer("1.7"); u.check(now: t0)
            check("à jour", u.state == .current && u.release == nil && told.isEmpty)
            reply = Self.answer("1.8"); u.checkIfDue(now: t0.addingTimeInterval(3600))
            check("une seule recherche par jour", u.state == .current)
            u.checkIfDue(now: t0.addingTimeInterval(Updater.day + 1))
            check("nouvelle version annoncée, pas installée", u.state == .available && told == ["Braise 1.8 is available"] && installs == 0)
            u.checkIfDue(now: t0.addingTimeInterval(3 * Updater.day))
            check("annoncée une seule fois", told.count == 1)
            u.mode = .manual; told = []
            shelf.removeObject(forKey: "update.notified"); shelf.removeObject(forKey: "update.checked")
            u.checkIfDue(); check("mode manuel : aucune recherche automatique", u.checkedAt == nil && told.isEmpty)
            u.check(byHand: true); check("recherche manuelle : trouvée, sans annonce", u.state == .available && u.checkedAt != nil && told.isEmpty)
            busy = true; u.mode = .install
            check("automatique : attend que les fenêtres soient fermées", installs == 0 && u.state == .available)
            busy = false; result = .corrupt; u.checkIfDue()
            check("automatique : échec signalé une fois, rien relancé", installs == 1 && restarts == 0 && u.state == .failed(.corrupt) && told == ["Braise 1.8 is available"])
            result = nil; u.install()
            check("installée, puis relancée", installs == 2 && restarts == 1 && shelf.string(forKey: "update.done") == "1.8")
            told = []; let next = make("1.8"); next.welcome(); next.welcome()
            check("après la relance : annoncée une fois, notes gardées", told == ["Braise 1.8 is installed"] && next.notes == body)
            shelf.removePersistentDomain(forName: "local.braise.selftest.maj")
        }
        then(0.2) {
            // La vraie installation, sur une copie : une image disque faite de cette app.
            let files = FileManager.default, dir = files.temporaryDirectory.appendingPathComponent("Braise-essai-" + UUID().uuidString), source = dir.appendingPathComponent("source"), target = dir.appendingPathComponent("Braise.app"), dmg = dir.appendingPathComponent("a.dmg")
            defer { try? files.removeItem(at: dir) }
            let mark = target.appendingPathComponent("Contents/ancienne")
            func shell(_ tool: String, _ args: [String]) { let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; try! p.run(); p.waitUntilExit() }
            try! files.createDirectory(at: source, withIntermediateDirectories: true)
            try! files.copyItem(at: Bundle.main.bundleURL, to: source.appendingPathComponent("Braise.app"))
            try! files.copyItem(at: Bundle.main.bundleURL, to: target)
            files.createFile(atPath: mark.path, contents: Data())
            shell("/usr/bin/hdiutil", ["create", "-quiet", "-srcfolder", source.path, "-format", "UDZO", dmg.path])
            let data = try! Data(contentsOf: dmg), sum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), mine = self.updater.version
            func attempt(_ v: String, _ sum: String, _ size: Int) -> UpdateError? {
                do { try Updater.install(dmg, Release(Self.answer(v, sum: sum, size: size))!, at: target); return nil } catch { return error as? UpdateError }
            }
            check("installation : empreinte ou taille fausse refusée", attempt(mine, String(repeating: "0", count: 64), data.count) == .corrupt && attempt(mine, sum, data.count + 1) == .corrupt && files.fileExists(atPath: mark.path))
            check("installation : autre version refusée", attempt("99.0", sum, data.count) == .refused && files.fileExists(atPath: mark.path))
            check("installation : app remplacée et valide", attempt(mine, sum, data.count) == nil && !files.fileExists(atPath: mark.path) && Updater.isGenuine(target, mine))
            files.createFile(atPath: target.appendingPathComponent("Contents/Resources/intrus").path, contents: Data())
            check("installation : app modifiée refusée", !Updater.isGenuine(target, mine))
            check("mises à jour : dans le menu", self.buildMenu().items.map(\.title) == ["Settings…", "Updates…", "Quit Braise"])
            self.updater.fetch = { $0(Self.answer("99.0")) }
            self.openUpdates()
        }
        then(0.8) {
            let w = self.updates!
            check("fenêtre : version, notes et bouton", w.window.isVisible && w.headline.stringValue == "Braise 99.0 is available" && w.notes.string.hasPrefix("What's new") && w.action.title == "Install and Relaunch" && w.action.isEnabled && w.mode.titleOfSelectedItem == UpdateMode.notify.title)
            check("fenêtre : textes entiers", ([w.action, w.web, w.mode] as [NSControl]).allSatisfy { $0.fittingSize.width <= $0.frame.width } && self.buildMenu().items[1].title == "Install Braise 99.0…")
            shoot(w.window.contentView!, "mises-a-jour")
            self.updater.announce = { _, _ in }
            w.mode.selectItem(at: 0); w.mode.sendAction(w.mode.action, to: w.mode.target)
            check("fenêtre : mode retenu", self.updater.mode == .manual)
        }
    }
}

/// Time Machine : états fabriqués, car une vraie sauvegarde demanderait un disque branché.
enum BackupTest {
    static func disk(_ i: Int, _ now: Date, days: [Double], mounted: Bool = false, result: Int = 0) -> (info: [String: Any], prefs: [String: Any]) {
        var info: [String: Any] = ["ID": "D\(i)", "Name": "Disk \(i)", "Kind": i == 3 ? "Network" : "Local"]
        if mounted { info["MountPoint"] = "/Volumes/Disk \(i)" }
        return (info, ["DestinationID": "D\(i)", "BytesAvailable": 4e11, "BytesUsed": 6e11, "RESULT": result, "LastKnownEncryptionState": i == 2 ? "Encrypted" : "NotEncrypted",
                       "SnapshotDates": days.map { now.addingTimeInterval(-$0 * 86_400) }])
    }
    static func backup(_ disks: [(info: [String: Any], prefs: [String: Any])], _ status: [String: Any] = ["Running": false, "Percent": -1.0], auto: Bool = true) -> Backup {
        Backup(prefs: ["AutoBackup": auto, "AutoBackupInterval": 3600, "Destinations": disks.map(\.prefs)], info: ["Destinations": disks.map(\.info)], status: status)
    }
    static let copying: [String: Any] = ["Running": true, "BackupPhase": "Copying", "DestinationID": "D2", "Progress": ["Percent": 0.45, "TimeRemaining": 720.0, "bytes": 12e9, "totalBytes": 45e9] as [String: Any]]
    static func three(_ now: Date) -> [(info: [String: Any], prefs: [String: Any])] {
        [disk(1, now, days: [40, 12, 90]), disk(2, now, days: [0.1, 30], mounted: true), disk(3, now, days: [])]
    }
    static func logic(_ config: Config, _ check: (String, Bool) -> Void) {
        let now = Date(), three = three(now)
        let idle = backup(three), r = idle.reading(now: now)
        check("Time Machine : disques triés, le plus à jour d'abord", idle.disks.map(\.name) == ["Disk 2", "Disk 1", "Disk 3"] && idle.disks[1].dates == idle.disks[1].dates.sorted() && idle.latest?.name == "Disk 2")
        check("Time Machine : au repos, âge de la dernière sauvegarde", r.display(.backup) == "2 h" && !idle.isRunning && r.details.map(\.name) == ["Status", "Latest backup", "Automatic"] && r.details[1].value.hasSuffix("Disk 2") && r.details[2].value == "Every hour")
        check("Time Machine : état de chaque disque", idle.disks[0].summary.hasPrefix("Connected · 400 GB free of 1.0 TB · 2 backups since ") && idle.disks[0].summary.hasSuffix("encrypted") && idle.disks[1].summary.hasPrefix("Not plugged in") && idle.disks[2].summary == "Network, not connected · 400 GB free of 1.0 TB")
        let run = backup(three, copying), t = run.reading(now: now)
        check("Time Machine : sauvegarde en cours", t.display(.backup) == "45%" && t.details.map(\.value).prefix(4) == ["Backing up · 45.0%", "Disk 2", "12 GB", "12 min"])
        // Relevé pendant une vraie sauvegarde : macOS affichait alors 26,6 %.
        let real = backup(three, ["Running": true, "BackupPhase": "Copying", "FractionOfProgressBar": 0.9, "Progress": ["Percent": 0.1844, "bytes": 5.27e9, "totalBytes": 816e9] as [String: Any]]).reading(now: now)
        let search = backup(three, ["Running": true, "BackupPhase": "FindingChanges", "FractionOfProgressBar": 0.1, "FractionDone": 0.5])
        check("Time Machine : même avancement que macOS", real.details[0].value == "Backing up · 26.6%" && real.display(.backup) == "27%" && real.details.contains { $0 == ("Copied", "5.3 GB") } && abs(search.progress! - 0.05) < 1e-9)
        let start = backup(three, ["Running": true, "BackupPhase": "FindingChanges", "Percent": "-1"])
        check("Time Machine : avancement encore inconnu", start.progress == nil && start.reading(now: now).display(.backup) == "…" && start.step == "Looking for changes")
        let none = backup([]).reading(now: now), never = backup([three[2]]).reading(now: now), off = backup([three[0]], auto: false).reading(now: now)
        check("Time Machine : aucun disque, jamais sauvegardé, automatique coupé", none.display(.backup) == "–" && none.details.count == 1 && never.display(.backup) == "–" && never.level == 1 && off.details.last?.value == "Off")
        check("Time Machine : échec signalé seulement disque branché", backup([disk(1, now, days: [1], mounted: true, result: 21)]).disks[0].summary.hasPrefix("Last attempt failed") && !backup([disk(1, now, days: [1], result: 18)]).disks[0].failed)
        // « Sauvegarder maintenant » : du clic au début de la sauvegarde.
        func asked(_ r: BackupRequest) -> Backup { var b = idle; b.request = r.state; return b }
        var q = BackupRequest()
        q.ask(idle, now: 100); q.follow(idle, now: 110)
        check("Sauvegarder maintenant : démarrage annoncé", q.state == .starting && !asked(q).canStart && asked(q).reading(now: now).details[0].value == "Starting the backup")
        var begun = q; begun.follow(run, now: 112)
        var fast = q; fast.follow(backup([disk(2, now, days: [0], mounted: true)]), now: 112)
        check("Sauvegarder maintenant : commencée, ou déjà finie", begun.state == nil && fast.state == nil && !run.canStart)
        q.follow(idle, now: 131)
        check("Sauvegarder maintenant : jamais commencée, c'est dit et on peut réessayer", q.state == .refused && asked(q).canStart && asked(q).step == "The backup did not start")
        q.follow(idle, now: 192)
        check("Sauvegarder maintenant : le message s'efface", q.state == nil)
        check("Sauvegarder maintenant : il faut un disque joignable", idle.canStart && !backup([three[0]]).canStart && backup([three[2]]).canStart && !backup([]).canStart)
        let ages: [Double] = [3540, 3600, 169_200, 172_800, 1_123_200]
        check("Time Machine : âges", ages.map { Backup.age($0) } == ["59 min", "1 h", "47 h", "2 d", "13 d"])
        config.alerts = [.backup]
        config.setAlertAbove(true, .backup); config.setAlertLevel(10, .backup)
        check("Time Machine : alerte sur l'ancienneté", !config.isAlert(.backup, r) && config.isAlert(.backup, off) && config.isAlert(.backup, never) && !config.isAlert(.backup, none))
        config.alerts = []
    }
}

extension AppDelegate {
    func backupSteps(_ then: (Double, @escaping () -> Void) -> Void, _ check: @escaping (String, Bool) -> Void, _ shoot: @escaping (NSView, String) -> Void) {
        let now = Date(), three = BackupTest.three(now), copying = BackupTest.copying
        func show(_ b: Backup) {
            self.timer?.invalidate()
            self.readings[.backup] = b.reading(now: now)
            self.history[.backup] = [self.readings[.backup]!.level]
            self.render()
        }
        then(0.2) {
            BackupTest.logic(self.config, check)
            // Types du SMC propres aux Mac Intel.
            let smc: [(String, [UInt8], Double?)] = [("sp78", [0x2A, 0x80, 0, 0], 42.5), ("sp78", [0xFF, 0x00, 0, 0], -1), ("sp96", [0x04, 0x20, 0, 0], 16.5), ("fpe2", [0x1F, 0x40, 0, 0], 2000),
                                                     ("ui8 ", [2, 0, 0, 0], 2), ("ui16", [1, 0, 0, 0], 256), ("flt ", [0, 0, 0x28, 0x42], 42), ("ch8*", [1, 2, 3, 4], nil)]
            check("capteurs : tous les formats, dont ceux des Mac Intel", smc.allSatisfy { Sensors.decode($0.0, $0.1) == $0.2 })
            print("       processeur testé :", isTranslated ? "Intel (Rosetta)" : "natif")
            self.config.panel = Metric.allCases
            self.config.bar = [.metric(.cpu), .metric(.backup)]
            self.items[.metric(.backup)]!.button!.performClick(nil)
        }
        then(0.6) {
            check("Time Machine : dans la barre, avec son icône", self.config.icon(.metric(.backup), .backup) == Metric.backup.icons[0].symbol && !self.config.parts(.metric(.backup)).contains(.columns))
            check("Time Machine : panneau ouvert, \(Int(self.panel.size.height)) points de haut", self.popover.isShown && self.shown == .backup && self.panel.size.height < 800)
            show(BackupTest.backup(three)); shoot(self.panel.view, "time-machine")
            let b = self.panel.backUp
            check("Sauvegarder maintenant : bouton prêt, seul à côté de la roue dentée", !b.isHidden && b.isEnabled && b.title == tr("Sauvegarder maintenant", "Back Up Now") && self.panel.reset.isHidden)
            // Un suivi à part, qui ne sait rien de ce Mac : aucune vraie sauvegarde n'est lancée.
            let tm = TimeMachine(), click = self.panel.onBackup, answered = DispatchSemaphore(value: 0)
            var launched = 0
            tm.launch = { launched += 1; Thread.sleep(forTimeInterval: 0.3); return true }
            self.panel.onBackup = { tm.start { answered.signal() } }
            b.performClick(nil); b.performClick(nil)
            check("Sauvegarder maintenant : deux clics, une seule demande", answered.wait(timeout: .now() + 5) == .success && answered.wait(timeout: .now() + 0.5) == .timedOut && launched == 1)
            self.panel.onBackup = click
            show(BackupTest.backup(three, copying)); shoot(self.panel.view, "time-machine-en-cours")
            check("Sauvegarder maintenant : inactif pendant une sauvegarde", !b.isHidden && !b.isEnabled)
            show(BackupTest.backup([three[0]]))
            check("Sauvegarder maintenant : inactif sans disque branché", !b.isEnabled && b.toolTip != nil)
            show(BackupTest.backup((1...6).map { BackupTest.disk($0, now, days: [Double($0)], mounted: $0 == 1) }, copying)); shoot(self.panel.view, "time-machine-six")
            self.config.panel = [.cpu, .backup]
            show(BackupTest.backup(three)); shoot(self.panel.view, "time-machine-etroit")
            self.popover.close()
        }
        then(0.4) {
            self.settings?.select(.metric(.backup))
            if let w = self.settings?.window { shoot(w.contentView!, "fiche-backup") }
        }
    }
}

/// Page « Bulle » : ordre des infos et nombre d'applis.
enum BubbleTest {
    static func logic(_ check: (String, Bool) -> Void) {
        let name = "local.braise.selftest.bubble", shelf = UserDefaults(suiteName: name)!
        shelf.removePersistentDomain(forName: name)
        defer { shelf.removePersistentDomain(forName: name) }
        let c = Config(store: shelf, available: Set(Metric.allCases).subtracting([.fan]))
        c.bar = [.metric(.wifi), .metric(.cpu)]
        check("ordre de la bulle : celui de la barre au départ", !c.bubbleSorted && c.bubbleOrder.prefix(2) == [.wifi, .cpu] && c.bubbleOrder.count == Metric.allCases.count - 1 && c.bubbleMetrics == [.wifi, .cpu, .ram, .band])
        c.bubbleOrder = [.ram] + c.bubbleOrder.filter { $0 != .ram }
        c.bar = [.metric(.band)]
        check("ordre de la bulle : choisi, il ne suit plus la barre", c.bubbleSorted && c.bubbleMetrics == [.ram, .wifi, .cpu, .band])
        c.bubbleMetrics = c.bubbleMetrics.filter { $0 != .wifi }; c.bubbleMetrics += [.wifi]
        check("ordre de la bulle : une info recochée reprend sa place", c.bubbleMetrics == [.ram, .wifi, .cpu, .band])
        c.found([.fan])
        check("ordre de la bulle : une info nouvelle s'ajoute à la fin", c.bubbleOrder.last == .fan && c.bubbleOrder.first == .ram)
        c.followBar()
        check("ordre de la bulle : retour à celui de la barre", !c.bubbleSorted && c.bubbleOrder.first == .band)
        c.setBubbleCount(3, .cpu); c.setBubbleCount(99, .ram); c.setBubbleCount(4, .battery)
        check("applis dans la bulle : une par défaut, cinq au plus, aucune pour la batterie", c.bubbleCount(.cpu) == 3 && c.bubbleCount(.ram) == 5 && c.bubbleCount(.gpu) == 1 && c.bubbleCount(.battery) == 1)
        let rows = ["CPU", "", "", "RAM", "", "SSD"].map { Bubble.Row(title: $0, symbol: "", name: "x", path: nil, value: "1") }
        check("bulle : écran trop bas, les applis en plus partent d'abord", Bubble.fit(rows, 9).count == 6 && Bubble.fit(rows, 4).map(\.title) == ["CPU", "", "RAM", "SSD"] && Bubble.fit(rows, 2).map(\.title) == ["CPU", "RAM"] && Bubble.fit(rows, 0).count == 1)
    }
    /// Glisse une ligne avec de vrais événements souris, sans la lâcher ; rend de quoi la lâcher.
    static func drag(_ l: BubbleList, _ m: Metric, to i: Int) -> () -> Void {
        func mouse(_ t: NSEvent.EventType, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: l.convert(NSPoint(x: 150, y: y), to: nil), modifierFlags: [], timestamp: 0, windowNumber: l.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let to = (CGFloat(i) + 0.5) * BubbleList.row
        l.mouseDown(with: mouse(.leftMouseDown, l.frame(of: m)!.midY))
        l.mouseDragged(with: mouse(.leftMouseDragged, to + 6))
        return { l.mouseUp(with: mouse(.leftMouseUp, to + 6)) }
    }
}
extension AppDelegate {
    func bubbleSteps(_ then: (Double, @escaping () -> Void) -> Void, _ check: @escaping (String, Bool) -> Void, _ shoot: @escaping (NSView, String) -> Void) {
        then(0.3) {
            BubbleTest.logic(check)
            let s = self.settings!, l = s.bubbleList, first = l.order[0]
            s.select(.bubble)
            check("page Bulle : seule ouverte, toutes les infos", s.openSheets == 1 && s.page == .bubble && s.selection == nil && Set(l.order) == self.config.available)
            let drop = BubbleTest.drag(l, .wifi, to: 0)
            check("page Bulle : pendant le glisser, rien n'est encore changé", l.order.prefix(2) == [.wifi, first] && !self.config.bubbleSorted)
            shoot(s.window.contentView!, "bulle-glisser")
            drop()
            check("page Bulle : glisser-déposer, Wi-Fi en premier", self.config.bubbleOrder.prefix(2) == [.wifi, first])
            BubbleTest.drag(l, .wifi, to: 99)()
            check("page Bulle : glissée au-delà du bas, elle finit dernière", self.config.bubbleOrder.last == .wifi)
            BubbleTest.drag(l, .wifi, to: 0)()
            s.chooseBubbleCount(.ram, 3)
            check("page Bulle : trois applis pour la mémoire", self.config.bubbleCount(.ram) == 3 && l.count(.battery) == nil)
        }
        then(2.5) {
            let rows = self.bubble.rows, i = rows.firstIndex { $0.title == Metric.ram.title }
            check("bulle : ordre choisi, trois applis pour la mémoire", rows.first?.title == Metric.wifi.title && i.map { rows.count > $0 + 2 && rows[$0 + 1].title.isEmpty && rows[$0 + 2].title.isEmpty && rows[$0 + 1].path != nil } == true)
            shoot(self.bubble.view, "bulle-applis")
            shoot(self.settings!.window.contentView!, "page-bulle")
            self.settings!.chooseBubbleCount(.ram, 1)
            self.settings!.bubbleFollowsBar()
            check("page Bulle : bouton « Suivre la barre »", !self.config.bubbleSorted)
        }
    }
}

/// Une configuration par écran : les écrans sont fabriqués, celui du Mac ne bouge pas.
enum ScreenTest {
    static let small = Display(id: "A", name: "Small"), big = Display(id: "B", name: "Big")
    static func logic(_ check: (String, Bool) -> Void) {
        let name = "local.braise.selftest.screens", shelf = UserDefaults(suiteName: name)!
        shelf.removePersistentDomain(forName: name)
        defer { shelf.removePersistentDomain(forName: name) }
        let c = Config(store: shelf, available: Set(Metric.allCases))
        var changes = 0
        c.bar = [.metric(.cpu)]
        c.onChange = { changes += 1 }
        check("écrans : sans l'option, rien ne change", !c.move(to: big) && changes == 0 && c.bar == [.metric(.cpu)] && shelf.object(forKey: "screens") == nil)
        c.setPerScreen(true, small)
        c.compact = true; c.palette = "Océan"
        changes = 0
        check("écrans : un écran inconnu part des réglages en service", c.move(to: big) && changes == 1 && c.bar == [.metric(.cpu)] && c.compact)
        c.bar = [.metric(.cpu), .metric(.ram), .metric(.disk)]; c.compact = false; c.gap = 30
        c.setParts([.value], .metric(.cpu)); c.setIcon("brain", .metric(.ram)); c.alerts = [.cpu]
        c.move(to: small)
        check("écrans : chacun retrouve ses réglages", c.bar == [.metric(.cpu)] && c.compact && c.gap == Config.systemGap && c.parts(.metric(.cpu)) == .all && c.icon(.metric(.ram), .ram) == nil)
        check("écrans : le reste est commun", c.palette == "Océan" && c.alerts == [.cpu])
        changes = 0
        check("écrans : même écran, rien à faire", !c.move(to: small) && changes == 0)
        c.move(to: big)
        check("écrans : retour au grand écran", c.bar.count == 3 && !c.compact && c.gap == 30 && c.parts(.metric(.cpu)) == .value && c.icon(.metric(.ram), .ram) == "brain")
        let again = Config(store: UserDefaults(suiteName: name)!, available: Set(Metric.allCases))
        again.move(to: small)
        check("écrans : réglages retrouvés après un redémarrage sur un autre écran", again.bar == [.metric(.cpu)] && again.compact)
        again.setPerScreen(false, small)
        check("écrans : option retirée, la barre reste telle quelle", !again.move(to: big) && again.bar == [.metric(.cpu)])
        again.setPerScreen(true, small); again.move(to: big)
        check("écrans : option remise, les autres écrans n'ont rien perdu", again.bar.count == 3 && again.gap == 30)
        again.setPerScreen(false, big); again.bar = [.metric(.gpu)]; again.setPerScreen(true, small)
        check("écrans : option remise depuis un autre écran", again.bar == [.metric(.gpu)] && again.move(to: big) && again.bar.count == 3)
    }
}
extension AppDelegate {
    func screenSteps(_ then: (Double, @escaping () -> Void) -> Void, _ check: @escaping (String, Bool) -> Void, _ shoot: @escaping (NSView, String) -> Void) {
        then(0.2) {
            ScreenTest.logic(check)
            self.display = { ScreenTest.small }
            self.config.separate = false; self.config.compact = false; self.config.gap = Config.systemGap
            self.config.bar = [.metric(.cpu)]
            if self.config.perScreen { self.settings!.togglePerScreen() }
            self.settings!.togglePerScreen()
            check("écrans : option activée dans les réglages", self.config.perScreen && self.store.string(forKey: "screen") == "A")
            self.display = { ScreenTest.big }
            for _ in 0..<3 { self.screensChanged() }   // macOS envoie plusieurs avis
        }
        then(1.6) {
            self.config.bar = [.metric(.cpu), .metric(.ram), .metric(.disk)]
            check("écrans : grand écran, trois icônes", self.store.string(forKey: "screen") == "B" && self.items.count == 3)
            if let w = self.settings?.window { shoot(w.contentView!, "ecrans") }
            self.display = { ScreenTest.small }
            self.screensChanged()
        }
        then(1.6) {
            check("écrans : retour au petit, une seule icône", self.store.string(forKey: "screen") == "A" && self.items.count == 1 && self.config.bar == [.metric(.cpu)])
            self.settings!.togglePerScreen()
            check("écrans : option retirée", !self.config.perScreen)
            self.display = { Display.main }
            self.settings!.toggleMainOnly()
        }
        // Avec un seul écran branché, seules ses propres copies (ou aucune) sont vérifiées.
        then(1) {
            let copies = self.items.values.flatMap(Copies.all), main = Display.main?.id
            print("       écrans : \(NSScreen.screens.count), copies de l'icône : \(copies.count)")
            check("copies : cachées hors de l'écran principal", self.config.mainOnly && copies.allSatisfy { $0.view.isHidden == ($0.screen != main) } && (NSScreen.screens.count == 1 || !NSScreen.screensHaveSeparateSpaces || copies.contains { $0.view.isHidden }))
            self.settings!.toggleMainOnly()
            check("copies : toutes revenues sans l'option", !self.config.mainOnly && self.items.values.flatMap(Copies.all).allSatisfy { !$0.view.isHidden })
        }
    }
}
