import Foundation

/// One ATA attribute as the drive reports it.
struct RawATA {
    let id: Int
    let flags: Int
    let value: Int
    let worst: Int
    let threshold: Int
    let raw: UInt64
}

/// The NVMe SMART / Health Information log.
struct NVMeLog {
    var critical = 0
    var temperature = 0
    var spare = 100
    var spareThreshold = 10
    var used = 0
    var unitsRead: UInt64 = 0
    var unitsWritten: UInt64 = 0
    var hostReads: UInt64 = 0
    var hostWrites: UInt64 = 0
    var busyMinutes: UInt64 = 0
    var powerCycles: UInt64 = 0
    var powerOnHours: UInt64 = 0
    var unsafeShutdowns: UInt64 = 0
    var mediaErrors: UInt64 = 0
    var errorEntries: UInt64 = 0
    var warningTempMinutes: UInt64 = 0
    var criticalTempMinutes: UInt64 = 0
}

enum HealthRules {
    static let hddWarmLimit = 50
    static let ssdWarmLimit = 70

    /// A raw value above zero on one of these is a sign of physical trouble.
    static let watched: Set<Int> = [5, 10, 184, 187, 196, 197, 198]
    /// Attributes whose normalized value measures what is left before failure.
    static let lifeCritical: Set<Int> = [5, 10, 196, 197, 198, 169, 173, 177, 202, 231, 233]
    /// SSD wear indicators, most trustworthy first.
    static let wearIDs = [231, 233, 177, 173, 202, 169]

    static let ataNames: [Int: String] = [
        1: "Taux d'erreurs de lecture",
        2: "Performance de débit",
        3: "Temps de mise en rotation",
        4: "Démarrages et arrêts",
        5: "Secteurs réalloués",
        7: "Taux d'erreurs de positionnement",
        8: "Performance de positionnement",
        9: "Heures de fonctionnement",
        10: "Relances de mise en rotation",
        11: "Relances de calibrage",
        12: "Cycles d'alimentation",
        18: "Santé des têtes",
        22: "Niveau d'hélium",
        169: "Durée de vie restante",
        170: "Blocs de réserve disponibles",
        171: "Échecs de programmation",
        172: "Échecs d'effacement",
        173: "Usure moyenne des blocs",
        174: "Coupures d'alimentation inattendues",
        175: "Échecs de programmation (puce)",
        176: "Échecs d'effacement (puce)",
        177: "Niveau d'usure",
        179: "Blocs de réserve utilisés",
        180: "Blocs de réserve inutilisés",
        181: "Échecs de programmation (total)",
        182: "Échecs d'effacement (total)",
        183: "Blocs défectueux à l'exécution",
        184: "Erreurs de bout en bout",
        187: "Erreurs non corrigibles signalées",
        188: "Délais de commande dépassés",
        189: "Écritures à hauteur de vol excessive",
        190: "Température du flux d'air",
        191: "Chocs détectés",
        192: "Rétractations d'urgence des têtes",
        193: "Cycles de chargement des têtes",
        194: "Température",
        195: "Erreurs corrigées par ECC",
        196: "Événements de réallocation",
        197: "Secteurs en attente de réallocation",
        198: "Secteurs non corrigibles",
        199: "Erreurs CRC d'interface",
        200: "Taux d'erreurs d'écriture",
        201: "Erreurs de lecture logicielles",
        202: "Durée de vie utilisée",
        206: "Hauteur de vol",
        220: "Décalage du disque",
        222: "Heures en charge",
        223: "Relances de chargement",
        225: "Cycles de chargement",
        226: "Temps de chargement",
        231: "Durée de vie restante du SSD",
        232: "Réserve d'endurance restante",
        233: "Indicateur d'usure du support",
        235: "Récupérations après coupure",
        240: "Heures de vol des têtes",
        241: "Total écrit",
        242: "Total lu",
        254: "Protection contre les chutes",
    ]

    static func ataName(_ id: Int) -> String {
        if let key = ataNames[id] { return L(key) }
        return L("Attribut constructeur %d", id)
    }

    // MARK: ATA

