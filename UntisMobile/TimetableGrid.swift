import SwiftUI

// MARK: - Grid with pinch-to-zoom and horizontal swiping

struct TimetableGridView: View {
    let dates: [Date]
    let periods: [PeriodDefinition]
    let entriesFor: (Date) -> [TimetableEntry]
    let isEditMode: Bool
    let showRooms: Bool
    let showSubjectColours: Bool
    @Binding var zoom: CGFloat
    let timeColumnWidth: CGFloat
    let onTap: (TimetableEntry) -> Void
    /// +1 = forward in time, -1 = backward.
    let onSwipe: (Int) -> Void
    let onRefresh: () async -> Void
    /// Dates of the previous (-1) and next (+1) page, so the pager can show them while dragging.
    let pageDates: (Int) -> [Date]
    /// Horizontal finger offset shared with the date strip.
    @Binding var dragX: CGFloat

    @State private var pinchBase: CGFloat = 1
    @State private var isPinching = false

    static let minZoom: CGFloat = 0.7
    static let maxZoom: CGFloat = 3.0
    private let baseRowHeight: CGFloat = 58

    private var rowHeight: CGFloat { baseRowHeight * zoom }
    private var totalHeight: CGFloat { rowHeight * CGFloat(periods.count) }

    var body: some View {
        GeometryReader { geometry in
            let count = CGFloat(max(dates.count, 1))
            let dayWidth = max(40, (geometry.size.width - timeColumnWidth) / count)
            let daysWidth = dayWidth * count

            ScrollView(.vertical, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    timeRail

                    // Pager: previous, current and next page side by side. The finger moves them,
                    // like the Android pager; the time rail stays put.
                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 0) {
                            ForEach([-1, 0, 1], id: \.self) { offset in
                                daysRow(pageDates(offset), dayWidth: dayWidth)
                                    .frame(width: daysWidth, height: totalHeight, alignment: .topLeading)
                            }
                        }
                        .offset(x: -daysWidth + dragX)
                    }
                    .frame(width: daysWidth, height: totalHeight, alignment: .topLeading)
                    .clipped()
                }
                .frame(height: totalHeight, alignment: .top)
                .background(UntisPalette.timegridBackground)
            }
            .refreshable { await onRefresh() }
            .simultaneousGesture(pinchGesture)
            .pagerSwipe(dragX: $dragX, pageWidth: daysWidth, onSwipe: onSwipe)
        }
        .background(UntisPalette.timegridBackground)
    }

    private func daysRow(_ rowDates: [Date], dayWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(rowDates, id: \.self) { date in
                DayColumnView(
                    entries: entriesFor(date),
                    rowCount: periods.count,
                    rowHeight: rowHeight,
                    width: dayWidth,
                    zoom: zoom,
                    showRooms: showRooms,
                    showSubjectColours: showSubjectColours,
                    onTap: onTap
                )
                .frame(width: dayWidth, height: totalHeight, alignment: .topLeading)
            }
        }
    }

    private var timeRail: some View {
        VStack(spacing: 0) {
            ForEach(periods) { period in
                PeriodTimeCell(period: period, zoom: zoom)
                    .frame(width: timeColumnWidth, height: rowHeight)
            }
        }
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if !isPinching {
                    isPinching = true
                    pinchBase = zoom
                }
                zoom = min(max(pinchBase * value, Self.minZoom), Self.maxZoom)
            }
            .onEnded { _ in
                isPinching = false
            }
    }
}

// MARK: - Finger-following pager swipe (shared by the grid and the date strip)

struct PagerSwipeModifier: ViewModifier {
    @Binding var dragX: CGFloat
    let pageWidth: CGFloat
    let onSwipe: (Int) -> Void

    @State private var isHorizontal: Bool?

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    if isHorizontal == nil {
                        isHorizontal = abs(value.translation.width) > abs(value.translation.height)
                    }
                    if isHorizontal == true { dragX = value.translation.width }
                }
                .onEnded { value in
                    let horizontal = isHorizontal == true
                    isHorizontal = nil
                    guard horizontal else {
                        dragX = 0
                        return
                    }

                    let distance = value.translation.width
                    let projected = value.predictedEndTranslation.width
                    let commits = abs(distance) > pageWidth * 0.25 || abs(projected) > pageWidth * 0.6
                    guard commits, pageWidth > 0 else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dragX = 0 }
                        return
                    }

                    let step = distance < 0 ? 1 : -1
                    withAnimation(.easeOut(duration: 0.2)) { dragX = CGFloat(-step) * pageWidth }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) {
                            onSwipe(step)
                            dragX = 0
                        }
                    }
                }
        )
    }
}

extension View {
    func pagerSwipe(dragX: Binding<CGFloat>, pageWidth: CGFloat, onSwipe: @escaping (Int) -> Void) -> some View {
        modifier(PagerSwipeModifier(dragX: dragX, pageWidth: pageWidth, onSwipe: onSwipe))
    }
}

// MARK: - One day column

