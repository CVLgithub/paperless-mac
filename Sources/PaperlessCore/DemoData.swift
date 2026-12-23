import Foundation

/// Completely fictional German demo dataset so the UI can be explored, benchmarked,
/// and screenshotted without connecting to any real Paperless server.
public struct DemoDataset {
    public let tags: [Tag]
    public let correspondents: [Correspondent]
    public let documentTypes: [DocumentType]
    public let storagePaths: [StoragePath]
    public let customFields: [CustomField]
    public let savedViews: [SavedView]
    public let documents: [PaperlessDocument]
    public let trashedDocuments: [PaperlessDocument]
    public let tasks: [PaperlessTask]
    public let shareLinks: [ShareLink]
    public let historyByDocId: [Int: [AuditLogEntry]]
    public let inboxTagID: Int

    public init(
        tags: [Tag],
        correspondents: [Correspondent],
        documentTypes: [DocumentType],
        savedViews: [SavedView],
        documents: [PaperlessDocument],
        inboxTagID: Int,
        storagePaths: [StoragePath] = [],
        customFields: [CustomField] = [],
        trashedDocuments: [PaperlessDocument] = [],
        tasks: [PaperlessTask] = [],
        shareLinks: [ShareLink] = [],
        historyByDocId: [Int: [AuditLogEntry]] = [:]
    ) {
        self.tags = tags
        self.correspondents = correspondents
        self.documentTypes = documentTypes
        self.storagePaths = storagePaths
        self.customFields = customFields
        self.savedViews = savedViews
        self.documents = documents
        self.trashedDocuments = trashedDocuments
        self.tasks = tasks
        self.shareLinks = shareLinks
        self.historyByDocId = historyByDocId
        self.inboxTagID = inboxTagID
    }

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

        func daysFromNow(_ days: Int) -> String {
            let d = cal.date(byAdding: .day, value: days, to: referenceDate) ?? referenceDate
            return iso.string(from: d)
        }

        let inboxTagID = 1
        let tags: [Tag] = [
            Tag(id: 1, name: "Posteingang", slug: "posteingang", color: "#0671e3", isInboxTag: true, documentCount: 3),
            Tag(id: 2, name: "Steuer 2026", slug: "steuer-2026", color: "#d9480f", isInboxTag: false, documentCount: 5),
            Tag(id: 3, name: "Wohnung", slug: "wohnung", color: "#1b7f4b", isInboxTag: false, documentCount: 6),
            Tag(id: 4, name: "Wichtig", slug: "wichtig", color: "#c92a2a", isInboxTag: false, documentCount: 4),
            Tag(id: 5, name: "Versicherung", slug: "versicherung", color: "#7048e8", isInboxTag: false, documentCount: 2),
            Tag(id: 6, name: "Gesundheit", slug: "gesundheit", color: "#0b7285", isInboxTag: false, documentCount: 2)
        ]

        let correspondents: [Correspondent] = [
            Correspondent(id: 1, name: "Stadtwerke Musterstadt", slug: "stadtwerke-musterstadt", documentCount: 3),
            Correspondent(id: 2, name: "Hausverwaltung Lindenhof", slug: "hausverwaltung-lindenhof", documentCount: 2),
            Correspondent(id: 3, name: "Nordstern Versicherung", slug: "nordstern-versicherung", documentCount: 2),
            Correspondent(id: 4, name: "Finanzamt Mitte", slug: "finanzamt-mitte", documentCount: 2),
            Correspondent(id: 5, name: "Praxis Dr. Bergmann", slug: "praxis-dr-bergmann", documentCount: 2),
            Correspondent(id: 6, name: "Elektro Kästner GmbH", slug: "elektro-kaestner-gmbh", documentCount: 1)
        ]

        let documentTypes: [DocumentType] = [
            DocumentType(id: 1, name: "Rechnung", slug: "rechnung", documentCount: 4),
            DocumentType(id: 2, name: "Bescheid", slug: "bescheid", documentCount: 3),
            DocumentType(id: 3, name: "Vertrag", slug: "vertrag", documentCount: 3),
            DocumentType(id: 4, name: "Arztbrief", slug: "arztbrief", documentCount: 2)
        ]

        let storagePaths: [StoragePath] = [
            StoragePath(
                id: 1,
                name: "Privat / Steuern",
                slug: "privat-steuern",
                path: "Steuern/{{ created_year }}/{{ title }}",
                documentCount: 4
            ),
            StoragePath(
                id: 2,
                name: "Wohnung / Nebenkosten",
                slug: "wohnung-nebenkosten",
                path: "Wohnung/{{ correspondent }}/{{ created_year }}-{{ title }}",
                documentCount: 4
            ),
            StoragePath(
                id: 3,
                name: "Verträge & Versicherungen",
                slug: "vertraege-versicherungen",
                path: "Vertraege/{{ document_type }}/{{ title }}",
                documentCount: 2
            ),
            StoragePath(
                id: 4,
                name: "Gesundheit",
                slug: "gesundheit",
                path: "Gesundheit/{{ created_year }}/{{ title }}",
                documentCount: 2
            )
        ]

