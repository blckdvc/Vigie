import AppKit
import ServiceManagement
import SwiftUI

@main
struct VigieApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store.shared
    @AppStorage("zoom") private var zoom = 1.0
    @AppStorage("sidebarMode") private var sidebarMode = "drives"

    init() {
        // Started in the menu bar: macOS must not bring back the window of the last session.
        if !Prefs.demo && UserDefaults.standard.bool(forKey: "startInMenuBar") {
            UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        } else {
            UserDefaults.standard.removeObject(forKey: "NSQuitAlwaysKeepsWindows")
        }
        _ = Updater.shared
    }

    var body: some Scene {
        mainWindow.launchHidden(!Prefs.demo && UserDefaults.standard.bool(forKey: "startInMenuBar"))
        others
    }

    private var mainWindow: some Scene {
        Window("Vigie", id: "main") {
            MainContent()
                .environmentObject(store)
                .frame(minWidth: 760 * zoom, minHeight: 460 * zoom)
        }
        .defaultSize(width: 1040, height: 700)
        .commands {
            CommandGroup(replacing: .appInfo) { AboutButton() }
            CommandGroup(after: .appInfo) {
                Button(L("Rechercher les mises à jour…")) { Updater.shared.check() }
            }
            CommandGroup(after: .toolbar) {
                Button(L("Actualiser")) { store.refresh() }
                    .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button(L("Afficher par disque")) { sidebarMode = "drives" }
                    .keyboardShortcut("1", modifiers: .command)
                Button(L("Afficher par volume")) { sidebarMode = "volumes" }
                    .keyboardShortcut("2", modifiers: .command)
                Divider()
                Button(L("Agrandir")) { zoom = min(2.0, (zoom * 10).rounded() / 10 + 0.1) }
                    .keyboardShortcut("+", modifiers: .command)
                Button(L("Réduire")) { zoom = max(0.7, (zoom * 10).rounded() / 10 - 0.1) }
                    .keyboardShortcut("-", modifiers: .command)
                Button(L("Taille réelle")) { zoom = 1.0 }
                    .keyboardShortcut("0", modifiers: .command)
                Divider()
            }
        }

    }

    @SceneBuilder private var others: some Scene {
        Window(L("À propos de Vigie"), id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        Settings {
            SettingsView().environmentObject(store)
        }

        MenuBarExtra {
            MenuBarContent().environmentObject(store)
        } label: {
            MenuBarLabel().environmentObject(store)
        }
    }
}

/// The content of the main window, taken down while the window is closed:
/// SwiftUI otherwise keeps every view of a closed window alive.
struct MainContent: View {
    @State private var shown = true

    private static func isMain(_ note: Notification) -> Bool {
        (note.object as? NSWindow)?.identifier?.rawValue.hasPrefix("main") == true
    }

    var body: some View {
        Group {
            if shown { ContentView() } else { Color.clear }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard Self.isMain(note) else { return }
            shown = false
            // Then hand the freed memory back to the system.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if !shown { malloc_zone_pressure_relief(nil, 0) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if Self.isMain(note) { shown = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            if Self.isMain(note), (note.object as? NSWindow)?.isVisible == true { shown = true }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let openMain = Notification.Name("VigieOpenMain")

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Before the first window, so that the Dock icon never shows up.
        if !Prefs.demo && UserDefaults.standard.bool(forKey: "hideDockIcon") { DockIcon.set(hidden: true) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { NotificationCenter.default.post(name: Self.openMain, object: nil) }
        return flag
    }
}

/// The app's icon in the Dock. Hidden, Vigie lives in the menu bar only:
/// no Dock icon, no app switcher entry and no menus at the top of the
/// screen, but its windows still open and take the focus.
enum DockIcon {
    static func set(hidden: Bool) {
        NSApp.setActivationPolicy(hidden ? .accessory : .regular)
    }

    /// Applies the setting while the app runs, and brings its windows back
    /// to the front: changing the policy leaves the app inactive.
    static func change(hidden: Bool) {
        set(hidden: hidden)
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }
}

extension Scene {
    /// Leaves the window closed at launch (macOS 15 and later), so the app
    /// starts in the menu bar without ever building its window.
    func launchHidden(_ hidden: Bool) -> some Scene {
        if #available(macOS 15, *) {
            // Without the second line macOS reopens a window that was open at the last quit.
            return self.defaultLaunchBehavior(hidden ? .suppressed : .automatic)
                .restorationBehavior(hidden ? .disabled : .automatic)
        } else {
            return self
        }
    }
}

struct AboutButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button(L("À propos de Vigie")) {
            openWindow(id: "about")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

/// The app's glyph in the menu bar, with a small coloured dot that sums up
/// the state of all the drives: green, orange or red (grey while unknown).
struct MenuBarLabel: View {
    @EnvironmentObject var store: Store