    static func apply(ata attrs: [RawATA], verdictFailing: Bool?, to d: inout Drive) {
        var worst: Health = .good
        var issues: [String] = []
        var rows: [SmartAttribute] = []
        var score = 100

        for a in attrs {
            let low32 = a.raw & 0xFFFF_FFFF
            var status: Health = .good
            var text = Fmt.number(a.raw)

            switch a.id {
            case 9:
                d.powerOnHours = low32
                text = Fmt.hours(low32)
            case 12:
                d.powerCycles = low32
            case 190, 194:
                let t = Int(a.raw & 0xFF)
                text = Fmt.temperature(t)
                if a.id == 194 || d.temperature == nil { d.temperature = t }
            case 240:
                text = Fmt.hours(low32)
            case 241:
                d.bytesWritten = a.raw &* 512
                text = Fmt.bytes(a.raw &* 512)
            case 242:
                d.bytesRead = a.raw &* 512
                text = Fmt.bytes(a.raw &* 512)
            case 188:
                text = Fmt.number(a.raw & 0xFFFF)
            default:
                break
            }

            if a.threshold > 0 && a.value <= a.threshold {
                // Bit 0 of the flags marks a "pre-failure" attribute.
                status = (a.flags & 1) == 1 ? .failing : .warning
                issues.append(L("%@ : seuil du constructeur atteint (%d ≤ %d)", ataName(a.id), a.value, a.threshold))
            } else if watched.contains(a.id) && low32 > 0 {
                status = .warning
                issues.append(L("%@ : %@", ataName(a.id), Fmt.number(low32)))
            }

            if lifeCritical.contains(a.id) && a.threshold > 0 {
                let top = a.value <= 100 ? 100 : (a.value <= 200 ? 200 : 253)
                let margin = max(0, min(100, (a.value - a.threshold) * 100 / max(1, top - a.threshold)))
                score = min(score, margin)
            }
            if watched.contains(a.id) && low32 > 0 {
                score -= 10 + min(30, Int(log2(Double(low32)) * 5))
                d.counters["\(a.id)"] = low32
            } else if watched.contains(a.id) || a.id == 199 {
                d.counters["\(a.id)"] = low32
            }

            worst = max(worst, status)
            rows.append(SmartAttribute(id: a.id, name: ataName(a.id), value: a.value, worst: a.worst,
                                       threshold: a.threshold, raw: a.raw, rawText: text, status: status))
        }

        if d.solidState {
            for id in wearIDs {
                if let a = attrs.first(where: { $0.id == id }), a.value <= 100 {
                    d.lifeLeft = a.value
                    break
                }
            }
        }

        if let t = d.temperature, t >= (d.solidState ? ssdWarmLimit : hddWarmLimit) {
            worst = max(worst, .warning)
            issues.append(L("Température élevée : %@", Fmt.temperature(t)))
        }
        if verdictFailing == true {
            worst = .failing
            score = 0
            issues.insert(L("Le disque annonce lui-même une panne imminente (verdict SMART)."), at: 0)
        }
        if worst == .failing { score = min(score, 20) }

        d.attributes = rows
        d.issues = issues
        d.health = worst
        d.score = max(0, min(100, score))
    }

    // MARK: NVMe