private struct DayColumnView: View {
    let entries: [TimetableEntry]
    let rowCount: Int
    let rowHeight: CGFloat
    let width: CGFloat
    let zoom: CGFloat
    let showRooms: Bool
    let showSubjectColours: Bool
    let onTap: (TimetableEntry) -> Void

    var body: some View {
        let positioned = EntryLayout.position(entries)

        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<rowCount, id: \.self) { _ in
                    Color.clear
                        .frame(height: rowHeight)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(UntisPalette.gridLine).frame(height: 0.65)
                        }
                }
            }

            ForEach(positioned) { item in
                let columnWidth = width / CGFloat(max(item.columns, 1))
                let blockHeight = rowHeight * CGFloat(item.entry.span)

                LessonBlockView(
                    entry: item.entry,
                    size: CGSize(width: columnWidth, height: blockHeight),
                    zoom: zoom,
                    showRooms: showRooms,
                    showSubjectColours: showSubjectColours
                )
                .frame(width: columnWidth, height: blockHeight)
                .contentShape(Rectangle())
                .onTapGesture { onTap(item.entry) }
                .offset(x: columnWidth * CGFloat(item.column), y: rowHeight * CGFloat(item.entry.startRow))
            }
        }
        .frame(width: width, alignment: .topLeading)
        .overlay(alignment: .trailing) {
            Rectangle().fill(UntisPalette.gridLine).frame(width: 0.65)
        }
    }
}

// MARK: - Period label on the left

struct PeriodTimeCell: View {
    let period: PeriodDefinition
    let zoom: CGFloat

    private var scale: CGFloat { min(max(zoom, 0.9), 1.3) }

    var body: some View {
        // Start time at the top of the period, end time at the bottom.
        VStack(spacing: 0) {
            Text(period.startTime)
            Spacer(minLength: 0)
            Text(period.endTime)
        }
        .font(.system(size: 12.5 * scale, weight: .medium))
        .foregroundStyle(UntisPalette.text)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(UntisPalette.timegridBackground)
    }
}

// MARK: - Lesson badge

/// Badge layout, top to bottom: teacher, subject, room.
/// - A single period shows the room only once the grid is zoomed in far enough for the text to fit.
/// - A double (or longer) period always shows the room, at any zoom level.
struct LessonBlockView: View {
    let entry: TimetableEntry
    /// Size of the badge on screen; text shrinks in narrow columns and lines drop out when they do not fit.
    let size: CGSize
    let zoom: CGFloat
    let showRooms: Bool
    let showSubjectColours: Bool

    /// Single periods reveal the room from this zoom level on.
    static let roomZoomThreshold: CGFloat = 1.3

    private var zoomScale: CGFloat { min(max(zoom, 0.85), 1.6) }
    /// 1 in a wide column, down to 0.6 in a narrow one (week view).
    private var widthScale: CGFloat { min(1, max(0.6, (size.width - 26) / 72)) }
    private var fontSize: CGFloat { 14 * zoomScale * widthScale }
    private var lineHeight: CGFloat { fontSize * 1.22 }
    private var fittingLines: Int { max(1, Int((size.height - 14) / lineHeight)) }
    private var isCancelled: Bool { entry.status == .cancelled }

    private var showsRoom: Bool {
        guard showRooms, !entry.room.isEmpty, fittingLines >= 3 else { return false }
        return entry.span >= 2 || zoom >= Self.roomZoomThreshold
    }

    private var primaryText: Color {
        switch entry.status {
        case .normal: return UntisPalette.lessonTitle
        case .cancelled: return UntisPalette.cancelledText
        default: return UntisPalette.title
        }
    }

    private var secondaryText: Color {
        switch entry.status {
        case .normal: return UntisPalette.lessonSubtitle
        case .cancelled: return UntisPalette.cancelledText.opacity(0.85)
        default: return UntisPalette.title.opacity(0.8)
        }
    }

