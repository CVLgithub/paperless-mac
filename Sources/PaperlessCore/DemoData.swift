import Foundation

/// Completely fictional German demo dataset so the UI can be explored, benchmarked,
/// and screenshotted in CI without connecting to any real Paperless server.
public struct DemoDataset {
    public let tags: [Tag]
    public let correspondents: [Correspondent]
    public let documentTypes: [DocumentType]
    public let savedViews: [SavedView]
    public let documents: [PaperlessDocument]
    public let inboxTagID: Int

    public static func make(referenceDate: Date = Date()) -> DemoDataset {
        let cal = Calendar.current
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        func daysAgo(_ days: Int) -> (date: String, added: String) {
            let d = cal.date(byAdding: .day, value: -days, to: referenceDate) ?? referenceDate
            return (fmt.string(from: d), iso.string(from: d))
        }

        let inboxTagID = 1
        let tags: [Tag] = [
            Tag(id: 1, name: "Posteingang", color: "#0671e3", isInboxTag: true, documentCount: 3),
            Tag(id: 2, name: "Steuer 2026", color: "#d9480f", isInboxTag: false, documentCount: 4),
            Tag(id: 3, name: "Wohnung", color: "#1b7f4b", isInboxTag: false, documentCount: 4),
            Tag(id: 4, name: "Wichtig", color: "#c92a2a", isInboxTag: false, documentCount: 3),
            Tag(id: 5, name: "Versicherung", color: "#7048e8", isInboxTag: false, documentCount: 2),
            Tag(id: 6, name: "Gesundheit", color: "#0b7285", isInboxTag: false, documentCount: 2)
        ]

        let correspondents: [Correspondent] = [
            Correspondent(id: 1, name: "Stadtwerke Musterstadt", documentCount: 3),
            Correspondent(id: 2, name: "Hausverwaltung Lindenhof", documentCount: 2),
            Correspondent(id: 3, name: "Nordstern Versicherung", documentCount: 2),
            Correspondent(id: 4, name: "Finanzamt Mitte", documentCount: 2),
            Correspondent(id: 5, name: "Praxis Dr. Bergmann", documentCount: 2),
            Correspondent(id: 6, name: "Elektro Kästner GmbH", documentCount: 1)
        ]

        let documentTypes: [DocumentType] = [
            DocumentType(id: 1, name: "Rechnung", documentCount: 4),
            DocumentType(id: 2, name: "Bescheid", documentCount: 3),
            DocumentType(id: 3, name: "Vertrag", documentCount: 3),
            DocumentType(id: 4, name: "Arztbrief", documentCount: 2)
        ]

        let savedViews: [SavedView] = [
            SavedView(
                id: 101,
                name: "Steuerbelege 2026",
                icon: "receipt",
                showOnDashboard: true,
                showInSidebar: true,
                sortField: "created",
                sortReverse: true,
                filterRules: [FilterRule(ruleType: FilterRuleID.hasTagsAll, value: "2")]
            ),
            SavedView(
                id: 102,
                name: "Verträge & Policen",
                icon: "file-text",
                showOnDashboard: false,
                showInSidebar: true,
                sortField: "created",
                sortReverse: true,
                filterRules: [FilterRule(ruleType: FilterRuleID.documentType, value: "3")]
            ),
            SavedView(
                id: 103,
                name: "Wichtige Dokumente",
                icon: "star",
                showOnDashboard: false,
                showInSidebar: true,
                sortField: "created",
                sortReverse: true,
                filterRules: [FilterRule(ruleType: FilterRuleID.hasTagsAll, value: "4")]
            )
        ]

        let d0 = daysAgo(0)
        let d1 = daysAgo(1)
        let d2 = daysAgo(2)
        let d4 = daysAgo(4)
        let d12 = daysAgo(12)
        let d21 = daysAgo(21)
        let d35 = daysAgo(35)
        let d48 = daysAgo(48)
        let d64 = daysAgo(64)
        let d90 = daysAgo(90)
        let d120 = daysAgo(120)

        let documents: [PaperlessDocument] = [
            PaperlessDocument(
                id: 1001,
                correspondent: 1,
                documentType: 1,
                title: "Jahresabrechnung Strom & Gas 2026",
                content: "Kundennummer 482019 · Abrechnungszeitraum 01.01.2026 – 31.12.2026 · Guthaben 142,80 EUR · Zählerstand 14.892 kWh.",
                tags: [1, 2, 3],
                created: d0.date,
                added: d0.added,
                mimeType: "application/pdf",
                originalFileName: "Stadtwerke_Jahresabrechnung_2026.pdf",
                archivedFileName: "2026-12-22_Stadtwerke_Jahresabrechnung.pdf",
                archiveSerialNumber: 412,
                pageCount: 3,
                notes: [
                    DocumentNote(id: 1, created: d0.added, note: "Guthaben wird automatisch mit dem Abschlag im Januar verrechnet.")
                ]
            ),
            PaperlessDocument(
                id: 1002,
                correspondent: 6,
                documentType: 1,
                title: "Handwerkerrechnung Herdanschluss",
                content: "Leistungsdatum: diese Woche. Arbeitszeit 1,5 Std. inkl. Anfahrt und Material. Steuerlich absetzbare Handwerkerleistung nach § 35a EStG.",
                tags: [1, 2, 3],
                created: d0.date,
                added: d0.added,
                mimeType: "application/pdf",
                originalFileName: "Elektro_Kaestner_Rechnung_8841.pdf",
                archiveSerialNumber: 413,
                pageCount: 2
            ),
            PaperlessDocument(
                id: 1003,
                correspondent: 5,
                documentType: 4,
                title: "Befundbericht Vorsorgeuntersuchung",
                content: "Allgemeinzustand unauffällig. Blutwerte im Normbereich. Kontrolltermin in 12 Monaten empfohlen.",
                tags: [1, 6],
                created: d1.date,
                added: d1.added,
                mimeType: "application/pdf",
                originalFileName: "Befund_Dr_Bergmann.pdf",
                archiveSerialNumber: 411,
                pageCount: 2
            ),
            PaperlessDocument(
                id: 1004,
                correspondent: 2,
                documentType: 2,
                title: "Nebenkostenabrechnung Lindenstraße 14",
                content: "Abrechnungsjahr 2025. Heizkosten, Wasser, Müllabfuhr und Hausreinigung. Nachzahlung 38,50 EUR fällig bis Monatsende.",
                tags: [2, 3, 4],
                created: d2.date,
                added: d2.added,
                mimeType: "application/pdf",
                originalFileName: "Nebenkostenabrechnung_Lindenhof.pdf",
                archiveSerialNumber: 410,
                pageCount: 4
            ),
            PaperlessDocument(
                id: 1005,
                correspondent: 3,
                documentType: 3,
                title: "Hausratversicherung Nachtrag Police 774-B",
                content: "Versicherungssumme 65.000 EUR inkl. Fahrradklausel und Elementarschutz. Jahresbeitrag 118,40 EUR.",
                tags: [3, 5],
                created: d4.date,
                added: d4.added,
                mimeType: "application/pdf",
                originalFileName: "Nordstern_Hausrat_Nachtrag.pdf",
                archiveSerialNumber: 409,
                pageCount: 5
            ),
            PaperlessDocument(
                id: 1006,
                correspondent: 4,
                documentType: 2,
                title: "Einkommensteuerbescheid 2025",
                content: "Festgesetzte Einkommensteuer · Erstattungsbetrag 614,20 EUR · Überweisung auf das bekannte Konto.",
                tags: [2, 4],
                created: d12.date,
                added: d12.added,
                mimeType: "application/pdf",
                originalFileName: "Finanzamt_ESt_Bescheid_2025.pdf",
                archiveSerialNumber: 404,
                pageCount: 6
            ),
            PaperlessDocument(
                id: 1007,
                correspondent: 3,
                documentType: 3,
                title: "Privathaftpflicht Bedingungen & Police",
                content: "Deckungssumme 50 Mio. EUR pauschal für Personen-, Sach- und Vermögensschäden.",
                tags: [5, 4],
                created: d21.date,
                added: d21.added,
                mimeType: "application/pdf",
                originalFileName: "Nordstern_Haftpflicht_Police.pdf",
                archiveSerialNumber: 398,
                pageCount: 8
            ),
            PaperlessDocument(
                id: 1008,
                correspondent: 1,
                documentType: 1,
                title: "Abschlagsplan Fernwärme Q4",
                content: "Monatlicher Abschlag 74,00 EUR zum 01. eines jeden Monats per SEPA-Lastschrift.",
                tags: [3],
                created: d35.date,
                added: d35.added,
                mimeType: "application/pdf",
                originalFileName: "Stadtwerke_Abschlag_Q4.pdf",
                archiveSerialNumber: 391,
                pageCount: 1
            ),
            PaperlessDocument(
                id: 1009,
                correspondent: 5,
                documentType: 4,
                title: "Impfbescheinigung Auffrischung",
                content: "Dokumentation der durchgeführten Schutzimpfung inkl. Chargennummer.",
                tags: [6],
                created: d48.date,
                added: d48.added,
                mimeType: "application/pdf",
                originalFileName: "Impfbescheinigung_Bergmann.pdf",
                archiveSerialNumber: 387,
                pageCount: 1
            ),
            PaperlessDocument(
                id: 1010,
                correspondent: 2,
                documentType: 3,
                title: "Mietvertrag Wohnung 3. OG links",
                content: "Wohnraummietvertrag ab 01.05.2022, Wohnfläche 64 qm, Kaltmiete zzgl. Betriebskostenvorauszahlung.",
                tags: [3, 4],
                created: d64.date,
                added: d64.added,
                mimeType: "application/pdf",
                originalFileName: "Mietvertrag_Lindenhof.pdf",
                archiveSerialNumber: 372,
                pageCount: 11
            ),
            PaperlessDocument(
                id: 1011,
                correspondent: 4,
                documentType: 2,
                title: "Bescheid über Grundsteuer-Messbetrag",
                content: "Mitteilung zur Information nach Hauptfeststellung.",
                tags: [2],
                created: d90.date,
                added: d90.added,
                mimeType: "application/pdf",
                originalFileName: "Grundsteuer_Messbetrag.pdf",
                archiveSerialNumber: 365,
                pageCount: 2
            ),
            PaperlessDocument(
                id: 1012,
                correspondent: 1,
                documentType: 1,
                title: "Zählerwechsel Protokoll Stromzähler",
                content: "Austausch des Drehstromzählers gegen moderne Messeinrichtung. Ausbaustand dokumentiert.",
                tags: [3],
                created: d120.date,
                added: d120.added,
                mimeType: "application/pdf",
                originalFileName: "Zaehlerwechsel_Protokoll.pdf",
                archiveSerialNumber: 351,
                pageCount: 1
            )
        ]

        return DemoDataset(
            tags: tags,
            correspondents: correspondents,
            documentTypes: documentTypes,
            savedViews: savedViews,
            documents: documents,
            inboxTagID: inboxTagID
        )
    }

