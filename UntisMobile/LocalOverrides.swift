import Foundation

// MARK: - Local test changes on top of the school's timetable
//
// For trying out how cancellations, substitutions, exams … look in the app. Changes are stored only on this
// device (UserDefaults), survive a restart, and never leave it. They are kept per timetable (school + class/teacher).

struct LocalOverride: Codable, Identifiable, Equatable {
    var id: String
    var dateKey: Int
    var row: Int
    /// `true` blanks the slot (the lesson was deleted in Edit Mode).
    var isRemoved: Bool
    var lesson: Lesson
}

final class LocalOverrideStore: ObservableObject {
    @Published private(set) var all: [String: [LocalOverride]] = [:]

    private static let storageKey = "untis.mobile.localOverrides.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let stored = try? JSONDecoder().decode([String: [LocalOverride]].self, from: data) {
            all = stored
        }
    }

    func overrides(scope: String) -> [LocalOverride] {
        all[scope] ?? []
    }

    func hasOverrides(scope: String) -> Bool {
        !(all[scope] ?? []).isEmpty
    }

    func set(_ lesson: Lesson, dateKey: Int, row: Int, removed: Bool = false, scope: String) {
        var list = (all[scope] ?? []).filter { !($0.dateKey == dateKey && $0.row == row) }
        list.append(LocalOverride(id: "\(dateKey)-\(row)", dateKey: dateKey, row: row, isRemoved: removed, lesson: lesson))
        all[scope] = list
        save()
    }

    func clear(scope: String) {
        all[scope] = nil
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

enum OverrideApplier {
    /// Applies the local changes to one day of live entries. Entries are split into single periods first so
    /// every period can be changed on its own, then identical neighbours are merged again for display.
    static func apply(
        to entries: [TimetableEntry],
        date: Date,
        periods: [PeriodDefinition],
        overrides: [LocalOverride],
        isEditMode: Bool,
        showCancelled: Bool
    ) -> [TimetableEntry] {
        let day = UntisCalendar.startOfDay(date)
        let dayKey = UntisCalendar.key(day)
        var byRow: [Int: LocalOverride] = [:]
        for item in overrides where item.dateKey == dayKey { byRow[item.row] = item }

        // 1. split into single periods
        var singles: [TimetableEntry] = []
        for entry in entries {
            let upper = min(entry.endRow, periods.count)
            guard entry.startRow < upper else { continue }
            for row in entry.startRow..<upper {
                var part = entry
                part.id = "\(entry.id)#\(row)"
                part.startRow = row
                part.span = 1
                part.startTime = periods[row].startTime
                part.endTime = periods[row].endTime
                singles.append(part)
            }
        }

        // 2. drop what is overridden, hide cancelled periods if asked
        var result = singles.filter { byRow[$0.startRow] == nil }
        if !isEditMode && !showCancelled {
            result = result.filter { $0.status != .cancelled }
        }

        // 3. insert the changed periods
        for (row, item) in byRow where row < periods.count {
            if item.isRemoved { continue }
            let lesson = item.lesson
            let hidden = lesson.isHiddenFromTimetable || (lesson.status == .cancelled && !showCancelled)
            if hidden && !isEditMode { continue }

            var entry = TimetableEntry(id: "local-\(item.id)", date: day, startRow: row)
            entry.subject = lesson.subject
            entry.teacher = lesson.teacher
            entry.room = lesson.room
            entry.status = lesson.status
            entry.originalSubject = lesson.originalSubject
            entry.originalTeacher = lesson.originalTeacher
            entry.originalRoom = lesson.originalRoom
            entry.infoText = lesson.infoText
            entry.startTime = periods[row].startTime
            entry.endTime = periods[row].endTime
            entry.colorHex = lesson.subjectColorHex
            entry.isHidden = hidden
            // Keep what the editor does not change from the lesson it replaces (classes, groups, line order,
            // server icons), so the card looks unchanged. The server layout is not copied: the change
            // replaces every lesson of that period, so it gets the full width.
            entry.icons = EntryIcon.local(infoText: lesson.infoText)
            if let original = singles.first(where: { $0.startRow == row }) {
                entry.classNames = original.classNames
                entry.groupNames = original.groupNames
                entry.lineOrder = original.lineOrder
                entry.layoutOrder = original.layoutOrder
                entry.icons = EntryIcon.local(infoText: lesson.infoText, keeping: original.icons)
            }
            result.append(entry)
        }

        // 4. edit mode: every free period becomes a tappable slot
        if isEditMode {
            let taken = Set(result.map { $0.startRow })
            for row in periods.indices where !taken.contains(row) {
                var placeholder = TimetableEntry(id: "empty-\(dayKey)-\(row)", date: day, startRow: row)
                placeholder.startTime = periods[row].startTime
                placeholder.endTime = periods[row].endTime
                placeholder.isPlaceholder = true
                result.append(placeholder)
            }
            return result
        }
        return EntryBuilder.mergeConsecutive(result)
    }
}