        let customFields: [CustomField] = [
            CustomField(
                id: 1,
                name: "Betrag",
                dataType: .monetary,
                extraData: CustomFieldExtraData(defaultCurrency: "EUR"),
                documentCount: 4
            ),
            CustomField(
                id: 2,
                name: "Steuerrelevant",
                dataType: .boolean,
                documentCount: 5
            ),
            CustomField(
                id: 3,
                name: "Aktenzeichen",
                dataType: .string,
                documentCount: 3
            ),
            CustomField(
                id: 4,
                name: "Fälligkeitsdatum",
                dataType: .date,
                documentCount: 2
            ),
            CustomField(
                id: 5,
                name: "Bearbeitungsstatus",
                dataType: .select,
                extraData: CustomFieldExtraData(selectOptions: [
                    CustomFieldSelectOption(id: "offen", label: "Offen"),
                    CustomFieldSelectOption(id: "bezahlt", label: "Bezahlt"),
                    CustomFieldSelectOption(id: "geprueft", label: "Geprüft")
                ]),
                documentCount: 3
            )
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
                storagePath: 2,
                title: "Jahresabrechnung Strom & Gas 2026",
                content: "Kundennummer 482019 · Abrechnungszeitraum 01.01.2026 – 31.12.2026 · Guthaben 142,80 EUR · Zählerstand 14.892 kWh.",
                tags: [1, 2, 3],
                checksum: "demo-checksum-1001-v2",
                created: d0.date,
                modified: d0.added,
                added: d0.added,
                mimeType: "application/pdf",
                originalFileName: "Stadtwerke_Jahresabrechnung_2026.pdf",
                archivedFileName: "2026-12-22_Stadtwerke_Jahresabrechnung.pdf",
                archiveSerialNumber: 412,
                pageCount: 3,
                notes: [
                    DocumentNote(
                        id: 1,
                        created: d0.added,
                        note: "Guthaben wird automatisch mit dem Abschlag im Januar verrechnet.",
                        user: DocumentNoteUser(id: 1, username: "demo", firstName: "Max", lastName: "Muster")
                    )
                ],
                versions: [
                    DocumentVersionInfo(
                        id: 1001,
                        added: d1.added,
                        versionLabel: "Erstfassung",
                        checksum: "demo-checksum-1001-v1",
                        isRoot: true
                    ),
                    DocumentVersionInfo(
                        id: 2001,
                        added: d0.added,
                        versionLabel: "Korrekturfassung mit Zählerstand",
                        checksum: "demo-checksum-1001-v2",
                        isRoot: false
                    )
                ],
                customFields: [
                    CustomFieldInstance(field: 1, value: .string("EUR142.80"), document: 1001),
                    CustomFieldInstance(field: 2, value: .bool(true), document: 1001),
                    CustomFieldInstance(field: 5, value: .string("geprueft"), document: 1001)
                ],
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1002,
                correspondent: 6,
                documentType: 1,
                storagePath: 1,
                title: "Handwerkerrechnung Herdanschluss",
                content: "Leistungsdatum: diese Woche. Arbeitszeit 1,5 Std. inkl. Anfahrt und Material. Steuerlich absetzbare Handwerkerleistung nach § 35a EStG.",
                tags: [1, 2, 3],
                checksum: "demo-checksum-1002",
                created: d0.date,
                modified: d0.added,
                added: d0.added,
                mimeType: "application/pdf",
                originalFileName: "Elektro_Kaestner_Rechnung_8841.pdf",
                archiveSerialNumber: 413,
                pageCount: 2,
                customFields: [
                    CustomFieldInstance(field: 1, value: .string("EUR189.50"), document: 1002),
                    CustomFieldInstance(field: 2, value: .bool(true), document: 1002),
                    CustomFieldInstance(field: 4, value: .string(d0.date), document: 1002),
                    CustomFieldInstance(field: 5, value: .string("offen"), document: 1002)
                ],
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1003,
                correspondent: 5,
                documentType: 4,
                storagePath: 4,
                title: "Befundbericht Vorsorgeuntersuchung",
                content: "Allgemeinzustand unauffällig. Blutwerte im Normbereich. Kontrolltermin in 12 Monaten empfohlen.",
                tags: [1, 6],
                checksum: "demo-checksum-1003",
                created: d1.date,
                modified: d1.added,
                added: d1.added,
                mimeType: "application/pdf",
                originalFileName: "Befund_Dr_Bergmann.pdf",
                archiveSerialNumber: 411,
                pageCount: 2,
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1004,
                correspondent: 2,
                documentType: 2,
                storagePath: 2,
                title: "Nebenkostenabrechnung Lindenstraße 14",
                content: "Abrechnungsjahr 2025. Heizkosten, Wasser, Müllabfuhr und Hausreinigung. Nachzahlung 38,50 EUR fällig bis Monatsende.",
                tags: [2, 3, 4],
                checksum: "demo-checksum-1004",
                created: d2.date,
                modified: d2.added,
                added: d2.added,
                mimeType: "application/pdf",
                originalFileName: "Nebenkostenabrechnung_Lindenhof.pdf",
                archiveSerialNumber: 410,
                pageCount: 4,
                customFields: [
                    CustomFieldInstance(field: 1, value: .string("EUR38.50"), document: 1004),
                    CustomFieldInstance(field: 2, value: .bool(true), document: 1004),
                    CustomFieldInstance(field: 4, value: .string(d0.date), document: 1004),
                    CustomFieldInstance(field: 5, value: .string("bezahlt"), document: 1004)
                ],
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1005,
                correspondent: 3,
                documentType: 3,
                storagePath: 3,
                title: "Hausratversicherung Nachtrag Police 774-B",
                content: "Versicherungssumme 65.000 EUR inkl. Fahrradklausel und Elementarschutz. Jahresbeitrag 118,40 EUR.",
                tags: [3, 5],
                checksum: "demo-checksum-1005-v2",
                created: d4.date,
                modified: d4.added,
                added: d4.added,
                mimeType: "application/pdf",
                originalFileName: "Nordstern_Hausrat_Nachtrag.pdf",
                archiveSerialNumber: 409,
                pageCount: 5,
                versions: [
                    DocumentVersionInfo(
                        id: 1005,
                        added: d12.added,
                        versionLabel: "Ursprungspolice",
                        checksum: "demo-checksum-1005-v1",
                        isRoot: true
                    ),
                    DocumentVersionInfo(
                        id: 2005,
                        added: d4.added,
                        versionLabel: "Nachtrag Fahrradklausel",
                        checksum: "demo-checksum-1005-v2",
                        isRoot: false
                    )
                ],
                customFields: [
                    CustomFieldInstance(field: 1, value: .string("EUR118.40"), document: 1005),
                    CustomFieldInstance(field: 3, value: .string("POL-774-B"), document: 1005)
                ],
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1006,
                correspondent: 4,
                documentType: 2,
                storagePath: 1,
                title: "Einkommensteuerbescheid 2025",
                content: "Festgesetzte Einkommensteuer · Erstattungsbetrag 614,20 EUR · Überweisung auf das bekannte Konto.",
                tags: [2, 4],
                checksum: "demo-checksum-1006",
                created: d12.date,
                modified: d12.added,
                added: d12.added,
                mimeType: "application/pdf",
                originalFileName: "Finanzamt_ESt_Bescheid_2025.pdf",
                archiveSerialNumber: 404,
                pageCount: 6,
                customFields: [
                    CustomFieldInstance(field: 2, value: .bool(true), document: 1006),
                    CustomFieldInstance(field: 3, value: .string("ST-2025-8812"), document: 1006)
                ],
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1007,
                correspondent: 3,
                documentType: 3,
                storagePath: 3,
                title: "Privathaftpflicht Bedingungen & Police",
                content: "Deckungssumme 50 Mio. EUR pauschal für Personen-, Sach- und Vermögensschäden.",
                tags: [5, 4],
                checksum: "demo-checksum-1007",
                created: d21.date,
                modified: d21.added,
                added: d21.added,
                mimeType: "application/pdf",
                originalFileName: "Nordstern_Haftpflicht_Police.pdf",
                archiveSerialNumber: 398,
                pageCount: 8,
                customFields: [
                    CustomFieldInstance(field: 3, value: .string("PHV-99104"), document: 1007)
                ],
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1008,
                correspondent: 1,
                documentType: 1,
                storagePath: 2,
                title: "Abschlagsplan Fernwärme Q4",
                content: "Monatlicher Abschlag 74,00 EUR zum 01. eines jeden Monats per SEPA-Lastschrift.",
                tags: [3],
                checksum: "demo-checksum-1008",
                created: d35.date,
                modified: d35.added,
                added: d35.added,
                mimeType: "application/pdf",
                originalFileName: "Stadtwerke_Abschlag_Q4.pdf",
                archiveSerialNumber: 391,
                pageCount: 1,
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1009,
                correspondent: 5,
                documentType: 4,
                storagePath: 4,
                title: "Impfbescheinigung Auffrischung",
                content: "Dokumentation der durchgeführten Schutzimpfung inkl. Chargennummer.",
                tags: [6],
                checksum: "demo-checksum-1009",
                created: d48.date,
                modified: d48.added,
                added: d48.added,
                mimeType: "application/pdf",
                originalFileName: "Impfbescheinigung_Bergmann.pdf",
                archiveSerialNumber: 387,
                pageCount: 1,
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1010,
                correspondent: 2,
                documentType: 3,
                storagePath: 2,
                title: "Mietvertrag Wohnung 3. OG links",
                content: "Wohnraummietvertrag ab 01.05.2022, Wohnfläche 64 qm, Kaltmiete zzgl. Betriebskostenvorauszahlung.",
                tags: [3, 4],
                checksum: "demo-checksum-1010",
                created: d64.date,
                modified: d64.added,
                added: d64.added,
                mimeType: "application/pdf",
                originalFileName: "Mietvertrag_Lindenhof.pdf",
                archiveSerialNumber: 372,
                pageCount: 11,
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1011,
                correspondent: 4,
                documentType: 2,
                storagePath: 1,
                title: "Bescheid über Grundsteuer-Messbetrag",
                content: "Mitteilung zur Information nach Hauptfeststellung.",
                tags: [2],
                checksum: "demo-checksum-1011",
                created: d90.date,
                modified: d90.added,
                added: d90.added,
                mimeType: "application/pdf",
                originalFileName: "Grundsteuer_Messbetrag.pdf",
                archiveSerialNumber: 365,
                pageCount: 2,
                customFields: [
                    CustomFieldInstance(field: 2, value: .bool(true), document: 1011)
                ],
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1012,
                correspondent: 1,
                documentType: 1,
                storagePath: 1,
                title: "Zählerwechsel Protokoll Stromzähler",
                content: "Austausch des Drehstromzählers gegen moderne Messeinrichtung. Ausbaustand dokumentiert.",
                tags: [3],
                checksum: "demo-checksum-1012",
                created: d120.date,
                modified: d120.added,
                added: d120.added,
                mimeType: "application/pdf",
                originalFileName: "Zaehlerwechsel_Protokoll.pdf",
                archiveSerialNumber: 351,
                pageCount: 1,
                userCanChange: true,
                owner: 1
            )
        ]

        let trashedDocuments: [PaperlessDocument] = [
            PaperlessDocument(
                id: 1091,
                correspondent: 1,
                documentType: 1,
                title: "Werbebeilage Ökostrom-Tarif (Duplikat)",
                content: "Unverbindliches Tarifangebot für Bestandskunden.",
                tags: [],
                created: d21.date,
                added: d21.added,
                mimeType: "application/pdf",
                originalFileName: "Stadtwerke_Flyer.pdf",
                pageCount: 1,
                deletedAt: d2.added,
                userCanChange: true,
                owner: 1
            ),
            PaperlessDocument(
                id: 1092,
                correspondent: 6,
                documentType: 1,
                title: "Fehlscan Quittung (unleserlich)",
                content: "Scan abgebrochen.",
                tags: [],
                created: d12.date,
                added: d12.added,
                mimeType: "application/pdf",
                originalFileName: "Scan_0042.pdf",
                pageCount: 1,
                deletedAt: d1.added,
                userCanChange: true,
                owner: 1
            )
        ]

        let tasks: [PaperlessTask] = [
            PaperlessTask(
                id: 501,
                taskId: "demo-task-501",
                taskType: "consume_file",
                taskTypeDisplay: "Dokument importieren",
                triggerSource: "web_upload",
                status: .success,
                statusDisplay: "Erfolgreich",
                dateCreated: d0.added,
                dateStarted: d0.added,
                dateDone: d0.added,
                durationSeconds: 3.4,
                relatedDocumentIds: [1001],
                acknowledged: true,
                taskFileName: "Stadtwerke_Jahresabrechnung_2026.pdf",
                relatedDocument: "1001",
                result: "Dokument #1001 erfolgreich archiviert."
            ),
            PaperlessTask(
                id: 502,
                taskId: "demo-task-502",
                taskType: "train_classifier",
                taskTypeDisplay: "Klassifizierer trainieren",
                triggerSource: "scheduled",
                status: .started,
                statusDisplay: "Läuft",
                dateCreated: d0.added,
                dateStarted: d0.added,
                acknowledged: false,
                result: "Aktualisiere automatische Zuordnung…"
            ),
            PaperlessTask(
                id: 503,
                taskId: "demo-task-503",
                taskType: "consume_file",
                taskTypeDisplay: "Dokument importieren",
                triggerSource: "consume_folder",
                status: .failure,
                statusDisplay: "Fehlgeschlagen",
                dateCreated: d1.added,
                dateStarted: d1.added,
                dateDone: d1.added,
                durationSeconds: 1.1,
                acknowledged: false,
                taskFileName: "Defekte_Datei.pdf",
                result: "PDF ist passwortgeschützt und konnte nicht verarbeitet werden."
            )
        ]

        let shareLinks: [ShareLink] = [
            ShareLink(
                id: 701,
                created: d0.added,
                expiration: daysFromNow(7),
                slug: "demo-stadtwerke-2026",
                document: 1001,
                documentTitle: "Jahresabrechnung Strom & Gas 2026",
                fileVersion: .archive
            ),
            ShareLink(
                id: 702,
                created: d4.added,
                expiration: nil,
                slug: "demo-hausrat-774b",
                document: 1005,
                documentTitle: "Hausratversicherung Nachtrag Police 774-B",
                fileVersion: .original
            )
        ]

        let demoActor = AuditLogActor(id: 1, username: "demo")
        let historyByDocId: [Int: [AuditLogEntry]] = [
            1001: [
                AuditLogEntry(
                    id: 9001,
                    timestamp: d1.added,
                    action: "create",
                    changes: ["title": .array([.null, .string("Jahresabrechnung Strom & Gas 2026")])],
                    actor: demoActor
                ),
                AuditLogEntry(
                    id: 9002,
                    timestamp: d0.added,
                    action: "update",
                    changes: ["archive_serial_number": .array([.null, .int(412)])],
                    actor: demoActor
                )
            ],
            1004: [
                AuditLogEntry(
                    id: 9003,
                    timestamp: d2.added,
                    action: "create",
                    changes: ["title": .array([.null, .string("Nebenkostenabrechnung Lindenstraße 14")])],
                    actor: demoActor
                )
            ],
            1005: [
                AuditLogEntry(
                    id: 9004,
                    timestamp: d4.added,
                    action: "update",
                    changes: ["tags": .array([.array([.int(3)]), .array([.int(3), .int(5)])])],
                    actor: demoActor
                )
            ]
        ]

        return DemoDataset(
            tags: tags,
            correspondents: correspondents,
            documentTypes: documentTypes,
            savedViews: savedViews,
            documents: documents,
            inboxTagID: inboxTagID,
            storagePaths: storagePaths,
            customFields: customFields,
            trashedDocuments: trashedDocuments,
            tasks: tasks,
            shareLinks: shareLinks,
            historyByDocId: historyByDocId
        )
    }

    /// Evaluates search text, saved view filter rules, quick filters, and optional `AdvancedFilterState`
    /// locally against the fictional demo dataset.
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
        sortReverse: Bool,
        advancedFilter: AdvancedFilterState? = nil
    ) -> [PaperlessDocument] {
        var result = documents

        if inboxOnly {
            result = result.filter { ($0.tags ?? []).contains(inboxTagID) }
        }

        if let view = savedView {
            result = applyFilterRules(view.filterRules, to: result)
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

        if let advanced = advancedFilter, !advanced.isEmpty {
            result = applyAdvancedFilter(advanced, to: result)
        }

        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !trimmed.isEmpty {
            let corrByID = Dictionary(uniqueKeysWithValues: correspondents.map { ($0.id, $0.name.lowercased()) })
            let typeByID = Dictionary(uniqueKeysWithValues: documentTypes.map { ($0.id, $0.name.lowercased()) })
            let tagByID = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0.name.lowercased()) })
            let pathByID = Dictionary(uniqueKeysWithValues: storagePaths.map { ($0.id, $0.name.lowercased()) })

            let needle = Array(trimmed.utf8)
            let kind = advancedFilter?.searchKind ?? .titleContent
            result = result.filter { doc in
                if kind == .mimeType { return (doc.mimeType ?? "").lowercased().contains(trimmed) }
                if doc.displayTitle.lowercased().containsBytes(needle) { return true }
                if kind == .title { return false }
                if (doc.content ?? "").lowercased().containsBytes(needle) { return true }
                if let cid = doc.correspondent, (corrByID[cid] ?? "").contains(trimmed) { return true }
                if let tid = doc.documentType, (typeByID[tid] ?? "").contains(trimmed) { return true }
                if let spid = doc.storagePath, (pathByID[spid] ?? "").contains(trimmed) { return true }
                if (doc.tags ?? []).contains(where: { (tagByID[$0] ?? "").contains(trimmed) }) { return true }
                if let asn = doc.archiveSerialNumber, String(asn).contains(trimmed) { return true }
                return false
            }
        }

        return sorted(result, by: sortField, reverse: sortReverse)
    }

    /// Reads every sort value once instead of once per comparison.
    private func sorted(_ documents: [PaperlessDocument], by sortField: String, reverse: Bool) -> [PaperlessDocument] {
        func order<Key>(
            _ key: (PaperlessDocument) -> Key,
            _ isAscending: @escaping (Key, Key) -> Bool
        ) -> [PaperlessDocument] {
            let keys = documents.map(key)
            return documents.indices
                .sorted { reverse ? isAscending(keys[$1], keys[$0]) : isAscending(keys[$0], keys[$1]) }
                .map { documents[$0] }
        }
        switch sortField {
        case "title":
            return order({ $0.displayTitle }, { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        case "document_type__name":
            let typeNames = Dictionary(uniqueKeysWithValues: documentTypes.map { ($0.id, $0.name) })
            return order({ doc -> (Int, String) in
                if let id = doc.documentType, let name = typeNames[id], !name.isEmpty {
                    return (0, name)
                }
                return (1, "")
            }, { a, b in
                if a.0 != b.0 { return a.0 < b.0 }
                return a.1.localizedCaseInsensitiveCompare(b.1) == .orderedAscending
            })
        case "added":
            return order({ DateFormatting.parsePaperlessDate($0.added) ?? .distantPast }, { $0 < $1 })
        case "archive_serial_number":
            return order({ $0.archiveSerialNumber ?? Int.max }, { $0 < $1 })
        default:
            return order({ DateFormatting.parsePaperlessDate($0.effectiveCreatedDateString) ?? .distantPast }, { $0 < $1 })
        }
    }

    fileprivate func applyFilterRules(_ rules: [FilterRule], to input: [PaperlessDocument]) -> [PaperlessDocument] {
        var result = input
        var anyTagIDs = Set<Int>()
        var anyCorrespondentIDs = Set<Int>()
        var anyDocumentTypeIDs = Set<Int>()
        var anyStoragePathIDs = Set<Int>()

        for rule in rules {
            switch rule.ruleType {
            case FilterRuleID.hasTagsAll:
                if let val = rule.value, let id = Int(val) {
                    result = result.filter { ($0.tags ?? []).contains(id) }
                }
            case FilterRuleID.hasTagsAny:
                if let val = rule.value, let id = Int(val) {
                    anyTagIDs.insert(id)
                }
            case FilterRuleID.doesNotHaveTag:
                if let val = rule.value, let id = Int(val) {
                    result = result.filter { !($0.tags ?? []).contains(id) }
                }
            case FilterRuleID.documentType:
                if rule.value == nil {
                    result = result.filter { $0.documentType == nil }
                } else if rule.value == String(FilterRuleID.negativeNullFilterValue) {
                    result = result.filter { $0.documentType != nil }
                } else if let val = rule.value, let id = Int(val) {
                    result = result.filter { $0.documentType == id }
                }
            case FilterRuleID.hasDocumentTypeAny:
                if let val = rule.value, let id = Int(val) {
                    anyDocumentTypeIDs.insert(id)
                }
            case FilterRuleID.doesNotHaveDocumentType:
                if let val = rule.value, let id = Int(val) {
                    result = result.filter { $0.documentType != id }
                }
            case FilterRuleID.correspondent:
                if rule.value == nil {
                    result = result.filter { $0.correspondent == nil }
                } else if rule.value == String(FilterRuleID.negativeNullFilterValue) {
                    result = result.filter { $0.correspondent != nil }
                } else if let val = rule.value, let id = Int(val) {
                    result = result.filter { $0.correspondent == id }
                }
            case FilterRuleID.hasCorrespondentAny:
                if let val = rule.value, let id = Int(val) {
                    anyCorrespondentIDs.insert(id)
                }
            case FilterRuleID.doesNotHaveCorrespondent:
                if let val = rule.value, let id = Int(val) {
                    result = result.filter { $0.correspondent != id }
                }
            case FilterRuleID.storagePath:
                if rule.value == nil {
                    result = result.filter { $0.storagePath == nil }
                } else if rule.value == String(FilterRuleID.negativeNullFilterValue) {
                    result = result.filter { $0.storagePath != nil }
                } else if let val = rule.value, let id = Int(val) {
                    result = result.filter { $0.storagePath == id }
                }
            case FilterRuleID.hasStoragePathAny:
                if let val = rule.value, let id = Int(val) {
                    anyStoragePathIDs.insert(id)
                }
            case FilterRuleID.doesNotHaveStoragePath:
                if let val = rule.value, let id = Int(val) {
                    result = result.filter { $0.storagePath != id }
                }
            case FilterRuleID.isInInbox:
                let wantInbox = (rule.value == "true" || rule.value == "1")
                result = result.filter { (($0.tags ?? []).contains(inboxTagID)) == wantInbox }
            case FilterRuleID.asn:
                if let val = rule.value, let num = Int(val) {
                    result = result.filter { $0.archiveSerialNumber == num }
                }
            case FilterRuleID.asnGt:
                if let val = rule.value, let num = Int(val) {
                    result = result.filter { ($0.archiveSerialNumber ?? Int.min) > num }
                }
            case FilterRuleID.asnLt:
                if let val = rule.value, let num = Int(val) {
                    result = result.filter {
                        guard let asn = $0.archiveSerialNumber else { return false }
                        return asn < num
                    }
                }
            case FilterRuleID.asnIsNull:
                let wantNull = (rule.value == "true" || rule.value == "1")
                result = result.filter { ($0.archiveSerialNumber == nil) == wantNull }
            case FilterRuleID.createdFrom:
                if let minDate = DateFormatting.parsePaperlessDate(rule.value) {
                    result = result.filter { doc in
                        guard let d = DateFormatting.parsePaperlessDate(doc.effectiveCreatedDateString) else { return false }
                        return Self.dayOnly(d) >= Self.dayOnly(minDate)
                    }
                }
            case FilterRuleID.createdTo:
                if let maxDate = DateFormatting.parsePaperlessDate(rule.value) {
                    result = result.filter { doc in
                        guard let d = DateFormatting.parsePaperlessDate(doc.effectiveCreatedDateString) else { return false }
                        return Self.dayOnly(d) <= Self.dayOnly(maxDate)
                    }
                }
            case FilterRuleID.addedFrom:
                if let minDate = DateFormatting.parsePaperlessDate(rule.value) {
                    result = result.filter { doc in
                        guard let d = DateFormatting.parsePaperlessDate(doc.added) else { return false }
                        return Self.dayOnly(d) >= Self.dayOnly(minDate)
                    }
                }
            case FilterRuleID.addedTo:
                if let maxDate = DateFormatting.parsePaperlessDate(rule.value) {
                    result = result.filter { doc in
                        guard let d = DateFormatting.parsePaperlessDate(doc.added) else { return false }
                        return Self.dayOnly(d) <= Self.dayOnly(maxDate)
                    }
                }
            case FilterRuleID.title, FilterRuleID.simpleTitle:
                if let q = rule.value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !q.isEmpty {
                    result = result.filter { $0.displayTitle.lowercased().contains(q) }
                }
            case FilterRuleID.titleContent, FilterRuleID.simpleText, FilterRuleID.fulltextQuery:
                if let q = rule.value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !q.isEmpty {
                    result = result.filter {
                        $0.displayTitle.lowercased().contains(q) || ($0.content ?? "").lowercased().contains(q)
                    }
                }
            default:
                break
            }
        }

        if !anyTagIDs.isEmpty {
            result = result.filter { !anyTagIDs.isDisjoint(with: Set($0.tags ?? [])) }
        }
        if !anyCorrespondentIDs.isEmpty {
            result = result.filter { doc in
                guard let cid = doc.correspondent else { return false }
                return anyCorrespondentIDs.contains(cid)
            }
        }
        if !anyDocumentTypeIDs.isEmpty {
            result = result.filter { doc in
                guard let dtid = doc.documentType else { return false }
                return anyDocumentTypeIDs.contains(dtid)
            }
        }
        if !anyStoragePathIDs.isEmpty {
            result = result.filter { doc in
                guard let spid = doc.storagePath else { return false }
                return anyStoragePathIDs.contains(spid)
            }
        }

        return result
    }

    private func applyAdvancedFilter(_ filter: AdvancedFilterState, to input: [PaperlessDocument]) -> [PaperlessDocument] {
        var result = input

        if let minCreated = DateFormatting.parsePaperlessDate(filter.createdFrom) {
            let minDay = Self.dayOnly(minCreated)
            result = result.filter { doc in
                guard let d = DateFormatting.parsePaperlessDate(doc.effectiveCreatedDateString) else { return false }
                return Self.dayOnly(d) >= minDay
            }
        }
        if let maxCreated = DateFormatting.parsePaperlessDate(filter.createdTo) {
            let maxDay = Self.dayOnly(maxCreated)
            result = result.filter { doc in
                guard let d = DateFormatting.parsePaperlessDate(doc.effectiveCreatedDateString) else { return false }
                return Self.dayOnly(d) <= maxDay
            }
        }
        if let minAdded = DateFormatting.parsePaperlessDate(filter.addedFrom) {
            let minDay = Self.dayOnly(minAdded)
            result = result.filter { doc in
                guard let d = DateFormatting.parsePaperlessDate(doc.added) else { return false }
                return Self.dayOnly(d) >= minDay
            }
        }
        if let maxAdded = DateFormatting.parsePaperlessDate(filter.addedTo) {
            let maxDay = Self.dayOnly(maxAdded)
            result = result.filter { doc in
                guard let d = DateFormatting.parsePaperlessDate(doc.added) else { return false }
                return Self.dayOnly(d) <= maxDay
            }
        }

        if !filter.tagsAll.isEmpty {
            result = result.filter { filter.tagsAll.isSubset(of: Set($0.tags ?? [])) }
        }
        if !filter.tagsAny.isEmpty {
            result = result.filter { !filter.tagsAny.isDisjoint(with: Set($0.tags ?? [])) }
        }
        if !filter.tagsNone.isEmpty {
            result = result.filter { filter.tagsNone.isDisjoint(with: Set($0.tags ?? [])) }
        }

        if !filter.storagePathIds.isEmpty {
            result = result.filter { doc in
                guard let spid = doc.storagePath else { return false }
                return filter.storagePathIds.contains(spid)
            }
        }
        if !filter.excludedStoragePathIds.isEmpty {
            result = result.filter { doc in
                guard let spid = doc.storagePath else { return true }
                return !filter.excludedStoragePathIds.contains(spid)
            }
        }

        if let asn = filter.asnEquals {
            result = result.filter { $0.archiveSerialNumber == asn }
        }
        if let gt = filter.asnGt {
            result = result.filter { doc in
                guard let asn = doc.archiveSerialNumber else { return false }
                return asn > gt
            }
        }
        if let lt = filter.asnLt {
            result = result.filter { doc in
                guard let asn = doc.archiveSerialNumber else { return false }
                return asn < lt
            }
        }
        if let wantNull = filter.asnIsNull {
            result = result.filter { ($0.archiveSerialNumber == nil) == wantNull }
        }

        if !filter.customFieldIds.isEmpty {
            result = result.filter { doc in
                let fieldIds = Set((doc.customFields ?? []).map { $0.field })
                return filter.customFieldIds.isSubset(of: fieldIds)
            }
        }

        if filter.searchKind == .duplicates {
            let titles = Dictionary(grouping: documents) { $0.displayTitle }
            result = result.filter { (titles[$0.displayTitle]?.count ?? 0) > 1 }
        }
        switch filter.owner {
        case .everyone: break
        case .mine(let user), .sharedByMe(let user): result = result.filter { $0.owner == user }
        case .sharedWithMe(let user): result = result.filter { $0.owner != user }
        case .unowned: result = result.filter { $0.owner == nil }
        }

        return result
    }

    private static func dayOnly(_ date: Date) -> Date {
        Calendar.current.startOfDay(for: date)
    }
}

// MARK: - Stateful In-Memory DemoStore

/// Full in-memory local simulator for all Paperless API v10 read & write operations.
/// Allows testing and using every feature in Demo Mode without network access.
public final class DemoStore {
    private let lock = NSLock()

    /// Counting every character of all documents takes too long for each reload.
    private var cachedStatistics: Statistics?
    private var cachedViewCounts: [Int: Int] = [:]
    private var _tags: [Tag] { didSet { cachedStatistics = nil } }
    private var _correspondents: [Correspondent] { didSet { cachedStatistics = nil } }
    private var _documentTypes: [DocumentType] { didSet { cachedStatistics = nil } }
    private var _storagePaths: [StoragePath] { didSet { cachedStatistics = nil } }
    private var _customFields: [CustomField]
    private var _savedViews: [SavedView] { didSet { cachedViewCounts = [:] } }
    private var _documents: [PaperlessDocument] {
        didSet {
            cachedStatistics = nil
            cachedViewCounts = [:]
        }
    }
    private var _trashedDocuments: [PaperlessDocument] { didSet { cachedStatistics = nil } }
    private var _tasks: [PaperlessTask]
    private var _shareLinks: [ShareLink]
    private var _historyByDocId: [Int: [AuditLogEntry]]
    private var _uiSettings: UiSettings
    public let inboxTagID: Int

    private var nextDocumentId: Int
    private var nextNoteId: Int
    private var nextVersionId: Int
    private var nextHistoryId: Int
    private var nextTaskId: Int
    private var nextShareLinkId: Int

    public convenience init(referenceDate: Date = Date()) {
        self.init(seed: DemoDataset.make(referenceDate: referenceDate))
    }

    public init(seed: DemoDataset) {
        self._tags = seed.tags
        self._correspondents = seed.correspondents
        self._documentTypes = seed.documentTypes
        self._storagePaths = seed.storagePaths
        self._customFields = seed.customFields
        self._savedViews = seed.savedViews
        self._documents = seed.documents
        self._trashedDocuments = seed.trashedDocuments
        self._tasks = seed.tasks
        self._shareLinks = seed.shareLinks
        self._historyByDocId = seed.historyByDocId
        self.inboxTagID = seed.inboxTagID
        self._uiSettings = UiSettings(
            user: UiSettingsUser(
                id: 1,
                username: "demo",
                firstName: "Max",
                lastName: "Muster",
                isStaff: true,
                isSuperuser: true
            ),
            settings: [
                "documentListSize": .int(40),
                "language": .string("de-DE")
            ],
            permissions: [
                "documents.view_document",
                "documents.add_document",
                "documents.change_document",
                "documents.delete_document",
                "documents.view_tag",
                "documents.add_tag",
                "documents.change_tag",
                "documents.delete_tag",
                "documents.view_correspondent",
                "documents.add_correspondent",
                "documents.change_correspondent",
                "documents.delete_correspondent",
                "documents.view_documenttype",
                "documents.add_documenttype",
                "documents.change_documenttype",
                "documents.delete_documenttype",
                "documents.view_storagepath",
                "documents.add_storagepath",
                "documents.change_storagepath",
                "documents.delete_storagepath",
                "documents.view_customfield",
                "documents.add_customfield",
                "documents.change_customfield",
                "documents.delete_customfield",
                "documents.view_savedview",
                "documents.add_savedview",
                "documents.change_savedview",
                "documents.delete_savedview",
                "documents.view_sharelink",
                "documents.add_sharelink",
                "documents.delete_sharelink",
                "documents.view_paperlesstask",
                "documents.change_paperlesstask"
            ]
        )

        self.nextDocumentId = max(2100, (seed.documents.map { $0.id }.max() ?? 0) + 1)
        self.nextNoteId = 100
        self.nextVersionId = 3000
        self.nextHistoryId = 9500
        self.nextTaskId = 600
        self.nextShareLinkId = 800
    }

    // MARK: - Snapshots & Read Accessors

    public var tags: [Tag] { synced { _tags } }
    public var correspondents: [Correspondent] { synced { _correspondents } }
    public var documentTypes: [DocumentType] { synced { _documentTypes } }
    public var storagePaths: [StoragePath] { synced { _storagePaths } }
    public var customFields: [CustomField] { synced { _customFields } }
    public var savedViews: [SavedView] { synced { _savedViews } }
    public var documents: [PaperlessDocument] { synced { _documents } }
    public var trashedDocuments: [PaperlessDocument] { synced { _trashedDocuments } }
    public var tasks: [PaperlessTask] { synced { _tasks } }
    public var shareLinks: [ShareLink] { synced { _shareLinks } }
    public var uiSettings: UiSettings { synced { _uiSettings } }

    public var dataset: DemoDataset {
        synced { snapshotLocked() }
    }

    public func document(id: Int) -> PaperlessDocument? {
        synced { _documents.first(where: { $0.id == id }).map(complete) }
    }

    public func filterDocuments(
        searchText: String = "",
        inboxOnly: Bool = false,
        savedView: SavedView? = nil,
        selectedTagIDs: Set<Int> = [],
        selectedCorrespondentIDs: Set<Int> = [],
        excludedCorrespondentIDs: Set<Int> = [],
        selectedDocumentTypeIDs: Set<Int> = [],
        excludedDocumentTypeIDs: Set<Int> = [],
        advancedFilter: AdvancedFilterState? = nil,
        sortField: String = "created",
        sortReverse: Bool = true
    ) -> [PaperlessDocument] {
        let snap = dataset
        return snap.filterDocuments(
            searchText: searchText,
            inboxOnly: inboxOnly,
            savedView: savedView,
            selectedTagIDs: selectedTagIDs,
            selectedCorrespondentIDs: selectedCorrespondentIDs,
            excludedCorrespondentIDs: excludedCorrespondentIDs,
            selectedDocumentTypeIDs: selectedDocumentTypeIDs,
            excludedDocumentTypeIDs: excludedDocumentTypeIDs,
            sortField: sortField,
            sortReverse: sortReverse,
            advancedFilter: advancedFilter
        )
    }

    /// Counted once, until documents or views change.
    public func documentCount(for view: SavedView) -> Int {
        if let known = synced({ cachedViewCounts[view.id] }) { return known }
        let count = dataset.applyFilterRules(view.filterRules, to: documents).count
        synced { cachedViewCounts[view.id] = count }
        return count
    }

    public func statistics() -> Statistics {
        synced {
            if let known = cachedStatistics { return known }
            let inboxCount = _documents.filter { ($0.tags ?? []).contains(inboxTagID) }.count
            let maxASN = (_documents + _trashedDocuments).compactMap { $0.archiveSerialNumber }.max()
            let totalChars = _documents.reduce(0) { $0 + ($1.content?.count ?? 0) }
            var mimeCounts: [String: Int] = [:]
            for doc in _documents {
                let mime = doc.mimeType ?? "application/pdf"
                mimeCounts[mime, default: 0] += 1
            }
            let fileTypeCounts = mimeCounts
                .sorted { $0.key < $1.key }
                .map { FileTypeCount(mimeType: $0.key, mimeTypeCount: $0.value) }

            let statistics = Statistics(
                documentsTotal: _documents.count,
                documentsInbox: inboxCount,
                inboxTag: inboxTagID,
                inboxTags: [inboxTagID],
                tagCount: _tags.count,
                correspondentCount: _correspondents.count,
                documentTypeCount: _documentTypes.count,
                storagePathCount: _storagePaths.count,
                characterCount: totalChars,
                currentAsn: maxASN,
                documentFileTypeCounts: fileTypeCounts
            )
            cachedStatistics = statistics
            return statistics
        }
    }

    @discardableResult
    public func saveUiSettings(_ settings: [String: AnyCodableValue]) -> UiSettings {
        synced {
            var merged = _uiSettings.settings
            for (key, value) in settings {
                merged[key] = value
            }
            _uiSettings = UiSettings(
                user: _uiSettings.user,
                settings: merged,
                permissions: _uiSettings.permissions
            )
            return _uiSettings
        }
    }

    // MARK: - Document Mutations, Notes, History, Suggestions, Metadata

    @discardableResult
    public func patchDocument(id: Int, patch: DocumentPatch) -> PaperlessDocument? {
        synced {
            patchDocumentLocked(id: id, patch: patch).map(complete)
        }
    }

    @discardableResult
    public func addNote(documentId: Int, note: String) -> [DocumentNote] {
        synced {
            guard let idx = _documents.firstIndex(where: { $0.id == documentId }) else { return [] }
            let doc = _documents[idx]
            let newNote = DocumentNote(
                id: nextNoteId,
                created: DateFormatting.formatISO8601(Date()),
                note: note,
                user: DocumentNoteUser(id: 1, username: "demo", firstName: "Max", lastName: "Muster")
            )
            nextNoteId += 1
            var notes = doc.notes ?? []
            notes.append(newNote)
            _documents[idx] = replacing(doc, notes: notes, modified: DateFormatting.formatISO8601(Date()))
            appendHistoryLocked(docId: documentId, action: "update", changes: ["note_added": .string(note)])
            return notes
        }
    }

    @discardableResult
    public func deleteNote(documentId: Int, noteId: Int) -> [DocumentNote] {
        synced {
            guard let idx = _documents.firstIndex(where: { $0.id == documentId }) else { return [] }
            let doc = _documents[idx]
            let remaining = (doc.notes ?? []).filter { $0.id != noteId }
            _documents[idx] = replacing(doc, notes: remaining, modified: DateFormatting.formatISO8601(Date()))
            appendHistoryLocked(docId: documentId, action: "update", changes: ["note_deleted": .int(noteId)])
            return remaining
        }
    }

    public func history(for documentId: Int) -> [AuditLogEntry] {
        synced {
            (_historyByDocId[documentId] ?? []).sorted { $0.timestamp > $1.timestamp }
        }
    }

    public func nextASN() -> Int {
        synced {
            let maxASN = (_documents + _trashedDocuments).compactMap { $0.archiveSerialNumber }.max() ?? 0
            return maxASN + 1
        }
    }

    public func suggestions(for documentId: Int) -> DocumentSuggestions {
        synced {
            guard let doc = _documents.first(where: { $0.id == documentId }) else {
                return DocumentSuggestions()
            }
            let haystack = "\(doc.displayTitle) \(doc.content ?? "")".lowercased()

            let matchedCorrespondents = _correspondents
                .filter { haystack.contains($0.name.lowercased()) || doc.correspondent == $0.id }
                .map { $0.id }
            let matchedDocTypes = _documentTypes
                .filter { haystack.contains($0.name.lowercased()) || doc.documentType == $0.id }
                .map { $0.id }
            let matchedTags = _tags
                .filter { $0.isInboxTag != true && (haystack.contains($0.name.lowercased()) || (doc.tags ?? []).contains($0.id)) }
                .map { $0.id }
            let matchedPaths = _storagePaths
                .filter { doc.storagePath == $0.id || haystack.contains($0.name.lowercased()) }
                .map { $0.id }

            let suggestedDates: [String] = [doc.effectiveCreatedDateString].compactMap { $0 }

            return DocumentSuggestions(
                title: doc.displayTitle,
                tags: matchedTags.isEmpty ? [2] : matchedTags,
                correspondents: matchedCorrespondents.isEmpty ? [_correspondents.first?.id].compactMap { $0 } : matchedCorrespondents,
                documentTypes: matchedDocTypes.isEmpty ? [_documentTypes.first?.id].compactMap { $0 } : matchedDocTypes,
                storagePaths: matchedPaths.isEmpty ? [_storagePaths.first?.id].compactMap { $0 } : matchedPaths,
                dates: suggestedDates
            )
        }
    }

    public func metadata(for documentId: Int) -> DocumentMetadata? {
        synced {
            guard let doc = _documents.first(where: { $0.id == documentId }) else { return nil }
            let filename = doc.originalFileName ?? "\(doc.displayTitle).pdf"
            return DocumentMetadata(
                originalChecksum: doc.checksum ?? "demo-sha256-\(doc.id)",
                archivedChecksum: "demo-arch-\(doc.id)",
                originalMimeType: doc.mimeType ?? "application/pdf",
                originalFilename: filename,
                originalSize: 184_320,
                archiveSize: 212_480,
                hasArchiveVersion: true,
                lang: "deu",
                mediaFilename: "originals/\(filename)",
                archiveMediaFilename: "archive/\(doc.archivedFileName ?? filename)",
                originalMetadata: [
                    DocumentMetadataEntry(namespace: "pdf", prefix: "pdf", key: "Producer", value: "Paperless Demo Renderer"),
                    DocumentMetadataEntry(namespace: "dc", prefix: "dc", key: "Language", value: "de-DE")
                ]
            )
        }
    }

    // MARK: - Trash Operations

    @discardableResult
    public func moveToTrash(documentId: Int) -> Bool {
        synced {
            moveToTrashLocked(documentIds: [documentId]) > 0
        }
    }

    @discardableResult
    public func restoreFromTrash(documentIds: [Int]) -> TrashActionResponse {
        synced {
            let idSet = Set(documentIds)
            var restoredIds: [Int] = []
            var remainingTrash: [PaperlessDocument] = []
            let nowISO = DateFormatting.formatISO8601(Date())

            for doc in _trashedDocuments {
                if idSet.contains(doc.id) {
                    let restored = replacing(doc, deletedAt: .some(nil), modified: nowISO)
                    _documents.insert(restored, at: 0)
                    restoredIds.append(doc.id)
                    appendHistoryLocked(docId: doc.id, action: "update", changes: ["restored_from_trash": .bool(true)])
                } else {
                    remainingTrash.append(doc)
                }
            }
            _trashedDocuments = remainingTrash
            recomputeCountsLocked()
            return TrashActionResponse(result: "OK", docIds: restoredIds)
        }
    }

    @discardableResult
    public func emptyTrash(documentIds: [Int]? = nil) -> TrashActionResponse {
        synced {
            let removedIds: [Int]
            if let ids = documentIds {
                let idSet = Set(ids)
                removedIds = _trashedDocuments.filter { idSet.contains($0.id) }.map { $0.id }
                _trashedDocuments.removeAll { idSet.contains($0.id) }
            } else {
                removedIds = _trashedDocuments.map { $0.id }
                _trashedDocuments.removeAll()
            }
            for id in removedIds {
                _shareLinks.removeAll { $0.document == id }
                _historyByDocId.removeValue(forKey: id)
            }
            recomputeCountsLocked()
            return TrashActionResponse(result: "OK", docIds: removedIds)
        }
    }

    // MARK: - Upload & Versions

    @discardableResult
    public func uploadDocument(
        fileName: String,
        mimeType: String = "application/pdf",
        fields: PostDocumentFields = PostDocumentFields(),
        contentPreview: String? = nil,
        pageCount: Int? = nil
    ) -> (document: PaperlessDocument, task: PaperlessTask) {
        synced {
            let now = Date()
            let nowISO = DateFormatting.formatISO8601(now)
            let todayDate = DateFormatting.formatISODateOnly(now)
            let docId = nextDocumentId
            nextDocumentId += 1

            let fallbackTitle = ((fileName as NSString).deletingPathExtension)
                .replacingOccurrences(of: "_", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (fields.title?.isEmpty == false) ? fields.title! : (fallbackTitle.isEmpty ? "Neues Dokument" : fallbackTitle)

            let customFieldInstances: [CustomFieldInstance]? = fields.customFields?.map {
                CustomFieldInstance(field: $0, value: .null, document: docId, created: nowISO)
            }

            let newDoc = PaperlessDocument(
                id: docId,
                correspondent: fields.correspondent,
                documentType: fields.documentType,
                storagePath: fields.storagePath,
                title: title,
                content: contentPreview ?? "Lokal im Demo-Modus hochgeladen (\(fileName)).",
                tags: fields.tags ?? [inboxTagID],
                checksum: "demo-upload-\(docId)",
                created: fields.created ?? todayDate,
                modified: nowISO,
                added: nowISO,
                mimeType: mimeType,
                originalFileName: fileName,
                archivedFileName: "\(todayDate)_\(fileName)",
                archiveSerialNumber: fields.archiveSerialNumber,
                pageCount: max(1, pageCount ?? 1),
                notes: [],
                versions: nil,
                customFields: customFieldInstances,
                userCanChange: true,
                owner: 1
            )

            _documents.insert(newDoc, at: 0)
            appendHistoryLocked(docId: docId, action: "create", changes: ["title": .array([.null, .string(title)])])

            let task = appendTaskLocked(
                taskType: "consume_file",
                taskTypeDisplay: "Dokument importieren",
                status: .success,
                fileName: fileName,
                relatedDocumentIds: [docId],
                result: "Dokument #\(docId) erfolgreich im Demo-Modus importiert."
            )
            recomputeCountsLocked()
            return (newDoc, task)
        }
    }

    public func versions(for documentId: Int) -> [DocumentVersionInfo] {
        synced {
            guard let doc = _documents.first(where: { $0.id == documentId }) else { return [] }
            if let existing = doc.versions, !existing.isEmpty {
                return existing
            }
            return [
                DocumentVersionInfo(
                    id: doc.id,
                    added: doc.added,
                    versionLabel: "Original",
                    checksum: doc.checksum,
                    isRoot: true
                )
            ]
        }
    }

    @discardableResult
    public func addVersion(
        documentId: Int,
        versionLabel: String? = nil,
        pageCount: Int? = nil
    ) -> DocumentVersionInfo? {
        synced {
            guard let idx = _documents.firstIndex(where: { $0.id == documentId }) else { return nil }
            let doc = _documents[idx]
            let nowISO = DateFormatting.formatISO8601(Date())

            var versions = doc.versions ?? [
                DocumentVersionInfo(
                    id: doc.id,
                    added: doc.added,
                    versionLabel: "Erstfassung",
                    checksum: doc.checksum,
                    isRoot: true
                )
            ]
            let versionId = nextVersionId
            nextVersionId += 1

            let newVersion = DocumentVersionInfo(
                id: versionId,
                added: nowISO,
                versionLabel: versionLabel ?? "Version \(versions.count + 1)",
                checksum: "demo-version-\(versionId)",
                isRoot: false
            )
            versions.append(newVersion)
            _documents[idx] = replacing(
                doc,
                pageCount: pageCount ?? doc.pageCount,
                versions: .some(versions),
                modified: nowISO
            )
            appendHistoryLocked(
                docId: documentId,
                action: "update",
                changes: ["version_added": .string(newVersion.versionLabel ?? "#\(versionId)")]
            )
            _ = appendTaskLocked(
                taskType: "consume_file",
                taskTypeDisplay: "Neue Version hochladen",
                status: .success,
                fileName: doc.originalFileName,
                relatedDocumentIds: [documentId],
                result: "Version #\(versionId) hinzugefügt."
            )
            return newVersion
        }
    }

    @discardableResult
    public func renameVersion(rootDocumentId: Int, versionId: Int, versionLabel: String?) -> DocumentVersionInfo? {
        synced {
            guard let idx = _documents.firstIndex(where: { $0.id == rootDocumentId }) else { return nil }
            let doc = _documents[idx]
            var versions = doc.versions ?? [
                DocumentVersionInfo(id: doc.id, added: doc.added, versionLabel: "Erstfassung", checksum: doc.checksum, isRoot: true)
            ]
            guard let vIdx = versions.firstIndex(where: { $0.id == versionId }) else { return nil }
            let old = versions[vIdx]
            let updated = DocumentVersionInfo(
                id: old.id,
                added: old.added,
                versionLabel: versionLabel,
                checksum: old.checksum,
                isRoot: old.isRoot
            )
            versions[vIdx] = updated
            _documents[idx] = replacing(doc, versions: .some(versions), modified: DateFormatting.formatISO8601(Date()))
            return updated
        }
    }

    @discardableResult
    public func deleteVersion(rootDocumentId: Int, versionId: Int) -> VersionDeleteResponse? {
        synced {
            guard let idx = _documents.firstIndex(where: { $0.id == rootDocumentId }) else { return nil }
            let doc = _documents[idx]
            var versions = doc.versions ?? []
            guard versions.count > 1, let vIdx = versions.firstIndex(where: { $0.id == versionId }) else {
                return nil
            }
            versions.remove(at: vIdx)
            let currentId = versions.last?.id ?? rootDocumentId
            _documents[idx] = replacing(doc, versions: .some(versions), modified: DateFormatting.formatISO8601(Date()))
            appendHistoryLocked(docId: rootDocumentId, action: "update", changes: ["version_deleted": .int(versionId)])
            return VersionDeleteResponse(result: "OK", currentVersionId: currentId)
        }
    }

    @discardableResult
    public func mergeAsVersions(ids: [Int], rootDocumentId: Int, versionLabel: String? = nil) -> BulkOperationResponse {
        synced {
            guard let rootIdx = _documents.firstIndex(where: { $0.id == rootDocumentId }) else {
                return BulkOperationResponse(result: "Not found")
            }
            let nowISO = DateFormatting.formatISO8601(Date())
            var rootDoc = _documents[rootIdx]
            var versions = rootDoc.versions ?? [
                DocumentVersionInfo(
                    id: rootDoc.id,
                    added: rootDoc.added,
                    versionLabel: "Erstfassung",
                    checksum: rootDoc.checksum,
                    isRoot: true
                )
            ]
            let otherIds = ids.filter { $0 != rootDocumentId }
            for otherId in otherIds {
                if let otherDoc = _documents.first(where: { $0.id == otherId }) {
                    versions.append(DocumentVersionInfo(
                        id: otherDoc.id,
                        added: nowISO,
                        versionLabel: versionLabel ?? otherDoc.displayTitle,
                        checksum: otherDoc.checksum,
                        isRoot: false
                    ))
                }
            }
            rootDoc = replacing(rootDoc, versions: .some(versions), modified: nowISO)
            _documents[rootIdx] = rootDoc
            _documents.removeAll { otherIds.contains($0.id) }
            recomputeCountsLocked()
            let task = appendTaskLocked(
                taskType: "bulk_update",
                taskTypeDisplay: "Als Versionen zusammenführen",
                status: .success,
                relatedDocumentIds: [rootDocumentId],
                result: "\(otherIds.count) Dokument(e) als Versionen angehängt."
            )
            return BulkOperationResponse(result: "OK", taskId: task.taskId)
        }
    }

    // MARK: - Bulk Operations

    @discardableResult
    public func bulkEdit(
        documentIds: [Int],
        method: DocumentBulkEditMethod,
        parameters: [String: AnyCodableValue] = [:]
    ) -> BulkOperationResponse {
        synced {
            for docId in documentIds {
                guard let doc = _documents.first(where: { $0.id == docId }) else { continue }
                var patch = DocumentPatch()

                switch method {
                case .setCorrespondent:
                    if let val = parameters["correspondent"] {
                        patch.correspondent = val.isNull ? .null : (val.intValue.map { .value($0) } ?? .null)
                    } else {
                        patch.correspondent = .null
                    }
                case .setDocumentType:
                    if let val = parameters["document_type"] {
                        patch.documentType = val.isNull ? .null : (val.intValue.map { .value($0) } ?? .null)
                    } else {
                        patch.documentType = .null
                    }
                case .setStoragePath:
                    if let val = parameters["storage_path"] {
                        patch.storagePath = val.isNull ? .null : (val.intValue.map { .value($0) } ?? .null)
                    } else {
                        patch.storagePath = .null
                    }
                case .addTag:
                    if let tagId = parameters["tag"]?.intValue {
                        var current = Set(doc.tags ?? [])
                        current.insert(tagId)
                        patch.tags = .value(current.sorted())
                    }
                case .removeTag:
                    if let tagId = parameters["tag"]?.intValue {
                        var current = Set(doc.tags ?? [])
                        current.remove(tagId)
                        patch.tags = .value(current.sorted())
                    }
                case .modifyTags:
                    var current = Set(doc.tags ?? [])
                    if let addArr = parameters["add_tags"]?.arrayValue {
                        for item in addArr {
                            if let tid = item.intValue { current.insert(tid) }
                        }
                    }
                    if let removeArr = parameters["remove_tags"]?.arrayValue {
                        for item in removeArr {
                            if let tid = item.intValue { current.remove(tid) }
                        }
                    }
                    patch.tags = .value(current.sorted())
                case .modifyCustomFields:
                    var current = doc.customFields ?? []
                    if let removeArr = parameters["remove_custom_fields"]?.arrayValue {
                        let removeSet = Set(removeArr.compactMap { $0.intValue })
                        current.removeAll { removeSet.contains($0.field) }
                    }
                    if let addObj = parameters["add_custom_fields"]?.objectValue {
                        for (key, value) in addObj {
                            guard let fid = Int(key) else { continue }
                            current.removeAll { $0.field == fid }
                            current.append(CustomFieldInstance(field: fid, value: value, document: docId))
                        }
                    } else if let addArr = parameters["add_custom_fields"]?.arrayValue {
                        for item in addArr {
                            if let fid = item.intValue, !current.contains(where: { $0.field == fid }) {
                                current.append(CustomFieldInstance(field: fid, value: .null, document: docId))
                            }
                        }
                    }
                    patch.customFields = .value(current)
                case .setPermissions, .runWorkflow:
                    appendHistoryLocked(docId: docId, action: "update", changes: ["bulk_method": .string(method.rawValue)])
                }

                if !patch.isEmpty {
                    _ = patchDocumentLocked(id: docId, patch: patch)
                }
            }

            let task = appendTaskLocked(
                taskType: "bulk_update",
                taskTypeDisplay: "Stapelbearbeitung",
                status: .success,
                relatedDocumentIds: documentIds,
                result: "Aktion \(method.rawValue) auf \(documentIds.count) Dokument(e) angewendet."
            )
            return BulkOperationResponse(result: "OK", taskId: task.taskId)
        }
    }

    @discardableResult
    public func bulkDelete(documentIds: [Int]) -> BulkOperationResponse {
        synced {
            let count = moveToTrashLocked(documentIds: documentIds)
            let task = appendTaskLocked(
                taskType: "bulk_delete",
                taskTypeDisplay: "In Papierkorb verschieben",
                status: .success,
                relatedDocumentIds: documentIds,
                result: "\(count) Dokument(e) in den Papierkorb verschoben."
            )
            return BulkOperationResponse(result: "OK", taskId: task.taskId)
        }
    }

    @discardableResult
    public func bulkRotate(documentIds: [Int], degrees: Int) -> BulkOperationResponse {
        synced {
            let nowISO = DateFormatting.formatISO8601(Date())
            for docId in documentIds {
                if let idx = _documents.firstIndex(where: { $0.id == docId }) {
                    _documents[idx] = replacing(_documents[idx], modified: nowISO)
                    appendHistoryLocked(docId: docId, action: "update", changes: ["rotated_degrees": .int(degrees)])
                }
            }
            let task = appendTaskLocked(
                taskType: "bulk_update",
                taskTypeDisplay: "Dokumente drehen",
                status: .success,
                relatedDocumentIds: documentIds,
                result: "\(documentIds.count) Dokument(e) um \(degrees)° gedreht."
            )
            return BulkOperationResponse(result: "OK", taskId: task.taskId)
        }
    }

    @discardableResult
    public func bulkReprocess(documentIds: [Int]) -> BulkOperationResponse {
        synced {
            for docId in documentIds {
                appendHistoryLocked(docId: docId, action: "update", changes: ["reprocessed": .bool(true)])
            }
            let task = appendTaskLocked(
                taskType: "reprocess_document",
                taskTypeDisplay: "OCR erneut ausführen",
                status: .success,
                relatedDocumentIds: documentIds,
                result: "OCR für \(documentIds.count) Dokument(e) aktualisiert."
            )
            return BulkOperationResponse(result: "OK", taskId: task.taskId)
        }
    }

    @discardableResult
    public func bulkMerge(
        documentIds: [Int],
        request: MergeDocumentsRequest = MergeDocumentsRequest()
    ) -> BulkOperationResponse {
        synced {
            let selected = documentIds.compactMap { id in _documents.first(where: { $0.id == id }) }
            guard !selected.isEmpty else {
                return BulkOperationResponse(result: "No documents")
            }
            let base = selected.first(where: { $0.id == request.metadataDocumentId }) ?? selected[0]
            let now = Date()
            let nowISO = DateFormatting.formatISO8601(now)
            let newId = nextDocumentId
            nextDocumentId += 1

            let mergedTags = Array(Set(selected.flatMap { $0.tags ?? [] })).sorted()
            let mergedPages = selected.reduce(0) { $0 + ($1.pageCount ?? 1) }
            let mergedContent = selected.compactMap { $0.content }.joined(separator: "\n\n---\n\n")
            let mergedTitle = "\(base.displayTitle) (zusammengeführt)"

            let mergedDoc = PaperlessDocument(
                id: newId,
                correspondent: base.correspondent,
                documentType: base.documentType,
                storagePath: base.storagePath,
                title: mergedTitle,
                content: mergedContent,
                tags: mergedTags,
                checksum: "demo-merged-\(newId)",
                created: base.created ?? DateFormatting.formatISODateOnly(now),
                modified: nowISO,
                added: nowISO,
                mimeType: "application/pdf",
                originalFileName: "Zusammengefuehrt_\(newId).pdf",
                pageCount: mergedPages,
                userCanChange: true,
                owner: 1
            )
            _documents.insert(mergedDoc, at: 0)
            appendHistoryLocked(docId: newId, action: "create", changes: ["merged_from": .array(documentIds.map { .int($0) })])

            if request.deleteOriginals == true {
                _ = moveToTrashLocked(documentIds: documentIds)
            } else {
                recomputeCountsLocked()
            }

            let task = appendTaskLocked(
                taskType: "bulk_update",
                taskTypeDisplay: "Dokumente zusammenführen",
                status: .success,
                relatedDocumentIds: [newId],
                result: "\(selected.count) Dokumente zu #\(newId) zusammengeführt."
            )
            return BulkOperationResponse(result: "OK", taskId: task.taskId)
        }
    }

    public func selectionData(documentIds: [Int]) -> SelectionData {
        synced {
            let idSet = Set(documentIds)
            let docs = _documents.filter { idSet.contains($0.id) }

            var tagCounts: [Int: Int] = [:]
            var corrCounts: [Int: Int] = [:]
            var typeCounts: [Int: Int] = [:]
            var pathCounts: [Int: Int] = [:]
            var cfCounts: [Int: Int] = [:]

            for doc in docs {
                for tid in doc.tags ?? [] { tagCounts[tid, default: 0] += 1 }
                if let cid = doc.correspondent { corrCounts[cid, default: 0] += 1 }
                if let dtid = doc.documentType { typeCounts[dtid, default: 0] += 1 }
                if let spid = doc.storagePath { pathCounts[spid, default: 0] += 1 }
                for cf in doc.customFields ?? [] { cfCounts[cf.field, default: 0] += 1 }
            }

            func toItems(_ counts: [Int: Int]) -> [SelectionDataItem] {
                counts.sorted { $0.key < $1.key }.map { SelectionDataItem(id: $0.key, documentCount: $0.value) }
            }

            return SelectionData(
                selectedStoragePaths: toItems(pathCounts),
                selectedCorrespondents: toItems(corrCounts),
                selectedTags: toItems(tagCounts),
                selectedDocumentTypes: toItems(typeCounts),
                selectedCustomFields: toItems(cfCounts)
            )
        }
    }

    // MARK: - Taxonomies CRUD

    @discardableResult
    public func createTag(_ payload: TaxonomyPayload) -> Tag {
        synced {
            let id = (_tags.map { $0.id }.max() ?? 0) + 1
            let name = payload.name ?? "Neuer Tag"
            let parentId: Int?
            if case .value(let p) = payload.parent { parentId = p } else { parentId = nil }
            let tag = Tag(
                id: id,
                name: name,
                slug: Self.slugify(name),
                color: payload.color ?? "#3b5bdb",
                isInboxTag: payload.isInboxTag ?? false,
                documentCount: 0,
                match: payload.match,
                matchingAlgorithm: payload.matchingAlgorithm,
                isInsensitive: payload.isInsensitive,
                parent: parentId
            )
            _tags.append(tag)
            _tags.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return tag
        }
    }

    @discardableResult
    public func updateTag(id: Int, _ payload: TaxonomyPayload) -> Tag? {
        synced {
            guard let idx = _tags.firstIndex(where: { $0.id == id }) else { return nil }
            let old = _tags[idx]
            let newName = payload.name ?? old.name
            let newParent: Int?
            switch payload.parent {
            case .unchanged: newParent = old.parent
            case .value(let v): newParent = v
            case .null: newParent = nil
            }
            let updated = Tag(
                id: old.id,
                name: newName,
                slug: Self.slugify(newName),
                color: payload.color ?? old.color,
                textColor: old.textColor,
                isInboxTag: payload.isInboxTag ?? old.isInboxTag,
                documentCount: old.documentCount,
                match: payload.match ?? old.match,
                matchingAlgorithm: payload.matchingAlgorithm ?? old.matchingAlgorithm,
                isInsensitive: payload.isInsensitive ?? old.isInsensitive,
                parent: newParent
            )
            _tags[idx] = updated
            return updated
        }
    }

    @discardableResult
    public func deleteTag(id: Int) -> Bool {
        synced {
            let before = _tags.count
            _tags.removeAll { $0.id == id }
            guard _tags.count < before else { return false }
            _documents = _documents.map { doc in
                guard let tags = doc.tags, tags.contains(id) else { return doc }
                return replacing(doc, tags: tags.filter { $0 != id })
            }
            return true
        }
    }

    @discardableResult
    public func createCorrespondent(_ payload: TaxonomyPayload) -> Correspondent {
        synced {
            let id = (_correspondents.map { $0.id }.max() ?? 0) + 1
            let name = payload.name ?? "Neuer Korrespondent"
            let item = Correspondent(
                id: id,
                name: name,
                slug: Self.slugify(name),
                documentCount: 0,
                match: payload.match,
                matchingAlgorithm: payload.matchingAlgorithm,
                isInsensitive: payload.isInsensitive
            )
            _correspondents.append(item)
            _correspondents.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return item
        }
    }

    @discardableResult
    public func updateCorrespondent(id: Int, _ payload: TaxonomyPayload) -> Correspondent? {
        synced {
            guard let idx = _correspondents.firstIndex(where: { $0.id == id }) else { return nil }
            let old = _correspondents[idx]
            let newName = payload.name ?? old.name
            let updated = Correspondent(
                id: old.id,
                name: newName,
                slug: Self.slugify(newName),
                documentCount: old.documentCount,
                match: payload.match ?? old.match,
                matchingAlgorithm: payload.matchingAlgorithm ?? old.matchingAlgorithm,
                isInsensitive: payload.isInsensitive ?? old.isInsensitive,
                lastCorrespondence: old.lastCorrespondence
            )
            _correspondents[idx] = updated
            return updated
        }
    }

    @discardableResult
    public func deleteCorrespondent(id: Int) -> Bool {
        synced {
            let before = _correspondents.count
            _correspondents.removeAll { $0.id == id }
            guard _correspondents.count < before else { return false }
            _documents = _documents.map { doc in
                doc.correspondent == id ? replacing(doc, correspondent: .some(nil)) : doc
            }
            return true
        }
    }

    @discardableResult
    public func createDocumentType(_ payload: TaxonomyPayload) -> DocumentType {
        synced {
            let id = (_documentTypes.map { $0.id }.max() ?? 0) + 1
            let name = payload.name ?? "Neuer Dokumenttyp"
            let item = DocumentType(
                id: id,
                name: name,
                slug: Self.slugify(name),
                documentCount: 0,
                match: payload.match,
                matchingAlgorithm: payload.matchingAlgorithm,
                isInsensitive: payload.isInsensitive
            )
            _documentTypes.append(item)
            _documentTypes.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return item
        }
    }

    @discardableResult
    public func updateDocumentType(id: Int, _ payload: TaxonomyPayload) -> DocumentType? {
        synced {
            guard let idx = _documentTypes.firstIndex(where: { $0.id == id }) else { return nil }
            let old = _documentTypes[idx]
            let newName = payload.name ?? old.name
            let updated = DocumentType(
                id: old.id,
                name: newName,
                slug: Self.slugify(newName),
                documentCount: old.documentCount,
                match: payload.match ?? old.match,
                matchingAlgorithm: payload.matchingAlgorithm ?? old.matchingAlgorithm,
                isInsensitive: payload.isInsensitive ?? old.isInsensitive
            )
            _documentTypes[idx] = updated
            return updated
        }
    }

    @discardableResult
    public func deleteDocumentType(id: Int) -> Bool {
        synced {
            let before = _documentTypes.count
            _documentTypes.removeAll { $0.id == id }
            guard _documentTypes.count < before else { return false }
            _documents = _documents.map { doc in
                doc.documentType == id ? replacing(doc, documentType: .some(nil)) : doc
            }
            return true
        }
    }

    @discardableResult
    public func createStoragePath(_ payload: TaxonomyPayload) -> StoragePath {
        synced {
            let id = (_storagePaths.map { $0.id }.max() ?? 0) + 1
            let name = payload.name ?? "Neuer Speicherpfad"
            let item = StoragePath(
                id: id,
                name: name,
                slug: Self.slugify(name),
                path: payload.path ?? "{{ created_year }}/{{ title }}",
                match: payload.match,
                matchingAlgorithm: payload.matchingAlgorithm,
                isInsensitive: payload.isInsensitive,
                documentCount: 0
            )
            _storagePaths.append(item)
            _storagePaths.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return item
        }
    }

    @discardableResult
    public func updateStoragePath(id: Int, _ payload: TaxonomyPayload) -> StoragePath? {
        synced {
            guard let idx = _storagePaths.firstIndex(where: { $0.id == id }) else { return nil }
            let old = _storagePaths[idx]
            let newName = payload.name ?? old.name
            let updated = StoragePath(
                id: old.id,
                name: newName,
                slug: Self.slugify(newName),
                path: payload.path ?? old.path,
                match: payload.match ?? old.match,
                matchingAlgorithm: payload.matchingAlgorithm ?? old.matchingAlgorithm,
                isInsensitive: payload.isInsensitive ?? old.isInsensitive,
                documentCount: old.documentCount
            )
            _storagePaths[idx] = updated
            return updated
        }
    }

    @discardableResult
    public func deleteStoragePath(id: Int) -> Bool {
        synced {
            let before = _storagePaths.count
            _storagePaths.removeAll { $0.id == id }
            guard _storagePaths.count < before else { return false }
            _documents = _documents.map { doc in
                doc.storagePath == id ? replacing(doc, storagePath: .some(nil)) : doc
            }
            return true
        }
    }

    @discardableResult
    public func createCustomField(_ payload: TaxonomyPayload) -> CustomField {
        synced {
            let id = (_customFields.map { $0.id }.max() ?? 0) + 1
            let item = CustomField(
                id: id,
                name: payload.name ?? "Neues Feld",
                dataType: payload.dataType ?? .string,
                extraData: payload.extraData,
                documentCount: 0
            )
            _customFields.append(item)
            _customFields.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return item
        }
    }

    @discardableResult
    public func updateCustomField(id: Int, _ payload: TaxonomyPayload) -> CustomField? {
        synced {
            guard let idx = _customFields.firstIndex(where: { $0.id == id }) else { return nil }
            let old = _customFields[idx]
            let updated = CustomField(
                id: old.id,
                name: payload.name ?? old.name,
                dataType: payload.dataType ?? old.dataType,
                extraData: payload.extraData ?? old.extraData,
                documentCount: old.documentCount
            )
            _customFields[idx] = updated
            return updated
        }
    }

    @discardableResult
    public func deleteCustomField(id: Int) -> Bool {
        synced {
            let before = _customFields.count
            _customFields.removeAll { $0.id == id }
            guard _customFields.count < before else { return false }
            _documents = _documents.map { doc in
                guard let cfs = doc.customFields, cfs.contains(where: { $0.field == id }) else { return doc }
                return replacing(doc, customFields: .some(cfs.filter { $0.field != id }))
            }
            return true
        }
    }

    // MARK: - Saved Views CRUD

    @discardableResult
    public func createSavedView(_ payload: SavedViewPayload) -> SavedView {
        synced {
            let id = (_savedViews.map { $0.id }.max() ?? 100) + 1
            let iconVal: String?
            if case .value(let v) = payload.icon { iconVal = v } else { iconVal = nil }
            let sortFieldVal: String?
            if case .value(let v) = payload.sortField { sortFieldVal = v } else { sortFieldVal = "created" }
            let pageSizeVal: Int?
            if case .value(let v) = payload.pageSize { pageSizeVal = v } else { pageSizeVal = nil }
            let displayModeVal: String?
            if case .value(let v) = payload.displayMode { displayModeVal = v } else { displayModeVal = nil }

            let view = SavedView(
                id: id,
                name: payload.name ?? "Neue Ansicht",
                icon: iconVal,
                showOnDashboard: payload.showOnDashboard ?? false,
                showInSidebar: payload.showInSidebar ?? true,
                sortField: sortFieldVal,
                sortReverse: payload.sortReverse ?? true,
                filterRules: payload.filterRules ?? [],
                pageSize: pageSizeVal,
                displayMode: displayModeVal
            )
            _savedViews.append(view)
            return view
        }
    }

    @discardableResult
    public func updateSavedView(id: Int, _ payload: SavedViewPayload) -> SavedView? {
        synced {
            guard let idx = _savedViews.firstIndex(where: { $0.id == id }) else { return nil }
            let old = _savedViews[idx]
            let newIcon: String?
            switch payload.icon {
            case .unchanged: newIcon = old.icon
            case .value(let v): newIcon = v
            case .null: newIcon = nil
            }
            let newSortField: String?
            switch payload.sortField {
            case .unchanged: newSortField = old.sortField
            case .value(let v): newSortField = v
            case .null: newSortField = nil
            }
            let newPageSize: Int?
            switch payload.pageSize {
            case .unchanged: newPageSize = old.pageSize
            case .value(let v): newPageSize = v
            case .null: newPageSize = nil
            }
            let newDisplayMode: String?
            switch payload.displayMode {
            case .unchanged: newDisplayMode = old.displayMode
            case .value(let v): newDisplayMode = v
            case .null: newDisplayMode = nil
            }

            let updated = SavedView(
                id: old.id,
                name: payload.name ?? old.name,
                icon: newIcon,
                showOnDashboard: payload.showOnDashboard ?? old.showOnDashboard,
                showInSidebar: payload.showInSidebar ?? old.showInSidebar,
                sortField: newSortField,
                sortReverse: payload.sortReverse ?? old.sortReverse,
                filterRules: payload.filterRules ?? old.filterRules,
                pageSize: newPageSize,
                displayMode: newDisplayMode
            )
            _savedViews[idx] = updated
            return updated
        }
    }

    @discardableResult
    public func deleteSavedView(id: Int) -> Bool {
        synced {
            let before = _savedViews.count
            _savedViews.removeAll { $0.id == id }
            return _savedViews.count < before
        }
    }

    // MARK: - Share Links CRUD

    public func shareLinks(for documentId: Int) -> [ShareLink] {
        synced {
            _shareLinks.filter { $0.document == documentId }
        }
    }

    @discardableResult
    public func createShareLink(
        documentId: Int,
        fileVersion: ShareLinkFileVersion = .archive,
        expiration: Date? = nil
    ) -> ShareLink {
        synced {
            let id = nextShareLinkId
            nextShareLinkId += 1
            let nowISO = DateFormatting.formatISO8601(Date())
            let docTitle = _documents.first(where: { $0.id == documentId })?.displayTitle
            let slug = "demo-\(documentId)-\(String(UUID().uuidString.prefix(8)).lowercased())"
            let link = ShareLink(
                id: id,
                created: nowISO,
                expiration: expiration.map { DateFormatting.formatISO8601($0) },
                slug: slug,
                document: documentId,
                documentTitle: docTitle,
                fileVersion: fileVersion
            )
            _shareLinks.insert(link, at: 0)
            return link
        }
    }

    @discardableResult
    public func deleteShareLink(id: Int) -> Bool {
        synced {
            let before = _shareLinks.count
            _shareLinks.removeAll { $0.id == id }
            return _shareLinks.count < before
        }
    }

    // MARK: - Tasks

    public func taskStatusCounts() -> PaperlessTaskStatusCounts {
        synced {
            let unack = _tasks.filter { !$0.acknowledged }
            let needsAttention = unack.filter { $0.status == .failure || $0.status == .revoked }.count
            let inProgress = unack.filter { $0.status == .pending || $0.status == .started }.count
            let completed = _tasks.filter { $0.status == .success }.count
            return PaperlessTaskStatusCounts(
                all: _tasks.count,
                needsAttention: needsAttention,
                inProgress: inProgress,
                completed: completed
            )
        }
    }

    @discardableResult
    public func acknowledgeTasks(ids: [Int]) -> Int {
        synced {
            let idSet = Set(ids)
            var count = 0
            _tasks = _tasks.map { task in
                guard idSet.contains(task.id), !task.acknowledged else { return task }
                count += 1
                return acknowledging(task)
            }
            return count
        }
    }

    @discardableResult
    public func acknowledgeAllTasks() -> Int {
        synced {
            var count = 0
            _tasks = _tasks.map { task in
                guard !task.acknowledged else { return task }
                count += 1
                return acknowledging(task)
            }
            return count
        }
    }

    // MARK: - Global Search & Autocomplete

    public func searchAutocomplete(term: String, limit: Int = 10) -> [String] {
        synced {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty, limit > 0 else { return [] }

            var candidates: [String] = []
            var seen = Set<String>()

            func consider(_ word: String) {
                let clean = word.trimmingCharacters(in: .punctuationCharacters)
                let key = clean.lowercased()
                guard clean.count >= 2, key.contains(trimmed), !seen.contains(key) else { return }
                seen.insert(key)
                candidates.append(clean)
            }

            for doc in _documents {
                consider(doc.displayTitle)
                for token in doc.displayTitle.split(separator: " ") {
                    consider(String(token))
                }
            }
            for tag in _tags { consider(tag.name) }
            for corr in _correspondents { consider(corr.name) }
            for dt in _documentTypes { consider(dt.name) }
            for sp in _storagePaths { consider(sp.name) }

            candidates.sort { lhs, rhs in
                let lPrefix = lhs.lowercased().hasPrefix(trimmed)
                let rPrefix = rhs.lowercased().hasPrefix(trimmed)
                if lPrefix != rPrefix { return lPrefix }
                return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
            }
            return Array(candidates.prefix(limit))
        }
    }

    public func globalSearch(query: String) -> GlobalSearchResult {
        synced {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty else {
                return GlobalSearchResult()
            }
            let snap = snapshotLocked()
            let matchingDocs = snap.filterDocuments(
                searchText: trimmed,
                inboxOnly: false,
                savedView: nil,
                selectedTagIDs: [],
                selectedCorrespondentIDs: [],
                excludedCorrespondentIDs: [],
                selectedDocumentTypeIDs: [],
                excludedDocumentTypeIDs: [],
                sortField: "created",
                sortReverse: true
            )
            let matchingViews = _savedViews.filter { $0.name.lowercased().contains(trimmed) }
            let matchingTags = _tags.filter { $0.name.lowercased().contains(trimmed) }
            let matchingCorrs = _correspondents.filter { $0.name.lowercased().contains(trimmed) }
            let matchingTypes = _documentTypes.filter { $0.name.lowercased().contains(trimmed) }
            let matchingPaths = _storagePaths.filter {
                $0.name.lowercased().contains(trimmed) || $0.path.lowercased().contains(trimmed)
            }
            let matchingFields = _customFields.filter { $0.name.lowercased().contains(trimmed) }

            let total = matchingDocs.count + matchingViews.count + matchingTags.count
                + matchingCorrs.count + matchingTypes.count + matchingPaths.count + matchingFields.count

            return GlobalSearchResult(
                total: total,
                documents: matchingDocs,
                savedViews: matchingViews,
                tags: matchingTags,
                correspondents: matchingCorrs,
                documentTypes: matchingTypes,
                storagePaths: matchingPaths,
                customFields: matchingFields
            )
        }
    }

    // MARK: - Private Locked Helpers

    private func snapshotLocked() -> DemoDataset {
        DemoDataset(
            tags: _tags,
            correspondents: _correspondents,
            documentTypes: _documentTypes,
            savedViews: _savedViews,
            documents: _documents,
            inboxTagID: inboxTagID,
            storagePaths: _storagePaths,
            customFields: _customFields,
            trashedDocuments: _trashedDocuments,
            tasks: _tasks,
            shareLinks: _shareLinks,
            historyByDocId: _historyByDocId
        )
    }

    private func patchDocumentLocked(id: Int, patch: DocumentPatch) -> PaperlessDocument? {
        guard let idx = _documents.firstIndex(where: { $0.id == id }) else { return nil }
        let old = _documents[idx]
        var changes: [String: AnyCodableValue] = [:]

        let newTitle: String?
        switch patch.title {
        case .unchanged: newTitle = old.title
        case .value(let v):
            newTitle = v
            changes["title"] = .array([old.title.map { .string($0) } ?? .null, .string(v)])
        case .null:
            newTitle = nil
            changes["title"] = .array([old.title.map { .string($0) } ?? .null, .null])
        }

        let newCorrespondent: Int?
        switch patch.correspondent {
        case .unchanged: newCorrespondent = old.correspondent
        case .value(let v):
            newCorrespondent = v
            changes["correspondent"] = .array([old.correspondent.map { .int($0) } ?? .null, .int(v)])
        case .null:
            newCorrespondent = nil
            changes["correspondent"] = .array([old.correspondent.map { .int($0) } ?? .null, .null])
        }

        let newDocumentType: Int?
        switch patch.documentType {
        case .unchanged: newDocumentType = old.documentType
        case .value(let v):
            newDocumentType = v
            changes["document_type"] = .array([old.documentType.map { .int($0) } ?? .null, .int(v)])
        case .null:
            newDocumentType = nil
            changes["document_type"] = .array([old.documentType.map { .int($0) } ?? .null, .null])
        }

        let newStoragePath: Int?
        switch patch.storagePath {
        case .unchanged: newStoragePath = old.storagePath
        case .value(let v):
            newStoragePath = v
            changes["storage_path"] = .array([old.storagePath.map { .int($0) } ?? .null, .int(v)])
        case .null:
            newStoragePath = nil
            changes["storage_path"] = .array([old.storagePath.map { .int($0) } ?? .null, .null])
        }

        var newTags: [Int]?
        switch patch.tags {
        case .unchanged: newTags = old.tags
        case .value(let v):
            newTags = v
            changes["tags"] = .array([.array((old.tags ?? []).map { .int($0) }), .array(v.map { .int($0) })])
        case .null:
            newTags = []
            changes["tags"] = .array([.array((old.tags ?? []).map { .int($0) }), .array([])])
        }

        if case .value(true) = patch.removeInboxTags {
            let inboxIds = Set(_tags.filter { $0.isInboxTag == true }.map { $0.id })
            newTags = (newTags ?? []).filter { !inboxIds.contains($0) && $0 != inboxTagID }
        }

        let newCreated: String?
        switch patch.created {
        case .unchanged: newCreated = old.created
        case .value(let v):
            newCreated = v
            changes["created"] = .array([old.created.map { .string($0) } ?? .null, .string(v)])
        case .null:
            newCreated = nil
            changes["created"] = .array([old.created.map { .string($0) } ?? .null, .null])
        }

        let newASN: Int?
        switch patch.archiveSerialNumber {
        case .unchanged: newASN = old.archiveSerialNumber
        case .value(let v):
            newASN = v
            changes["archive_serial_number"] = .array([old.archiveSerialNumber.map { .int($0) } ?? .null, .int(v)])
        case .null:
            newASN = nil
            changes["archive_serial_number"] = .array([old.archiveSerialNumber.map { .int($0) } ?? .null, .null])
        }

        let newCustomFields: [CustomFieldInstance]?
        switch patch.customFields {
        case .unchanged: newCustomFields = old.customFields
        case .value(let v):
            newCustomFields = v
            changes["custom_fields"] = .int(v.count)
        case .null:
            newCustomFields = []
            changes["custom_fields"] = .int(0)
        }

        let newContent: String?
        switch patch.content {
        case .unchanged: newContent = old.content
        case .value(let v):
            newContent = v
            changes["content"] = .string("updated")
        case .null:
            newContent = nil
            changes["content"] = .null
        }

        let newOwner: Int?
        switch patch.owner {
        case .unchanged: newOwner = old.owner
        case .value(let v):
            newOwner = v
            changes["owner"] = .int(v)
        case .null:
            newOwner = nil
            changes["owner"] = .null
        }

        let nowISO = DateFormatting.formatISO8601(Date())
        let updated = PaperlessDocument(
            id: old.id,
            correspondent: newCorrespondent,
            documentType: newDocumentType,
            storagePath: newStoragePath,
            title: newTitle,
            content: newContent,
            tags: newTags,
            checksum: old.checksum,
            created: newCreated,
            createdDate: old.createdDate,
            modified: nowISO,
            added: old.added,
            mimeType: old.mimeType,
            originalFileName: old.originalFileName,
            archivedFileName: old.archivedFileName,
            archiveSerialNumber: newASN,
            pageCount: old.pageCount,
            notes: old.notes,
            versions: old.versions,
            customFields: newCustomFields,
            deletedAt: old.deletedAt,
            rootDocument: old.rootDocument,
            userCanChange: old.userCanChange,
            owner: newOwner
        )
        _documents[idx] = updated

        if !changes.isEmpty {
            appendHistoryLocked(docId: id, action: "update", changes: changes)
        }
        recomputeCountsLocked()
        return updated
    }

    private func moveToTrashLocked(documentIds: [Int]) -> Int {
        let idSet = Set(documentIds)
        let nowISO = DateFormatting.formatISO8601(Date())
        var moved = 0
        var remaining: [PaperlessDocument] = []

        for doc in _documents {
            if idSet.contains(doc.id) {
                let trashed = replacing(doc, deletedAt: .some(nowISO), modified: nowISO)
                _trashedDocuments.insert(trashed, at: 0)
                appendHistoryLocked(docId: doc.id, action: "delete", changes: ["deleted_at": .string(nowISO)])
                moved += 1
            } else {
                remaining.append(doc)
            }
        }
        _documents = remaining
        recomputeCountsLocked()
        return moved
    }

    private func appendHistoryLocked(docId: Int, action: String, changes: [String: AnyCodableValue]) {
        let entry = AuditLogEntry(
            id: nextHistoryId,
            timestamp: DateFormatting.formatISO8601(Date()),
            action: action,
            changes: changes,
            actor: AuditLogActor(id: 1, username: "demo")
        )
        nextHistoryId += 1
        _historyByDocId[docId, default: []].append(entry)
    }

    private func appendTaskLocked(
        taskType: String,
        taskTypeDisplay: String,
        status: PaperlessTaskStatus,
        fileName: String? = nil,
        relatedDocumentIds: [Int]? = nil,
        result: String? = nil
    ) -> PaperlessTask {
        let id = nextTaskId
        nextTaskId += 1
        let nowISO = DateFormatting.formatISO8601(Date())
        let task = PaperlessTask(
            id: id,
            taskId: "demo-task-\(id)",
            taskType: taskType,
            taskTypeDisplay: taskTypeDisplay,
            triggerSource: "web_upload",
            status: status,
            statusDisplay: status.displayLabel,
            dateCreated: nowISO,
            dateStarted: nowISO,
            dateDone: (status == .success || status == .failure || status == .revoked) ? nowISO : nil,
            durationSeconds: 0.4,
            relatedDocumentIds: relatedDocumentIds,
            acknowledged: false,
            taskFileName: fileName,
            relatedDocument: relatedDocumentIds?.first.map(String.init),
            result: result
        )
        _tasks.insert(task, at: 0)
        return task
    }

    private func recomputeCountsLocked() {
        var tagCounts: [Int: Int] = [:]
        var corrCounts: [Int: Int] = [:]
        var typeCounts: [Int: Int] = [:]
        var pathCounts: [Int: Int] = [:]
        var cfCounts: [Int: Int] = [:]

        for doc in _documents {
            for tid in doc.tags ?? [] { tagCounts[tid, default: 0] += 1 }
            if let cid = doc.correspondent { corrCounts[cid, default: 0] += 1 }
            if let dtid = doc.documentType { typeCounts[dtid, default: 0] += 1 }
            if let spid = doc.storagePath { pathCounts[spid, default: 0] += 1 }
            for cf in doc.customFields ?? [] { cfCounts[cf.field, default: 0] += 1 }
        }

        _tags = _tags.map { t in
            Tag(
                id: t.id, name: t.name, slug: t.slug, color: t.color, textColor: t.textColor,
                isInboxTag: t.isInboxTag, documentCount: tagCounts[t.id] ?? 0,
                match: t.match, matchingAlgorithm: t.matchingAlgorithm,
                isInsensitive: t.isInsensitive, parent: t.parent
            )
        }
        _correspondents = _correspondents.map { c in
            Correspondent(
                id: c.id, name: c.name, slug: c.slug, documentCount: corrCounts[c.id] ?? 0,
                match: c.match, matchingAlgorithm: c.matchingAlgorithm,
                isInsensitive: c.isInsensitive, lastCorrespondence: c.lastCorrespondence
            )
        }
        _documentTypes = _documentTypes.map { dt in
            DocumentType(
                id: dt.id, name: dt.name, slug: dt.slug, documentCount: typeCounts[dt.id] ?? 0,
                match: dt.match, matchingAlgorithm: dt.matchingAlgorithm, isInsensitive: dt.isInsensitive
            )
        }
        _storagePaths = _storagePaths.map { sp in
            StoragePath(
                id: sp.id, name: sp.name, slug: sp.slug, path: sp.path,
                match: sp.match, matchingAlgorithm: sp.matchingAlgorithm,
                isInsensitive: sp.isInsensitive, documentCount: pathCounts[sp.id] ?? 0
            )
        }
        _customFields = _customFields.map { cf in
            CustomField(
                id: cf.id, name: cf.name, dataType: cf.dataType,
                extraData: cf.extraData, documentCount: cfCounts[cf.id] ?? 0
            )
        }
    }

    /// The answer to a question for one document. Like the server it names everything: what is `nil` in the
    /// demo data is empty and not unknown.
    private func complete(_ doc: PaperlessDocument) -> PaperlessDocument {
        replacing(doc, content: doc.content ?? "", notes: doc.notes ?? [], customFields: .some(doc.customFields ?? []))
    }

    private func replacing(
        _ doc: PaperlessDocument,
        correspondent: Int?? = nil,
        documentType: Int?? = nil,
        storagePath: Int?? = nil,
        content: String? = nil,
        tags: [Int]? = nil,
        pageCount: Int? = nil,
        notes: [DocumentNote]? = nil,
        versions: [DocumentVersionInfo]?? = nil,
        customFields: [CustomFieldInstance]?? = nil,
        deletedAt: String?? = nil,
        modified: String? = nil
    ) -> PaperlessDocument {
        PaperlessDocument(
            id: doc.id,
            correspondent: correspondent ?? doc.correspondent,
            documentType: documentType ?? doc.documentType,
            storagePath: storagePath ?? doc.storagePath,
            title: doc.title,
            content: content ?? doc.content,
            tags: tags ?? doc.tags,
            checksum: doc.checksum,
            created: doc.created,
            createdDate: doc.createdDate,
            modified: modified ?? doc.modified,
            added: doc.added,
            mimeType: doc.mimeType,
            originalFileName: doc.originalFileName,
            archivedFileName: doc.archivedFileName,
            archiveSerialNumber: doc.archiveSerialNumber,
            pageCount: pageCount ?? doc.pageCount,
            notes: notes ?? doc.notes,
            versions: versions ?? doc.versions,
            customFields: customFields ?? doc.customFields,
            deletedAt: deletedAt ?? doc.deletedAt,
            rootDocument: doc.rootDocument,
            userCanChange: doc.userCanChange,
            owner: doc.owner
        )
    }

    private func acknowledging(_ task: PaperlessTask) -> PaperlessTask {
        PaperlessTask(
            id: task.id,
            taskId: task.taskId,
            taskType: task.taskType,
            taskTypeDisplay: task.taskTypeDisplay,
            triggerSource: task.triggerSource,
            triggerSourceDisplay: task.triggerSourceDisplay,
            status: task.status,
            statusDisplay: task.statusDisplay,
            dateCreated: task.dateCreated,
            dateStarted: task.dateStarted,
            dateDone: task.dateDone,
            durationSeconds: task.durationSeconds,
            waitTimeSeconds: task.waitTimeSeconds,
            inputData: task.inputData,
            resultData: task.resultData,
            relatedDocumentIds: task.relatedDocumentIds,
            acknowledged: true,
            owner: task.owner,
            taskFileName: task.taskFileName,
            relatedDocument: task.relatedDocument,
            result: task.result
        )
    }

    private func synced<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private static func slugify(_ raw: String) -> String {
        let lower = raw.lowercased()
            .replacingOccurrences(of: "ä", with: "ae")
            .replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue")
            .replacingOccurrences(of: "ß", with: "ss")
        let allowed = CharacterSet.alphanumerics
        let parts = lower.components(separatedBy: allowed.inverted).filter { !$0.isEmpty }
        return parts.joined(separator: "-")
    }
}

private extension String {
    /// Plain byte search; much faster than comparing characters in long texts.
    func containsBytes(_ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty else { return true }
        var text = self
        return text.withUTF8 { bytes in
            guard let start = bytes.baseAddress else { return false }
            return memmem(start, bytes.count, needle, needle.count) != nil
        }
    }
}