    static func icon(for health: Health) -> NSImage {
        let image = NSImage(size: NSSize(width: 21, height: 18), flipped: false) { _ in
            guard let glyph = NSImage(named: "MenuIcon"), let ctx = NSGraphicsContext.current else { return false }
            let box = NSRect(x: 0, y: 0, width: 18, height: 18)
            // The glyph, in the colour the menu bar uses for its own icons.
            glyph.draw(in: box)
            NSColor.labelColor.set()
            box.fill(using: .sourceIn)
            // The dot, in the lower right corner, with a thin gap around it.
            let dot = NSRect(x: 14, y: 0.5, width: 6.5, height: 6.5)
            ctx.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            ctx.compositingOperation = .sourceOver
            health.nsColor.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(nsImage: Self.icon(for: store.worst))
            .help(store.worst.label)
            // The only view alive while the window is closed: it opens the
            // window when the app is clicked in the Dock or opened again.
            .onReceive(NotificationCenter.default.publisher(for: AppDelegate.openMain)) { _ in
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
    }
}

struct MenuBarContent: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage("selectedDrive") private var selected = ""

    var body: some View {
        ForEach(store.drives) { d in
            Button {
                selected = d.id
                open()
            } label: {
                Label(line(d), systemImage: d.health.symbol)
            }
        }
        if store.drives.isEmpty { Text(L("Aucun disque détecté")) }
        if !store.raids.isEmpty {
            Divider()
            ForEach(store.raids) { r in
                Button {
                    selected = r.key
                    open()
                } label: {
                    Label("\(r.name) — \(r.level) · \(r.stateLabel)", systemImage: r.health.symbol)
                }
            }
        }
        Divider()
        Button(L("Ouvrir Vigie")) { open() }
        Button(L("Actualiser maintenant")) { store.refresh() }
        // Without a Dock icon, the app's own menu is not on screen: this is
        // the way to the settings.
        Button(L("Réglages…")) {
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut(",")
        Divider()
        AboutButton()
        Button(L("Rechercher les mises à jour…")) { Updater.shared.check() }
        Divider()
        Button(L("Quitter Vigie")) { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func line(_ d: Drive) -> String {
        var s = d.model + " — " + d.health.label
        if let t = d.temperature { s += " · " + Fmt.temperature(t) }
        return s
    }

    private func open() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @AppStorage("zoom") private var zoom = 1.0
    @AppStorage("refreshMinutes") private var minutes = 30
    @AppStorage("notify") private var notify = true
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmClear = false
    @AppStorage("useSoftRAID") private var useSoftRAID = true
    @AppStorage("startInMenuBar") private var startInMenuBar = false
    @AppStorage("hideDockIcon") private var hideDockIcon = false
    @AppStorage("keepAwake") private var keepAwake = false
    @AppStorage("keepAwakeSeconds") private var keepAwakeSeconds = 60
    @AppStorage("keepAwakeChosen") private var keepAwakeChosen = ""
    @AppStorage("mailAlerts") private var mailAlerts = false
    @AppStorage("mailTo") private var mailTo = ""
    @AppStorage("mailFrom") private var mailFrom = ""
    @AppStorage("mailHost") private var mailHost = ""
    @AppStorage("mailPort") private var mailPort = 465
    @AppStorage("mailSecurity") private var mailSecurity = "ssl"
    @AppStorage("mailUser") private var mailUser = ""
    @State private var mailPassword = Prefs.demo ? "demo-password" : Mailer.password
    @State private var mailStatus = ""
    @State private var mailSending = false

    private func sendTestMail() {
        guard !Prefs.demo else { return }
        Mailer.password = mailPassword
        mailSending = true
        mailStatus = ""
        Mailer.send(subject: L("Vigie — e-mail d'essai"),
                    body: L("Ceci est un essai : les alertes de Vigie arriveront à cette adresse.")) { failure in
            mailSending = false
            mailStatus = failure.map { L("Échec : %@", $0) } ?? L("E-mail d'essai envoyé.")
        }
    }

    private func chosen(_ id: String) -> Binding<Bool> {
        Binding {
            keepAwakeChosen.split(separator: "\n").contains(Substring(id))
        } set: { on in
            var set = Set(keepAwakeChosen.split(separator: "\n").map(String.init))
            if on { set.insert(id) } else { set.remove(id) }
            keepAwakeChosen = set.sorted().joined(separator: "\n")
            store.updateKeepAwake()
        }
    }

    private var keepAwakeNote: String {
        L("Vigie relit un petit fichier caché (.vigie-keepawake) sur les disques cochés, tant que le clavier ou la souris ont servi dans les 10 dernières minutes. Un volume RAID se coche en entier : la lecture atteint tous ses disques.")
    }

    private var softraidInstalled: Bool { Prefs.demo || RaidReader.tool != nil }

    var body: some View {
        let z = Z(k: zoom)
        Form {
            Picker(L("Relever les disques"), selection: $minutes) {
                Text(L("toutes les 5 minutes")).tag(5)
                Text(L("toutes les 15 minutes")).tag(15)
                Text(L("toutes les 30 minutes")).tag(30)
                Text(L("toutes les heures")).tag(60)
                Text(L("toutes les 6 heures")).tag(360)
                Text(L("toutes les 12 heures")).tag(720)
                Text(L("une fois par jour")).tag(1440)
                Text(L("tous les 2 jours")).tag(2880)
                Text(L("une fois par semaine")).tag(10080)
                Text(L("à la demande seulement")).tag(0)
            }
            .onChange(of: minutes) { store.schedule() }

            HStack {
                Toggle(L("Prévenir par une notification quand un disque se dégrade"), isOn: $notify)
                Button(L("Essayer")) { store.testNotification() }
                    .disabled(!notify)
            }
            Toggle(L("Ouvrir Vigie à l'ouverture de session"), isOn: $atLogin)
                .onChange(of: atLogin) {
                    guard !Prefs.demo else { return }
                    do {
                        if atLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        atLogin = SMAppService.mainApp.status == .enabled
                    }
                }

            Section {
                Toggle(L("Empêcher la mise en veille de certains disques quand j'utilise le Mac"), isOn: $keepAwake)
                    .onChange(of: keepAwake) { store.updateKeepAwake() }
                if keepAwake {
                    Picker(L("Solliciter les disques"), selection: $keepAwakeSeconds) {
                        Text(L("toutes les 30 secondes")).tag(30)
                        Text(L("toutes les minutes")).tag(60)
                        Text(L("toutes les 2 minutes")).tag(120)
                        Text(L("toutes les 5 minutes")).tag(300)
                    }
                    .onChange(of: keepAwakeSeconds) { store.updateKeepAwake() }
                    let choices = store.keepAwakeChoices
                    if choices.isEmpty {
                        Text(L("Aucun disque avec un volume monté."))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(choices) { c in
                        Toggle(isOn: chosen(c.id)) {
                            VStack(alignment: .leading, spacing: z(1)) {
                                Text(c.title)
                                Text(c.detail)
                                    .font(z.font(11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            } footer: {
                Text(keepAwakeNote)
                    .font(z.font(11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                Toggle(L("Envoyer un e-mail quand un disque se dégrade"), isOn: $mailAlerts)
                if mailAlerts {
                    TextField(L("Destinataire"), text: $mailTo, prompt: Text(verbatim: "me@example.com"))
                    TextField(L("Expéditeur"), text: $mailFrom, prompt: Text(verbatim: "vigie@example.com"))
                    TextField(L("Serveur SMTP"), text: $mailHost, prompt: Text(verbatim: "smtp.example.com"))
                    Picker(L("Chiffrement"), selection: $mailSecurity) {
                        Text("SSL/TLS").tag("ssl")
                        Text("STARTTLS").tag("starttls")
                        Text(L("Aucun")).tag("none")
                    }
                    .onChange(of: mailSecurity) { mailPort = mailSecurity == "ssl" ? 465 : mailSecurity == "starttls" ? 587 : 25 }
                    TextField(L("Port"), value: $mailPort, format: .number.grouping(.never))
                    TextField(L("Identifiant"), text: $mailUser)
                    SecureField(L("Mot de passe"), text: $mailPassword)
                        .onSubmit { if !Prefs.demo { Mailer.password = mailPassword } }
                    HStack {
                        Button(L("Envoyer un e-mail d'essai")) { sendTestMail() }
                            .disabled(mailSending || mailHost.isEmpty || mailTo.isEmpty || mailFrom.isEmpty)
                        if mailSending { ProgressView().controlSize(.small) }
                        Text(mailStatus)
                            .font(z.font(11))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                }
            } footer: {
                Text(L("Un seul e-mail par relevé, pour ce qui passe à « À surveiller » ou pire. Le mot de passe est rangé dans le trousseau ; chez Gmail ou iCloud, il faut un mot de passe d'application."))
                    .font(z.font(11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onDisappear { if !Prefs.demo && mailAlerts { Mailer.password = mailPassword } }

            Section {
                Toggle(L("Masquer l'icône du Dock"), isOn: $hideDockIcon)
                    .onChange(of: hideDockIcon) { if !Prefs.demo { DockIcon.change(hidden: hideDockIcon) } }
            } footer: {
                Text(L("Vigie reste alors dans la barre de menus seulement : ses réglages et sa fenêtre s'ouvrent depuis son menu, et il n'apparaît plus dans le sélecteur d'apps (⌘⇥)."))
                    .font(z.font(11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if #available(macOS 15, *) {
                Section {
                    Toggle(L("Démarrer dans la barre de menus, sans ouvrir la fenêtre"), isOn: $startInMenuBar)
                } footer: {
                    Text(L("Vigie occupe alors près de deux fois moins de mémoire tant que sa fenêtre n'a pas été ouverte."))
                        .font(z.font(11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Section {
                Toggle(L("Compléter les volumes RAID avec SoftRAID"), isOn: $useSoftRAID)
                    .disabled(!softraidInstalled)
                    .onChange(of: useSoftRAID) { store.refresh() }
            } footer: {
                Text(softraidInstalled
                     ? L("Ajoute l'état exact du volume, sa dernière validation, ses réglages, les compteurs de chaque disque membre et le journal de SoftRAID. Le relevé prend alors deux à trois secondes. Sans cette option, Vigie lit le pilote intégré à macOS.")
                     : L("SoftRAID n'est pas installé sur ce Mac : Vigie lit le pilote intégré à macOS."))
                    .font(z.font(11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            LabeledContent(L("Journal")) {
                HStack {
                    Text(L("%d événements · %@", store.events.count, Fmt.capacity(store.journalBytes)))
                        .foregroundStyle(.secondary)
                    Button(L("Vider…")) { confirmClear = true }
                        .disabled(store.events.isEmpty)
                }
            }
        }
        .font(z.font(13))
        .formStyle(.grouped)
        .frame(width: 520 * zoom)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog(L("Vider le journal ?"), isPresented: $confirmClear) {
            Button(L("Vider le journal"), role: .destructive) { store.clearJournal() }
        } message: {
            Text(L("Les événements enregistrés seront effacés. L'état de référence de chaque disque est conservé."))
        }
    }
}

struct AboutView: View {
    @AppStorage("zoom") private var zoom = 1.0
    @Environment(\.dismiss) private var dismiss

    private var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
    }

    var body: some View {
        let z = Z(k: zoom)
        VStack(spacing: z(10)) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: z(112), height: z(112))
            Text("Vigie \(version)")
                .font(z.font(20, .semibold))
            Text(L("Surveille la santé de vos disques, sans rien installer d'autre."))
                .font(z.font(13))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("par blckdvc"))
                .font(z.font(12))
                .foregroundStyle(.secondary)
            Text(L("Libre et open source — si le cœur vous en dit, offrez-moi quelques tokens :"))
                .font(z.font(12))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, z(6))
            Button {
                NSWorkspace.shared.open(URL(string: "https://paypal.me/lbenh")!)
            } label: {
                Image(nsImage: NSImage(named: "buy-me-tokens") ?? NSImage())
                    .resizable()
                    .frame(width: z(179), height: z(40))
            }
            .buttonStyle(.plain)
            Text(L("Inclut Sparkle, sous sa propre licence."))
                .font(z.font(10))
                .foregroundStyle(.tertiary)
                .padding(.top, z(4))
            Button("OK") { dismiss() }
                .keyboardShortcut(.defaultAction)
                .font(z.font(13))
                .padding(.top, z(4))
        }
        .padding(z(26))
        .frame(width: z(380))
    }
}
