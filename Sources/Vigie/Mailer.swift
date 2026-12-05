import Foundation
import Security

/// E-mail alerts, sent through the SMTP server given in the settings.
///
/// The message goes out with the `curl` that ships with macOS, which speaks
/// SMTP over TLS: no mail library to embed. The password lives in the
/// keychain and reaches curl on its standard input, never on its command line.
enum Mailer {
    static let service = "app.vigie.Vigie.smtp"

    static var enabled: Bool { !Prefs.demo && Prefs.flag("mailAlerts", default: false) }

    private static func text(_ key: String) -> String {
        (UserDefaults.standard.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Password (keychain)

    static var password: String {
        get {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                        kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
        set {
            let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
            SecItemDelete(base as CFDictionary)
            guard !newValue.isEmpty else { return }
            var add = base
            add[kSecAttrAccount as String] = "smtp"
            add[kSecValueData as String] = Data(newValue.utf8)
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    // MARK: Sending

    /// One e-mail for all the alerts of a reading.
    static func send(alerts: [JournalEvent]) {
        guard enabled, !alerts.isEmpty else { return }
        let mac = Host.current().localizedName ?? "Mac"
        let subject = alerts.count == 1
            ? L("Vigie — %@ : %@", alerts[0].model, alerts[0].text)
            : L("Vigie — %d alertes sur %@", alerts.count, mac)
        var lines = alerts.map { "• \($0.model) — \($0.text)" }
        lines.append("")
        lines.append(L("Relevé du %@ sur %@.", Date().formatted(date: .long, time: .shortened), mac))
        lines.append(L("Envoyé par Vigie."))
        send(subject: subject, body: lines.joined(separator: "\n")) { _ in }
    }

    /// Sends a message; `done` receives nil on success, else what went wrong.
    static func send(subject: String, body: String, done: @escaping (String?) -> Void) {
        let host = text("mailHost"), from = text("mailFrom"), user = text("mailUser")
        let recipients = text("mailTo").split(whereSeparator: { ",; ".contains($0) }).map(String.init)
        let security = UserDefaults.standard.string(forKey: "mailSecurity") ?? "ssl"
        var port = UserDefaults.standard.integer(forKey: "mailPort")
        if port <= 0 { port = security == "ssl" ? 465 : security == "starttls" ? 587 : 25 }
        guard !host.isEmpty, !from.isEmpty, !recipients.isEmpty else {
            done(L("Serveur, expéditeur et destinataire sont nécessaires."))
            return
        }
        let secret = password

        DispatchQueue.global(qos: .utility).async {
            // No line break may slip into a header.
            func clean(_ s: String) -> String { s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ") }
            func quoted(_ s: String) -> String {
                "\"" + clean(s).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
            }
            let stamp = DateFormatter()
            stamp.locale = Locale(identifier: "en_US_POSIX")
            stamp.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
            let domain = from.split(separator: "@").last.map(String.init) ?? "localhost"
            let message = [
                "From: Vigie <\(clean(from))>",
                "To: \(recipients.map(clean).joined(separator: ", "))",
                "Subject: =?UTF-8?B?\(Data(clean(subject).utf8).base64EncodedString())?=",
                "Date: \(stamp.string(from: Date()))",
                "Message-ID: <\(UUID().uuidString)@\(clean(domain))>",
                "MIME-Version: 1.0",
                "Content-Type: text/plain; charset=utf-8",
                "Content-Transfer-Encoding: 8bit",
                "",
            ].joined(separator: "\r\n") + "\r\n" + body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n") + "\r\n"

            let file = FileManager.default.temporaryDirectory.appendingPathComponent("vigie-\(UUID().uuidString).eml")
            guard FileManager.default.createFile(atPath: file.path, contents: Data(message.utf8), attributes: [.posixPermissions: 0o600]) else {
                DispatchQueue.main.async { done(L("Impossible de préparer le message.")) }
                return
            }
            defer { try? FileManager.default.removeItem(at: file) }

            var config = [
                "url = " + quoted((security == "ssl" ? "smtps://" : "smtp://") + host + ":\(port)/" + domain),
                "mail-from = " + quoted("<" + from + ">"),
                "upload-file = " + quoted(file.path),
                "max-time = 40",
                "silent",
                "show-error",
            ]
            for r in recipients { config.append("mail-rcpt = " + quoted("<" + r + ">")) }
            if security != "none" { config.append("ssl-reqd") }
            if !user.isEmpty { config.append("user = " + quoted(user + ":" + secret)) }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            process.arguments = ["--disable", "--config", "-"]
            let input = Pipe(), errors = Pipe()
            process.standardInput = input
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            do { try process.run() } catch {
                DispatchQueue.main.async { done(error.localizedDescription) }
                return
            }
            input.fileHandleForWriting.write(Data((config.joined(separator: "\n") + "\n").utf8))
            try? input.fileHandleForWriting.close()
            let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            process.waitUntilExit()
            let failure = process.terminationStatus == 0 ? nil : (said.isEmpty ? "curl \(process.terminationStatus)" : said)
            DispatchQueue.main.async { done(failure) }
        }
    }
}
