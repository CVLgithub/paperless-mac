import Foundation

public struct DocumentTimeGroup: Equatable {
    public enum Key: String, Equatable {
        case today
        case week
        case older
        case all
    }

    public let key: Key
    public let label: String
    public let documents: [PaperlessDocument]

    public init(key: Key, label: String, documents: [PaperlessDocument]) {
        self.key = key
        self.label = label
        self.documents = documents
    }
}

/// Port of `redesign-document-groups.ts`.
public enum DocumentGrouper {
    private static let dateSortFields: Set<String> = ["created", "added", "modified", "created_date"]

    public static func isDateSortField(_ sortField: String?) -> Bool {
        guard let sortField = sortField, !sortField.isEmpty else { return true }
        let clean = sortField.hasPrefix("-") ? String(sortField.dropFirst()) : sortField
        return dateSortFields.contains(clean)
    }

    public static func groupByRecency(
        documents: [PaperlessDocument],
        sortField: String?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [DocumentTimeGroup] {
        guard !documents.isEmpty else { return [] }
        guard isDateSortField(sortField) else {
            return [DocumentTimeGroup(key: .all, label: "", documents: documents)]
        }

        let startOfToday = calendar.startOfDay(for: now)
        let startOfWeek = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday.addingTimeInterval(-6 * 86400)

        var todayDocs: [PaperlessDocument] = []
        var weekDocs: [PaperlessDocument] = []
        var olderDocs: [PaperlessDocument] = []

        for doc in documents {
            let raw = doc.added ?? doc.created ?? doc.createdDate
            let date = DateFormatting.parsePaperlessDate(raw)
            if let date = date, date >= startOfToday {
                todayDocs.append(doc)
            } else if let date = date, date >= startOfWeek {
                weekDocs.append(doc)
            } else {
                olderDocs.append(doc)
            }
        }

        var groups: [DocumentTimeGroup] = []
        if !todayDocs.isEmpty {
            groups.append(DocumentTimeGroup(key: .today, label: "Heute hinzugefügt", documents: todayDocs))
        }
        if !weekDocs.isEmpty {
            groups.append(DocumentTimeGroup(key: .week, label: "Diese Woche", documents: weekDocs))
        }
        if !olderDocs.isEmpty {
            groups.append(DocumentTimeGroup(key: .older, label: "Älter", documents: olderDocs))
        }
        return groups
    }
}
