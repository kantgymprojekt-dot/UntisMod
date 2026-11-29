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
                // Untis shows no made-up "Substitution text" row; the change is already in the summary
                // ("Ol | Klu"), and a substitution text from the school arrives with the notes.
                VStack(spacing: 0) {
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
            VStack(spacing: 2) {
                Text(UntisFormat.detailDate.string(from: entry.date))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(UntisPalette.text)
                if !entry.startTime.isEmpty {
                    // Untis drops the leading zero of the hour: "9:40 - 10:25".
                    Text("\(UntisFormat.shortClock(entry.startTime)) - \(UntisFormat.shortClock(entry.endTime))")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(UntisPalette.subtitle)
                }
            }

            HStack {
                Button(action: onClose) {
                    UntisIcon(asset: "untis_ic_cancel", symbol: "xmark")
                        .foregroundStyle(UntisPalette.navigationTint)
                        .frame(width: 20, height: 20)
                        .frame(width: 40, height: 40)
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
            HStack(spacing: 4) {
                ForEach(group.indices, id: \.self) { index in
                    Button {
                        selection = index
                        expanded = []
                    } label: {
                        // Untis: bold label, the underline as wide as the padded tab.
                        VStack(spacing: 9) {
                            Text(tabTitle(group[index]))
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(index == selection ? Color.white : Color.white.opacity(0.6))
                                .padding(.horizontal, 8)
                            Rectangle()
                                .fill(index == selection ? Color.white : Color.clear)
                                .frame(height: 2.5)
                        }
                        .fixedSize()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 11)
        }
        .background(UntisPalette.tabBarBackground)
    }

    private func tabTitle(_ item: TimetableEntry) -> String {
        item.subject.isEmpty ? (item.subjectLong.isEmpty ? "—" : item.subjectLong) : item.subject
    }

    // MARK: Summary: class, subject, room, teacher – one per line

    private var summary: some View {
        // Untis: class and subject a little larger, room and teacher below; all regular weight.
        VStack(alignment: .leading, spacing: 8) {
            if !entry.classNames.isEmpty {
                Text(entry.classNames.replacingOccurrences(of: ", ", with: ","))
                    .font(.system(size: 18, weight: .regular))
            }
            line(subjectTitle, original: entry.originalSubject, size: 18)
                .strikethrough(entry.status == .cancelled)
            if showRooms, !entry.room.isEmpty {
                line(entry.room, original: entry.originalRoom, size: 15)
            }
            if !entry.teacher.isEmpty {
                line(entry.teacher, original: entry.originalTeacher, size: 15)
            }
        }
        .foregroundStyle(primary)
        .padding(.horizontal, 14)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UntisPalette.surface)
    }

    /// A changed value reads "Ol | Klu" in Untis: the replaced one struck through first, then the new one.
    @ViewBuilder
    private func line(_ text: String, original: String, size: CGFloat) -> some View {
        if !original.isEmpty, original != text {
            (Text(original).strikethrough().foregroundColor(UntisPalette.subtitle)
                + Text(" | ").foregroundColor(UntisPalette.subtitle)
                + Text(text))
                .font(.system(size: size, weight: .regular))
        } else {
            Text(text).font(.system(size: size, weight: .regular))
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