    static func apply(nvme log: NVMeLog, to d: inout Drive) {
        var worst: Health = .good
        var issues: [String] = []
        var rows: [SmartAttribute] = []
        var n = 0

        func row(_ name: String, _ raw: UInt64, _ text: String, _ status: Health = .good) {
            n += 1
            rows.append(SmartAttribute(id: n, name: L(name), value: nil, worst: nil, threshold: nil,
                                       raw: raw, rawText: text, status: status))
            worst = max(worst, status)
        }

        let c = log.critical
        var criticalStatus: Health = .good
        if c & 0x01 != 0 { issues.append(L("La réserve de blocs est passée sous le seuil.")); criticalStatus = .failing }
        if c & 0x02 != 0 { issues.append(L("La température est sortie des limites du constructeur.")); criticalStatus = max(criticalStatus, .warning) }
        if c & 0x04 != 0 { issues.append(L("La fiabilité du disque est dégradée.")); criticalStatus = .failing }
        if c & 0x08 != 0 { issues.append(L("Le disque est passé en lecture seule.")); criticalStatus = .failing }
        if c & 0x10 != 0 { issues.append(L("La sauvegarde de la mémoire volatile a échoué.")); criticalStatus = .failing }
        row("Alertes critiques", UInt64(c), c == 0 ? L("Aucune") : String(format: "0x%02X", c), criticalStatus)

        let warm = log.temperature >= ssdWarmLimit
        if warm && c & 0x02 == 0 { issues.append(L("Température élevée : %@", Fmt.temperature(log.temperature))) }
        row("Température", UInt64(max(0, log.temperature)), Fmt.temperature(log.temperature), warm ? .warning : .good)

        var spareStatus: Health = .good
        if log.spare <= log.spareThreshold {
            spareStatus = .failing
            if c & 0x01 == 0 { issues.append(L("La réserve de blocs est passée sous le seuil.")) }
        }
        row("Réserve disponible", UInt64(log.spare), "\(log.spare) %", spareStatus)
        row("Seuil de la réserve", UInt64(log.spareThreshold), "\(log.spareThreshold) %")

        var usedStatus: Health = .good
        if log.used >= 90 {
            usedStatus = .warning
            issues.append(L("Durée de vie utilisée : %d %%", log.used))
        }
        row("Durée de vie utilisée", UInt64(log.used), "\(log.used) %", usedStatus)

        let read = log.unitsRead &* 512_000
        let written = log.unitsWritten &* 512_000
        row("Total lu", log.unitsRead, Fmt.bytes(read))
        row("Total écrit", log.unitsWritten, Fmt.bytes(written))
        row("Commandes de lecture", log.hostReads, Fmt.number(log.hostReads))
        row("Commandes d'écriture", log.hostWrites, Fmt.number(log.hostWrites))
        row("Temps d'activité du contrôleur", log.busyMinutes, L("%@ min", Fmt.number(log.busyMinutes)))
        row("Cycles d'alimentation", log.powerCycles, Fmt.number(log.powerCycles))
        row("Heures de fonctionnement", log.powerOnHours, Fmt.hours(log.powerOnHours))
        row("Arrêts non propres", log.unsafeShutdowns, Fmt.number(log.unsafeShutdowns))

        var mediaStatus: Health = .good
        if log.mediaErrors > 0 {
            mediaStatus = .warning
            issues.append(L("Erreurs d'intégrité des données : %@", Fmt.number(log.mediaErrors)))
        }
        row("Erreurs d'intégrité des données", log.mediaErrors, Fmt.number(log.mediaErrors), mediaStatus)
        row("Entrées du journal d'erreurs", log.errorEntries, Fmt.number(log.errorEntries))
        row("Temps au-dessus de la température d'alerte", log.warningTempMinutes, L("%@ min", Fmt.number(log.warningTempMinutes)))
        row("Temps au-dessus de la température critique", log.criticalTempMinutes, L("%@ min", Fmt.number(log.criticalTempMinutes)))

        d.temperature = log.temperature
        d.powerOnHours = log.powerOnHours
        d.powerCycles = log.powerCycles
        d.bytesRead = read
        d.bytesWritten = written
        d.lifeLeft = max(0, 100 - log.used)
        d.counters = ["media": log.mediaErrors, "critical": UInt64(c)]

        var score = min(max(0, 100 - log.used), log.spare)
        if log.mediaErrors > 0 { score -= 10 + min(30, Int(log2(Double(log.mediaErrors)) * 5)) }
        if worst == .failing { score = min(score, 20) }

        d.attributes = rows
        d.issues = issues
        d.health = worst
        d.score = max(0, min(100, score))
    }

    /// Name shown in the journal for a followed counter.
    static func counterName(_ key: String) -> String {
        switch key {
        case "media": return L("Erreurs d'intégrité des données")
        case "critical": return L("Alertes critiques")
        default: return ataName(Int(key) ?? 0)
        }
    }
}
