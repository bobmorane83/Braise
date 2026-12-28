import AppKit
import CoreLocation
import CoreWLAN
import Security

/// Un point d'accès à portée. Plusieurs peuvent porter le même nom de réseau.
struct AccessPoint: Equatable {
    let id: String   // BSSID
    var name: String
    var level: Double
    var band: String
    var channel: Int
    var secured: Bool
    var current: Bool
}

/// Recherche et choix des points d'accès. Ne travaille que lorsque la fiche Wi-Fi est ouverte.
final class Networks: NSObject, CLLocationManagerDelegate {
    enum Access { case off, unasked, refused, granted }   // off : localisation coupée pour tout le Mac
    enum Failure: Error { case gone, other(String) }
    private let queue = DispatchQueue(label: "braise.scan", qos: .userInitiated)
    private let manager = CLLocationManager()
    private var found: [String: (ap: AccessPoint, network: CWNetwork, seen: TimeInterval)] = [:]
    private var busy = false
    private(set) var searched = false
    private(set) var joining: String?   // BSSID en cours de connexion
    var onChange: (() -> Void)?

    override init() { super.init(); manager.delegate = self }

    /// macOS ne donne le nom des réseaux qu'aux apps autorisées à la localisation. Braise ne lit pas la position.
    var access: Access {
        if !CLLocationManager.locationServicesEnabled() { return .off }
        switch manager.authorizationStatus {
        case .notDetermined: return .unasked
        case .denied, .restricted: return .refused
        default: return .granted
        }
    }
    func ask() {
        NSApp.activate(ignoringOtherApps: true)
        if access == .refused || access == .off {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
        } else {
            manager.requestWhenInUseAuthorization()
            manager.startUpdatingLocation()   // sans quoi macOS n'affiche pas toujours la demande ; arrêté dès la réponse
        }
    }
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        if access != .unasked { m.stopUpdatingLocation() }   // réponse donnée
        onChange?()
    }
    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) { m.stopUpdatingLocation() }
    func locationManager(_ m: CLLocationManager, didFailWithError e: Error) { if access != .unasked { m.stopUpdatingLocation() } }

    var list: [AccessPoint] { found.values.map(\.ap).sorted { ($0.current ? 1 : 0, $0.level, $0.id) > ($1.current ? 1 : 0, $1.level, $1.id) } }

    /// Une recherche dure quelques secondes : la suivante ne part qu'une fois la précédente finie.
    func scan() {
        guard access == .granted, !busy, joining == nil else { return }
        busy = true
        queue.async {
            let w = CWWiFiClient.shared().interface()
            let nets = w.flatMap { $0.powerOn() ? try? $0.scanForNetworks(withName: nil) : [] }
            let here = w?.bssid()
            DispatchQueue.main.async {
                self.busy = false
                self.searched = true
                if let nets { self.merge(nets, here) }
                self.onChange?()
            }
        }
    }
    private static func band(_ c: CWChannel?) -> String {
        [CWChannelBand.band2GHz: tr("2,4 GHz", "2.4 GHz"), .band5GHz: "5 GHz", .band6GHz: "6 GHz"][c?.channelBand ?? .bandUnknown] ?? "–"
    }
    /// Point d'accès courant, pour la bulle. Sans localisation, macOS masque son nom.
    static func current() -> (name: String, detail: String)? {
        guard let w = CWWiFiClient.shared().interface() else { return nil }
        guard w.powerOn() else { return (tr("Désactivé", "Off"), "") }
        guard w.rssiValue() < 0 else { return (tr("Non connecté", "Not connected"), "") }
        let c = w.wlanChannel()
        return (w.ssid() ?? tr("Nom masqué", "Name hidden"), band(c) + tr(" · canal ", " · channel ") + (c.map { "\($0.channelNumber)" } ?? "–"))
    }
    private func merge(_ nets: Set<CWNetwork>, _ here: String?) {
        let now = ProcessInfo.processInfo.systemUptime
        for n in nets {
            guard let id = n.bssid, let name = n.ssid, !name.isEmpty else { continue }   // réseau masqué : impossible à nommer
            let band = Self.band(n.wlanChannel)
            found[id] = (AccessPoint(id: id, name: name, level: SystemSampler.reception(Double(n.rssiValue)), band: band,
                                     channel: n.wlanChannel?.channelNumber ?? 0, secured: !n.supportsSecurity(.none), current: false), n, now)
        }
        // Une recherche peut manquer un point d'accès : il reste affiché quelques secondes.
        found = found.filter { nets.isEmpty ? false : now - $0.value.seen < 12 }
        for id in found.keys { found[id]!.ap.current = id == here }
    }

    func isEnterprise(_ id: String) -> Bool {
        guard let n = found[id]?.network else { return false }
        return [CWSecurity.wpaEnterprise, .wpaEnterpriseMixed, .wpa2Enterprise, .wpa3Enterprise].contains { n.supportsSecurity($0) }
    }
    /// Rejoint ce point d'accès précis, pas seulement le réseau du même nom.
    func join(_ id: String, password: String?, done: @escaping (Failure?) -> Void) {
        guard joining == nil, let n = found[id]?.network else { return done(.gone) }
        joining = id
        onChange?()
        queue.async {
            var failure: Failure?
            if let w = CWWiFiClient.shared().interface() {
                do { try w.associate(to: n, password: password) } catch { failure = .other(error.localizedDescription) }
            } else { failure = .gone }
            let here = CWWiFiClient.shared().interface()?.bssid()
            DispatchQueue.main.async {
                self.joining = nil
                for k in self.found.keys { self.found[k]!.ap.current = k == here }
                self.onChange?()
                done(failure)
            }
        }
    }

    /// Réseau déjà enregistré sur ce Mac.
    static func known(_ ssid: String) -> Bool {
        let profiles = CWWiFiClient.shared().interface()?.configuration()?.networkProfiles.array as? [CWNetworkProfile] ?? []
        return profiles.contains { $0.ssid == ssid }
    }
    /// Mot de passe enregistré par macOS. Le trousseau du système demande lui-même l'accord d'un administrateur.
    func systemPassword(_ ssid: String, done: @escaping (String?) -> Void) {
        queue.async {
            var out: NSString?
            let found = CWKeychainFindWiFiPassword(.system, Data(ssid.utf8), &out) == errSecSuccess
            DispatchQueue.main.async { done(found ? out as String? : nil) }
        }
    }

    // MARK: Mots de passe, dans le trousseau de l'utilisateur

    private static func item(_ ssid: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Braise Wi-Fi", kSecAttrAccount: ssid]
    }
    static func password(_ ssid: String) -> String? {
        var out: CFTypeRef?
        let q = item(ssid).merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func remember(_ password: String, _ ssid: String) {
        forget(ssid)
        SecItemAdd(item(ssid).merging([kSecValueData: Data(password.utf8)]) { $1 } as CFDictionary, nil)
    }
    static func forget(_ ssid: String) { SecItemDelete(item(ssid) as CFDictionary) }
}

