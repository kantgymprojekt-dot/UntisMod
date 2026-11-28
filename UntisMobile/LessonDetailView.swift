import SwiftUI

// MARK: - Period detail, laid out like the Untis app
//
// close button + "Wed | 02.12.26" / "11:30 - 13:05" → tabs (only when several periods run at the same time)
// → class / subject / room / teacher → divider → rows that only appear when there is something to show
// (Exam, Substitution text, Notes for students)

struct LessonDetailView: View {
    /// All periods that run at the same time as the tapped one (including it).
    let group: [TimetableEntry]
    let showRooms: Bool
    let onClose: () -> Void

    @State private var selection: Int
    @State private var expanded: Set<String> = []

    /// `common_absent` in the Android resources.
    private let cancelledRed = Color(hex: "#F44336")
    private let primary = Color(hex: "#E6EAEE")

    init(group: [TimetableEntry], selected: Int, showRooms: Bool, onClose: @escaping () -> Void) {
        self.group = group
        self.showRooms = showRooms
        self.onClose = onClose
        _selection = State(initialValue: min(max(selected, 0), max(group.count - 1, 0)))
    }

    private var entry: TimetableEntry { group[min(selection, group.count - 1)] }

    private var subjectTitle: String {
        entry.subject.isEmpty ? (entry.subjectLong.isEmpty ? "—" : entry.subjectLong) : entry.subject
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            if group.count > 1 { tabs }

            summary

            if entry.status == .cancelled {
                Text("Cancelled")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(cancelledRed)
            }

            Rectangle().fill(UntisPalette.separator).frame(height: 0.7)

            ScrollView {
                VStack(spacing: 0) {
                    if (entry.status == .substitution || entry.status == .roomChange), !entry.changeText.isEmpty {
                        detailRow(id: "change", icon: "untis_ic_my_timetable", title: "Substitution text", text: entry.changeText)
                    }
                    if entry.status == .exam {
                        detailRow(id: "exam", icon: "untis_ic_exam", title: "Exam", text: entry.subjectLong.isEmpty ? entry.subject : entry.subjectLong)
                    }
                    if !entry.infoText.isEmpty {
                        detailRow(id: "info", icon: "untis_ic_notes", title: "Notes for students", text: entry.infoText)
                    }
                }
                .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(UntisPalette.surface.ignoresSafeArea())
    }

    // MARK: Header (round close button, centred date and time)

    private var header: some View {
        ZStack {
            VStack(spacing: 3) {
                Text(UntisFormat.detailDate.string(from: entry.date))
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(UntisPalette.subtitle.opacity(0.95))
                if !entry.startTime.isEmpty {
                    Text("\(entry.startTime) - \(entry.endTime)")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(UntisPalette.subtitle)
                }
            }

            HStack {
                Button(action: onClose) {
                    UntisIcon(asset: "untis_ic_cancel", symbol: "xmark")
                        .foregroundStyle(UntisPalette.navigationTint)
                        .frame(width: 24, height: 24)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .background(UntisPalette.surface)
    }

    // MARK: Tabs – one per period that runs at the same time

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 28) {
                ForEach(group.indices, id: \.self) { index in
                    Button {
                        selection = index
                        expanded = []
                    } label: {
                        VStack(spacing: 10) {
                            Text(tabTitle(group[index]))
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(index == selection ? Color.white : Color.white.opacity(0.62))
                            Rectangle()
                                .fill(index == selection ? Color.white : Color.clear)
                                .frame(height: 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
        }
        .background(UntisPalette.tabBarBackground)
    }

    private func tabTitle(_ item: TimetableEntry) -> String {
        item.subject.isEmpty ? (item.subjectLong.isEmpty ? "—" : item.subjectLong) : item.subject
    }

    // MARK: Summary: class, subject, room, teacher – one per line

    private var summary: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !entry.classNames.isEmpty {
                Text(entry.classNames)
                    .font(.system(size: 26, weight: .medium))
            }
            Text(subjectTitle)
                .font(.system(size: 26, weight: .medium))
                .strikethrough(entry.status == .cancelled)
            if showRooms, !entry.room.isEmpty {
                line(entry.room, original: entry.originalRoom)
            }
            if !entry.teacher.isEmpty {
                line(entry.teacher, original: entry.originalTeacher)
            }
        }
        .foregroundStyle(primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UntisPalette.surface)
    }

    private func line(_ text: String, original: String) -> some View {
        HStack(spacing: 10) {
            Text(text).font(.system(size: 21, weight: .regular))
            if !original.isEmpty, original != text {
                Text(original)
                    .font(.system(size: 17))
                    .strikethrough()
                    .foregroundStyle(UntisPalette.subtitle)
            }
        }
    }

    // MARK: Rows (icon · title / subtitle · chevron) – tap to show the full text

    private func detailRow(id: String, icon: String, title: String, text: String) -> some View {
        let isOpen = expanded.contains(id)

        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                if isOpen { expanded.remove(id) } else { expanded.insert(id) }
            }
        } label: {
            HStack(alignment: .center, spacing: 0) {
                UntisIcon(asset: icon, symbol: "circle")
                    .foregroundStyle(UntisPalette.navigationTint)
                    .frame(width: 28, height: 28)
                    .padding(.horizontal, 16)

                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(primary)
                    Text(text)
                        .font(.system(size: 20))
                        .foregroundStyle(UntisPalette.subtitle)
                        .lineLimit(isOpen ? nil : 1)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                UntisIcon(asset: "untis_ic_arrow_right", symbol: "chevron.right")
                    .foregroundStyle(UntisPalette.navigationTint)
                    .frame(width: 22, height: 22)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .padding(.horizontal, 16)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private extension TimetableEntry {
    /// "Ol → Mü" style summary of what was replaced.
    var changeText: String {
        var parts: [String] = []
        if !originalTeacher.isEmpty, originalTeacher != teacher { parts.append("\(originalTeacher) → \(teacher)") }
        if !originalSubject.isEmpty, originalSubject != subject { parts.append("\(originalSubject) → \(subject)") }
        if !originalRoom.isEmpty, originalRoom != room { parts.append("\(originalRoom) → \(room)") }
        return parts.joined(separator: "\n")
    }
}