    var body: some View {
        if entry.isPlaceholder {
            EmptySlotView()
        } else if entry.isHidden {
            HiddenSlotView()
        } else {
            card
        }
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let accent = entry.status.accent
        let isNormal = entry.status == .normal

        return VStack(alignment: .leading, spacing: 0) {
            // Top to bottom: teacher, subject, room. With little space the subject stays and the rest drops out.
            if fittingLines >= 2, !entry.teacher.isEmpty { teacherLine }
            subjectLine
            if showsRoom { roomLine }
            Spacer(minLength: 0)
        }
        .padding(.leading, 11 + 6 * widthScale)
        .padding(.trailing, 5)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(entry.status.fill)
        .overlay {
            if isCancelled {
                DiagonalHatch(spacing: 7)
                    .stroke(UntisPalette.cancelledBorder.opacity(0.22), lineWidth: 0.8)
                    .clipShape(shape)
            }
        }
        .overlay(alignment: .leading) {
            // Inset rounded bar on the left edge, like the Untis app.
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(isNormal ? UntisPalette.lessonBar : accent)
                .frame(width: 4)
                .padding(.vertical, 6)
                .padding(.leading, 6)
        }
        .overlay(alignment: .topTrailing) {
            statusIcon
        }
        .overlay(alignment: .bottomTrailing) {
            // Small "i" badge when the period has notes.
            if !entry.infoText.isEmpty, entry.status == .normal, size.height >= lineHeight * 3 {
                UntisIcon(asset: "untis_ic_info_filled", symbol: "info.circle.fill")
                    .foregroundStyle(Color.white.opacity(0.85))
                    .frame(width: 14, height: 14)
                    .padding(4)
                    .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(4)
            }
        }
        .clipShape(shape)
        .overlay {
            // Exams, cancellations and changes get a clear outline; regular lessons a hairline.
            shape.strokeBorder(isNormal ? UntisPalette.lessonBorder : accent, lineWidth: isNormal ? 0.65 : 1.6)
        }
        .padding(1)
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch entry.status {
        case .exam:
            UntisIcon(asset: "untis_ic_exam", symbol: "doc.text")
                .frame(width: 9 * zoomScale, height: 9 * zoomScale)
                .foregroundStyle(entry.status.accent)
                .padding(3)
        case .cancelled:
            UntisIcon(asset: "untis_ic_cancel_lesson", symbol: "xmark.circle")
                .frame(width: 9 * zoomScale, height: 9 * zoomScale)
                .foregroundStyle(entry.status.accent)
                .padding(3)
        default:
            EmptyView()
        }
    }

    // MARK: Lines

    private var teacherLine: some View {
        HStack(spacing: 3) {
            Text(entry.teacher.isEmpty ? "—" : entry.teacher)
                .font(.system(size: fontSize, weight: .bold))
                .strikethrough(isCancelled)
                .foregroundStyle(primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if entry.status == .substitution, !entry.originalTeacher.isEmpty, entry.originalTeacher != entry.teacher {
                Text(entry.originalTeacher)
                    .font(.system(size: fontSize * 0.55, weight: .regular))
                    .strikethrough()
                    .foregroundStyle(secondaryText.opacity(0.7))
                    .lineLimit(1)
            }
        }
    }

    private var subjectLine: some View {
        HStack(spacing: 3) {
            Text(entry.subject.isEmpty ? "—" : entry.subject)
                .font(.system(size: fontSize, weight: .regular))
                .strikethrough(isCancelled)
                .foregroundStyle(primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            if entry.status == .substitution, !entry.originalSubject.isEmpty, entry.originalSubject != entry.subject {
                Text(entry.originalSubject)
                    .font(.system(size: fontSize * 0.55, weight: .regular))
                    .strikethrough()
                    .foregroundStyle(secondaryText.opacity(0.7))
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var roomLine: some View {
        if entry.status == .roomChange {
            HStack(spacing: 3) {
                Text(entry.room)
                    .font(.system(size: fontSize * 0.85, weight: .bold))
                    .foregroundStyle(Color.black.opacity(0.88))
                    .lineLimit(1)
                    .padding(.horizontal, 3)
                    .background(UntisPalette.changeBorder, in: RoundedRectangle(cornerRadius: 2))
                if !entry.originalRoom.isEmpty, entry.originalRoom != entry.room {
                    Text(entry.originalRoom)
                        .font(.system(size: fontSize * 0.55, weight: .regular))
                        .strikethrough()
                        .foregroundStyle(secondaryText.opacity(0.7))
                        .lineLimit(1)
                }
            }
        } else {
            Text(entry.room)
                .font(.system(size: fontSize, weight: .regular))
                .strikethrough(isCancelled)
                .foregroundStyle(primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

// MARK: - Hatch pattern for cancelled lessons

struct DiagonalHatch: Shape {
    var spacing: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = -rect.height
        while x < rect.width {
            path.move(to: CGPoint(x: x, y: rect.height))
            path.addLine(to: CGPoint(x: x + rect.height, y: 0))
            x += spacing
        }
        return path
    }
}

// MARK: - Edit-mode placeholders (offline demo only)

struct EmptySlotView: View {
    var body: some View {
        VStack(spacing: 4) {
            Text("+")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(UntisPalette.brand.opacity(0.7))
            Text("Add")
                .font(.system(size: 7, weight: .medium))
                .foregroundStyle(UntisPalette.subtitle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(UntisPalette.surface.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(UntisPalette.brand.opacity(0.22), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
        }
        .padding(1.5)
    }
}

struct HiddenSlotView: View {
    var body: some View {
        VStack(spacing: 4) {
            UntisIcon(asset: "untis_ic_eye_off", symbol: "eye.slash")
                .frame(width: 14, height: 14)
                .foregroundStyle(UntisPalette.subtitle)
            Text("Hidden")
                .font(.system(size: 7, weight: .medium))
                .foregroundStyle(UntisPalette.subtitle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(UntisPalette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(UntisPalette.separator, style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
        }
        .padding(1.5)
    }
}