/// Une ligne de la liste : réception, nom, bande et canal.
final class AccessPointRow: NSView {
    var ap: AccessPoint { didSet { refresh() } }
    var twin = false { didSet { needsDisplay = true } }   // un autre point d'accès porte le même nom
    var joining = false { didSet { needsDisplay = true } }
    var onPick: ((AccessPoint) -> Void)?
    private var hover = false { didSet { needsDisplay = true } }

    init(_ a: AccessPoint) {
        ap = a
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    private func refresh() {
        needsDisplay = true
        toolTip = tr("Point d'accès \(ap.id)", "Access point \(ap.id)")
        setAccessibilityLabel("\(ap.name), \(ap.band), " + tr("canal", "channel") + " \(ap.channel), " + tr("réception", "signal") + " \(percent(ap.level))" + (ap.current ? tr(", connecté", ", connected") : ""))
    }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) { if bounds.contains(convert(e.locationInWindow, from: nil)) { onPick?(ap) } }
    override func accessibilityPerformPress() -> Bool { onPick?(ap); return true }

    override func draw(_ dirtyRect: NSRect) {
        if hover || ap.current {
            NSColor.labelColor.withAlphaComponent(hover ? 0.10 : 0.05).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        Ember.waves(ap.level, in: NSRect(x: 7, y: 7, width: 15, height: 11), color: ap.current ? Ember.ink(0.4) : .labelColor)
        let side = joining ? tr("Connexion…", "Connecting…") : (ap.current ? tr("Connecté · ", "Connected · ") : "") + tr("\(ap.band) · canal \(ap.channel)", "\(ap.band) · channel \(ap.channel)")
        let right = styled(side, 10.5, .regular, .secondaryLabelColor), rw = ceil(right.size().width)
        right.draw(at: NSPoint(x: bounds.width - 8 - rw, y: 6))
        let name = NSMutableAttributedString(attributedString: styled(ap.name, 12, ap.current ? .semibold : .regular))
        if twin { name.append(styled("  " + ap.id.suffix(5).uppercased(), 10, .regular, .tertiaryLabelColor)) }
        name.draw(in: NSRect(x: 30, y: 5, width: max(0, bounds.width - rw - 46), height: 16))
    }
}

/// Liste défilante des points d'accès, sous le détail du Wi-Fi.
final class AccessPointList: NSView {
    private final class Stack: NSView { override var isFlipped: Bool { true } }
    private let scroll = NSScrollView(), stack = Stack(), note = NSTextField(wrappingLabelWithString: ""), button = NSButton()
    private var rows: [AccessPointRow] = []
    var onPick: ((AccessPoint) -> Void)?
    var onAsk: (() -> Void)?
    private static let row: CGFloat = 25

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = stack
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(ask)
        [scroll, note, button].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func ask() { onAsk?() }
    var count: Int { rows.count }
    var order: [String] { rows.map(\.ap.id) }