    /// Evaluates search text, saved view filter rules, and quick filters locally against the fictional demo dataset.
    public func filterDocuments(
        searchText: String,
        inboxOnly: Bool,
        savedView: SavedView?,
        selectedTagIDs: Set<Int>,
        selectedCorrespondentIDs: Set<Int>,
        excludedCorrespondentIDs: Set<Int>,
        selectedDocumentTypeIDs: Set<Int>,
        excludedDocumentTypeIDs: Set<Int>,
        sortField: String,
        sortReverse: Bool
    ) -> [PaperlessDocument] {
        var result = documents

        if inboxOnly {
            result = result.filter { ($0.tags ?? []).contains(inboxTagID) }
        }

        if let view = savedView {
            for rule in view.filterRules {
                switch rule.ruleType {
                case FilterRuleID.hasTagsAll:
                    if let val = rule.value, let id = Int(val) {
                        result = result.filter { ($0.tags ?? []).contains(id) }
                    }
                case FilterRuleID.documentType:
                    if let val = rule.value, let id = Int(val) {
                        result = result.filter { $0.documentType == id }
                    }
                case FilterRuleID.correspondent:
                    if let val = rule.value, let id = Int(val) {
                        result = result.filter { $0.correspondent == id }
                    }
                case FilterRuleID.isInInbox:
                    if rule.value == "true" || rule.value == "1" {
                        result = result.filter { ($0.tags ?? []).contains(inboxTagID) }
                    }
                default:
                    break
                }
            }
        }

        if !selectedTagIDs.isEmpty {
            result = result.filter { doc in
                let docTags = Set(doc.tags ?? [])
                return selectedTagIDs.isSubset(of: docTags)
            }
        }

        if !selectedCorrespondentIDs.isEmpty {
            result = result.filter { doc in
                guard let cid = doc.correspondent else { return false }
                return selectedCorrespondentIDs.contains(cid)
            }
        }

        if !excludedCorrespondentIDs.isEmpty {
            result = result.filter { doc in
                guard let cid = doc.correspondent else { return true }
                return !excludedCorrespondentIDs.contains(cid)
            }
        }

        if !selectedDocumentTypeIDs.isEmpty {
            result = result.filter { doc in
                guard let dtid = doc.documentType else { return false }
                return selectedDocumentTypeIDs.contains(dtid)
            }
        }

        if !excludedDocumentTypeIDs.isEmpty {
            result = result.filter { doc in
                guard let dtid = doc.documentType else { return true }
                return !excludedDocumentTypeIDs.contains(dtid)
            }
        }

        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !trimmed.isEmpty {
            let corrByID = Dictionary(uniqueKeysWithValues: correspondents.map { ($0.id, $0.name.lowercased()) })
            let typeByID = Dictionary(uniqueKeysWithValues: documentTypes.map { ($0.id, $0.name.lowercased()) })
            let tagByID = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0.name.lowercased()) })

            result = result.filter { doc in
                if doc.displayTitle.lowercased().contains(trimmed) { return true }
                if (doc.content ?? "").lowercased().contains(trimmed) { return true }
                if let cid = doc.correspondent, (corrByID[cid] ?? "").contains(trimmed) { return true }
                if let tid = doc.documentType, (typeByID[tid] ?? "").contains(trimmed) { return true }
                if (doc.tags ?? []).contains(where: { (tagByID[$0] ?? "").contains(trimmed) }) { return true }
                return false
            }
        }

        result.sort { lhs, rhs in
            let ascending: Bool
            switch sortField {
            case "title":
                ascending = lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            case "added":
                let l = DateFormatting.parsePaperlessDate(lhs.added) ?? .distantPast
                let r = DateFormatting.parsePaperlessDate(rhs.added) ?? .distantPast
                ascending = l < r
            default:
                let l = DateFormatting.parsePaperlessDate(lhs.effectiveCreatedDateString) ?? .distantPast
                let r = DateFormatting.parsePaperlessDate(rhs.effectiveCreatedDateString) ?? .distantPast
                ascending = l < r
            }
            return sortReverse ? !ascending : ascending
        }

        return result
    }
}