    func show(_ list: [AccessPoint], access: Networks.Access, searched: Bool, joining: String?, hovering: Bool? = nil) {
        scroll.frame = bounds
        note.frame = NSRect(x: 2, y: bounds.height - 56, width: bounds.width - 4, height: 50)
        button.frame = NSRect(x: -4, y: bounds.height - 90, width: 190, height: 30)
        let ok = access == .granted
        button.isHidden = ok
        button.title = access == .unasked ? tr("Autoriser…", "Allow…") : tr("Ouvrir les réglages…", "Open Settings…")
        note.isHidden = ok && !list.isEmpty
        note.stringValue = access == .off ? tr("La localisation est désactivée sur ce Mac. Active-la dans les réglages, puis reviens ici pour autoriser Braise à lire le nom des réseaux.", "Location Services are off on this Mac. Turn them on in Settings, then come back here to let Braise read network names.")
            : access == .refused ? tr("Active Braise dans la liste de la localisation pour voir le nom des réseaux. Braise ne lit pas ta position.", "Turn on Braise in the Location Services list to see network names. Braise does not read your location.")
            : !ok ? tr("macOS réserve le nom des réseaux aux apps autorisées à la localisation. Braise ne lit pas ta position.", "macOS only shows network names to apps allowed to use Location Services. Braise does not read your location.")
            : searched ? tr("Aucun réseau à portée.", "No network in range.") : tr("Recherche en cours…", "Searching…")
        scroll.isHidden = !ok
        // Sous le pointeur, l'ordre ne change pas : on ne clique pas sur une ligne qui vient de bouger.
        let inside = hovering ?? (window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false)
        var next = ok ? list : []
        if inside {
            let old = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.ap.id, $0) })
            next = next.enumerated().sorted { (old[$0.element.id] ?? 1000 + $0.offset) < (old[$1.element.id] ?? 1000 + $1.offset) }.map(\.element)
        }
        while rows.count > next.count { rows.removeLast().removeFromSuperview() }
        let names = Dictionary(grouping: next, by: \.name)
        stack.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height, CGFloat(next.count) * Self.row))
        for (i, a) in next.enumerated() {
            if i == rows.count {
                let r = AccessPointRow(a)
                r.onPick = { [weak self] in self?.onPick?($0) }
                stack.addSubview(r)
                rows.append(r)
            }
            rows[i].frame = NSRect(x: 0, y: CGFloat(i) * Self.row, width: bounds.width, height: Self.row)
            rows[i].ap = a
            rows[i].twin = names[a.name]!.count > 1
            rows[i].joining = joining == a.id
        }
    }
}
