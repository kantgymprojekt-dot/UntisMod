import SwiftUI
import UIKit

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
    /// Identity of the current page; a change re-centres the pager.
    let pageKey: AnyHashable
    /// Keeps the grid and the date strip moving together.
    let pagerLink: PagerLink
    /// Decides when a card shows its classes as an extra line.
    var classLine = ClassLineRule()

    @State private var pinchBase: CGFloat = 1
    @State private var isPinching = false

    static let minZoom: CGFloat = 0.7
    static let maxZoom: CGFloat = 3.0
    /// Vertical scale at zoom 1: a 45-minute period is about 65 pt, like the Untis app. Breaks show as gaps.
    static let pointsPerMinute: CGFloat = 1.45
    /// Space above the first period and below the last one (the tab bar inset comes from the safe area).
    private static let topInset: CGFloat = 12
    private static let bottomInset: CGFloat = 20

    private var axis: TimeAxis {
        TimeAxis(periods: periods, pointsPerMinute: Double(Self.pointsPerMinute * zoom))
    }

    var body: some View {
        GeometryReader { geometry in
            let axis = self.axis
            let gridHeight = CGFloat(axis.totalHeight)
            let count = CGFloat(max(dates.count, 1))
            let dayWidth = max(40, (geometry.size.width - timeColumnWidth) / count)
            let daysWidth = dayWidth * count

            ScrollView(.vertical, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    timeRail(axis)
                        .frame(width: timeColumnWidth, height: gridHeight, alignment: .topLeading)

                    // Native pager: previous, current and next page. The time rail stays put.
                    HorizontalPager(pageKey: pageKey, link: pagerLink, onCommit: onSwipe) { offset in
                        daysRow(pageDates(offset), dayWidth: dayWidth, axis: axis)
                            .frame(width: daysWidth, height: gridHeight, alignment: .topLeading)
                    }
                    .frame(width: daysWidth, height: gridHeight)
                }
                .frame(height: gridHeight, alignment: .top)
                .padding(.top, Self.topInset)
                .padding(.bottom, Self.bottomInset)
                .background(UntisPalette.timegridBackground)
            }
            .refreshable { await onRefresh() }
            .simultaneousGesture(pinchGesture)
        }
        .background(UntisPalette.timegridBackground)
    }

    private func daysRow(_ rowDates: [Date], dayWidth: CGFloat, axis: TimeAxis) -> some View {
        HStack(spacing: 0) {
            ForEach(rowDates, id: \.self) { date in
                DayColumnView(
                    date: date,
                    entries: entriesFor(date),
                    axis: axis,
                    width: dayWidth,
                    zoom: zoom,
                    showRooms: showRooms,
                    showSubjectColours: showSubjectColours,
                    classLine: classLine,
                    onTap: onTap
                )
                .frame(width: dayWidth, height: CGFloat(axis.totalHeight), alignment: .topLeading)
            }
        }
    }

    /// Start time at the top of each period, end time at its bottom, on the same scale as the cards.
    /// When one period ends exactly when the next starts, the time is shown once, on the boundary.
    private func timeRail(_ axis: TimeAxis) -> some View {
        let labels = TimeRailLabel.make(periods: periods, axis: axis, labelHeight: TimeRailLabel.height(zoom: zoom))
        return ZStack(alignment: .topLeading) {
            ForEach(labels) { label in
                TimeRailLabel.label(label.text, zoom: zoom)
                    .frame(width: timeColumnWidth, height: TimeRailLabel.height(zoom: zoom), alignment: .leading)
                    .offset(y: label.top)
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

// MARK: - Native horizontal pager (shared by the grid and the date strip)
//
// A paging UIScrollView with three pages: previous, current, next. UIKit does the finger tracking,
// the snapping and the rubber band, so a swipe never re-renders SwiftUI while the finger moves.
// Direction lock comes for free: a horizontal UIScrollView inside the vertical grid ScrollView only
// takes horizontal drags, the vertical one only vertical drags.
// When a swipe settles on a side page, `onCommit` moves the selection; the new `pageKey` then
// re-centres the pager in the same update, so the switch is invisible.

/// Keeps several pagers (grid and date strip) on the same horizontal position while one is dragged.
@MainActor
final class PagerLink {
    private let views = NSHashTable<PagerScrollView>.weakObjects()

    func add(_ view: PagerScrollView) { views.add(view) }

    func follow(_ source: PagerScrollView) {
        guard source.bounds.width > 0 else { return }
        let fraction = source.contentOffset.x / source.bounds.width
        for view in views.allObjects where view !== source && view.bounds.width > 0 {
            view.isFollowing = true
            view.contentOffset = CGPoint(x: fraction * view.bounds.width, y: 0)
            view.isFollowing = false
        }
    }
}

final class PagerScrollView: UIScrollView {
    let hosts: [UIHostingController<AnyView>]
    var pageKey: AnyHashable?
    /// Set while another pager moves this one, so the move is not sent back.
    var isFollowing = false
    private var lastWidth: CGFloat = 0

    override init(frame: CGRect) {
        hosts = (0..<3).map { _ in UIHostingController(rootView: AnyView(EmptyView())) }
        super.init(frame: frame)

        isPagingEnabled = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        alwaysBounceVertical = false
        isDirectionalLockEnabled = true
        delaysContentTouches = false
        scrollsToTop = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .clear
        clipsToBounds = true

        for host in hosts {
            host.view.backgroundColor = .clear
            if #available(iOS 16.4, *) { host.safeAreaRegions = [] }
            addSubview(host.view)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard size.width > 0 else { return }

        contentSize = CGSize(width: size.width * 3, height: size.height)
        for (index, host) in hosts.enumerated() {
            host.view.frame = CGRect(x: size.width * CGFloat(index), y: 0, width: size.width, height: size.height)
        }
        // New width (rotation, view mode): show the middle page again.
        if size.width != lastWidth {
            lastWidth = size.width
            recentre()
        }
    }

    func recentre() {
        guard bounds.width > 0 else { return }
        isFollowing = true
        contentOffset = CGPoint(x: bounds.width, y: 0)
        isFollowing = false
    }

    /// Page under the finger: 0 previous, 1 current, 2 next.
    var settledPage: Int {
        guard bounds.width > 0 else { return 1 }
        return Int((contentOffset.x / bounds.width).rounded())
    }
}

struct HorizontalPager<Page: View>: UIViewRepresentable {
    /// Identity of the current page (e.g. view mode + first date). A change re-centres the pager.
    let pageKey: AnyHashable
    let link: PagerLink
    /// +1 = forward in time, -1 = backward.
    let onCommit: (Int) -> Void
    /// Content of the page `offset` pages away (-1, 0, +1).
    @ViewBuilder let page: (Int) -> Page

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> PagerScrollView {
        let view = PagerScrollView(frame: .zero)
        view.delegate = context.coordinator
        link.add(view)
        return view
    }

    func updateUIView(_ view: PagerScrollView, context: Context) {
        context.coordinator.parent = self
        link.add(view)
        for (index, host) in view.hosts.enumerated() {
            host.rootView = AnyView(page(index - 1).ignoresSafeArea())
        }
        if view.pageKey != pageKey {
            view.pageKey = pageKey
            view.recentre()
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: HorizontalPager

        init(parent: HorizontalPager) { self.parent = parent }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard let pager = scrollView as? PagerScrollView, !pager.isFollowing,
                  pager.isTracking || pager.isDragging || pager.isDecelerating else { return }
            parent.link.follow(pager)
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle(scrollView) }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settle(scrollView) }
        }

        private func settle(_ scrollView: UIScrollView) {
            guard let pager = scrollView as? PagerScrollView else { return }
            let step = pager.settledPage - 1
            guard step != 0 else { return }

            let keyBefore = pager.pageKey
            parent.onCommit(step)

            // Safety net: if the selection did not change, slide back to the current page.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak pager] in
                guard let pager, pager.pageKey == keyBefore, !pager.isTracking, !pager.isDecelerating,
                      pager.settledPage != 1 else { return }
                pager.setContentOffset(CGPoint(x: pager.bounds.width, y: 0), animated: true)
            }
        }
    }
}

// MARK: - One day column

private struct DayColumnView: View {
    let date: Date
    let entries: [TimetableEntry]
    let axis: TimeAxis
    let width: CGFloat
    let zoom: CGFloat
    let showRooms: Bool
    let showSubjectColours: Bool
    let classLine: ClassLineRule
    let onTap: (TimetableEntry) -> Void

    /// Gap between side-by-side cards; each card is inset by half of it, so neighbouring days get the same gap.
    static let horizontalGap: CGFloat = 3.5
    /// Inset at the top and bottom of every card, inside its period range (touching periods get a 5 pt gap).
    static let verticalInset: CGFloat = 2.5

    var body: some View {
        let positioned = EntryLayout.position(entries)
        let gap = Self.horizontalGap
        let inset = Self.verticalInset

        ZStack(alignment: .topLeading) {
            // Hairline at the start of every period after the first.
            ForEach(Array(axis.rows.enumerated()).dropFirst(), id: \.offset) { _, row in
                Rectangle()
                    .fill(UntisPalette.gridLine)
                    .frame(width: width, height: 0.65)
                    .offset(y: CGFloat(row.top))
            }

            ForEach(positioned) { item in
                if let range = axis.frame(startRow: item.entry.startRow, span: item.entry.span) {
                    let cardWidth = max(1, CGFloat(item.width) * width - gap)
                    let cardHeight = max(1, CGFloat(range.bottom - range.top) - inset * 2)

                    LessonBlockView(
                        entry: item.entry,
                        size: CGSize(width: cardWidth, height: cardHeight),
                        zoom: zoom,
                        showRooms: showRooms,
                        showSubjectColours: showSubjectColours,
                        classText: classLine.text(for: item.entry)
                    )
                    .frame(width: cardWidth, height: cardHeight)
                    .contentShape(Rectangle())
                    .onTapGesture { onTap(item.entry) }
                    .offset(x: CGFloat(item.x) * width + gap / 2, y: CGFloat(range.top) + inset)
                }
            }

            if UntisCalendar.calendar.isDateInToday(date) {
                CurrentTimeLine(axis: axis, width: width)
            }
        }
        .frame(width: width, height: CGFloat(axis.totalHeight), alignment: .topLeading)
    }
}

// MARK: - Red line at the current time (today only)

private struct CurrentTimeLine: View {
    let axis: TimeAxis
    let width: CGFloat

    private static let dotSize: CGFloat = 8

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let parts = UntisCalendar.calendar.dateComponents([.hour, .minute, .second], from: context.date)
            let minute = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) + Double(parts.second ?? 0) / 60

            if let y = axis.y(atMinute: minute) {
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(UntisPalette.nowLine)
                        .frame(width: width, height: 1.5)
                    Circle()
                        .fill(UntisPalette.nowLine)
                        .frame(width: Self.dotSize, height: Self.dotSize)
                }
                .frame(width: width, height: Self.dotSize, alignment: .leading)
                .offset(y: CGFloat(y) - Self.dotSize / 2)
            }
        }
        // Drawn above the cards, but taps go through to the lesson underneath.
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Time labels on the left

struct TimeRailLabel: Identifiable {
    let id: Int
    let text: String
    /// Top of the label in grid coordinates.
    let top: CGFloat

    static func fontSize(zoom: CGFloat) -> CGFloat { 12.5 * min(max(zoom, 0.9), 1.25) }
    static func height(zoom: CGFloat) -> CGFloat { ceil(fontSize(zoom: zoom) * 1.25) }

    static func label(_ value: String, zoom: CGFloat) -> some View {
        Text(value)
            .font(.system(size: fontSize(zoom: zoom), weight: .regular))
            .monospacedDigit()
            .foregroundStyle(UntisPalette.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.leading, 5)
    }

    /// Start label top-aligned with the period, end label bottom-aligned. A time shared by two touching
    /// periods appears once, centred on the boundary. A period too short for two labels shows only its start.
    static func make(periods: [PeriodDefinition], axis: TimeAxis, labelHeight: CGFloat) -> [TimeRailLabel] {
        var labels: [TimeRailLabel] = []
        let rows = axis.rows
        for (index, row) in rows.enumerated() where index < periods.count {
            let touchesPrevious = index > 0 && rows[index - 1].endMinute == row.startMinute
            if !touchesPrevious {
                labels.append(TimeRailLabel(id: index * 2, text: periods[index].startTime, top: CGFloat(row.top)))
            }

            let touchesNext = index + 1 < rows.count && rows[index + 1].startMinute == row.endMinute
            if touchesNext {
                let top = max(0, CGFloat(row.bottom) - labelHeight / 2)
                labels.append(TimeRailLabel(id: index * 2 + 1, text: periods[index].endTime, top: top))
            } else if CGFloat(row.height) >= labelHeight * 2 + 2 {
                labels.append(TimeRailLabel(id: index * 2 + 1, text: periods[index].endTime, top: CGFloat(row.bottom) - labelHeight))
            }
        }
        return labels
    }
}

// MARK: - Classes line on the cards

/// Untis shows the classes of a lesson as an extra line, except where they are obvious: in a class
/// timetable a lesson for just that class, and in a student's own timetable a lesson for a single class.
struct ClassLineRule {
    var ownClassName: String?
    var hidesSingleClass = false

    func text(for entry: TimetableEntry) -> String {
        let names = entry.classNames.replacingOccurrences(of: ", ", with: ",")
        guard !names.isEmpty else { return "" }
        let single = !names.contains(",")
        if single && (hidesSingleClass || names == ownClassName) { return "" }
        return names
    }
}

// MARK: - Lesson badge

/// Font size and number of text lines for a lesson card of a given size.
/// The font follows width and zoom (8–20 pt); when the lines do not fit the height, it shrinks a little
/// and then lines drop out (room first, then teacher). The subject always stays.
struct CardMetrics {
    static let lineFactor: CGFloat = 1.18
    static let verticalPadding: CGFloat = 5
    static let minFont: CGFloat = 8
    static let maxFont: CGFloat = 20

    let fontSize: CGFloat
    let lines: Int

    init(size: CGSize, zoom: CGFloat, wantedLines: Int) {
        let zoomScale = min(max(zoom, 0.85), 1.4)
        // Like Untis, the text keeps one size in day view, even in narrow parallel cards; only very
        // narrow cards (week view with parallel lessons) shrink, down to 0.62.
        let widthScale = min(1, max(0.62, (size.width - 10) / 50))
        let base = min(Self.maxFont, max(Self.minFont, 14 * zoomScale * widthScale))
        let available = max(0, size.height - Self.verticalPadding * 2)

        var chosenFont = base
        var chosenLines = 1
        for count in stride(from: max(1, wantedLines), through: 1, by: -1) {
            let fitting = available / (CGFloat(count) * Self.lineFactor)
            if count == 1 || fitting >= max(Self.minFont, base * 0.82) {
                chosenFont = min(base, fitting)
                chosenLines = count
                break
            }
        }
        fontSize = min(Self.maxFont, max(Self.minFont, chosenFont))
        lines = chosenLines
    }
}

/// Card layout, top to bottom: teacher, subject, room, classes. As in Untis, the "⋮" badge marks a card
/// whose content does not all fit (a line had to drop out), and the "i" badge a lesson with notes.
struct LessonBlockView: View {
    let entry: TimetableEntry
    /// Size of the card on screen; text shrinks in narrow columns and lines drop out when they do not fit.
    let size: CGSize
    let zoom: CGFloat
    let showRooms: Bool
    let showSubjectColours: Bool
    /// Classes line ("07A,07B,08A"), "" when Untis would not show it.
    var classText: String = ""

    private var zoomScale: CGFloat { min(max(zoom, 0.85), 1.6) }
    private var isCancelled: Bool { entry.status == .cancelled }
    private var isNormal: Bool { entry.status == .normal }
    private var isNarrow: Bool { size.width < 60 }

    private var hasTeacher: Bool { !entry.teacher.isEmpty }
    private var hasRoom: Bool { showRooms && !entry.room.isEmpty }
    private var hasClasses: Bool { !classText.isEmpty }
    private var wantedLines: Int { 1 + (hasTeacher ? 1 : 0) + (hasRoom ? 1 : 0) + (hasClasses ? 1 : 0) }
    private var metrics: CardMetrics {
        CardMetrics(size: size, zoom: zoom, wantedLines: wantedLines)
    }
    private var fontSize: CGFloat { metrics.fontSize }
    private var lineHeight: CGFloat { fontSize * CardMetrics.lineFactor }
    /// Never shrink a line below 8 pt; past that it is truncated with "…".
    private var minScale: CGFloat { min(1, max(0.6, CardMetrics.minFont / fontSize)) }

    /// Struck-through original teacher / subject / room next to a change; kept readable.
    private var strikeFontSize: CGFloat { max(CardMetrics.minFont, fontSize * 0.6) }

    /// Some content (classes, room or teacher) did not fit; the detail page shows it all.
    private var showsMore: Bool { metrics.lines < wantedLines }
    private var showsInfo: Bool { !entry.infoText.isEmpty }
    private var badgeSize: CGFloat { min(15, max(9, fontSize * 0.85)) }
    private static let badgeSpacing: CGFloat = 3
    private static let badgeInset: CGFloat = 4
    /// Space the last text line leaves free for the badges in the bottom-right corner.
    private var badgeReserve: CGFloat {
        let count = (showsMore ? 1 : 0) + (showsInfo ? 1 : 0)
        guard count > 0 else { return 0 }
        return CGFloat(count) * badgeSize + CGFloat(count - 1) * Self.badgeSpacing + Self.badgeInset
    }

    private var barInset: CGFloat { isNarrow ? 2.5 : 3.5 }
    private var barWidth: CGFloat { 3 }
    private var textLeading: CGFloat { barInset + barWidth + (isNarrow ? 3.5 : 5.5) }

    private var cardFill: Color {
        isNormal && showSubjectColours ? SubjectColour.fill(entry.colorHex) : entry.status.fill
    }

    private var barColour: Color {
        guard isNormal else { return entry.status.accent }
        return showSubjectColours ? SubjectColour.bar(entry.colorHex) : UntisPalette.lessonBar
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
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let accent = entry.status.accent
        let lines = metrics.lines
        // Top to bottom: teacher, subject, room, classes. With little space the classes drop first,
        // then the room, then the teacher. The subject always stays.
        let showsTeacher = hasTeacher && lines >= 2
        let showsRoom = hasRoom && lines >= 1 + (showsTeacher ? 1 : 0) + 1
        let showsClasses = hasClasses && lines >= 1 + (showsTeacher ? 1 : 0) + (showsRoom ? 1 : 0) + 1

        return VStack(alignment: .leading, spacing: 0) {
            if showsTeacher { teacherLine.frame(height: lineHeight) }
            subjectLine
                .frame(height: lineHeight)
                .padding(.trailing, showsRoom || showsClasses ? 0 : badgeReserve)
            if showsRoom {
                roomLine
                    .frame(height: lineHeight)
                    .padding(.trailing, showsClasses ? 0 : badgeReserve)
            }
            if showsClasses {
                classesLine
                    .frame(height: lineHeight)
                    .padding(.trailing, badgeReserve)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, textLeading)
        .padding(.trailing, 3)
        .padding(.vertical, CardMetrics.verticalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cardFill)
        .overlay {
            if isCancelled {
                DiagonalHatch(spacing: 7)
                    .stroke(UntisPalette.cancelledBorder.opacity(0.22), lineWidth: 0.8)
                    .clipShape(shape)
            }
        }
        .overlay(alignment: .leading) {
            // Inset rounded bar on the left edge, like the Untis app.
            RoundedRectangle(cornerRadius: barWidth / 2, style: .continuous)
                .fill(barColour)
                .frame(width: barWidth)
                .padding(.vertical, 4)
                .padding(.leading, barInset)
        }
        .overlay(alignment: .topTrailing) {
            statusIcon
        }
        .overlay(alignment: .bottomTrailing) {
            badges
        }
        .clipShape(shape)
        .overlay {
            // Exams, cancellations and changes get a clear outline; regular lessons a hairline.
            shape.strokeBorder(isNormal ? UntisPalette.lessonBorder : accent, lineWidth: isNormal ? 0.65 : 1.6)
        }
    }

    /// Bottom-right corner: "i" when the lesson has notes, "⋮" on every single period.
    @ViewBuilder
    private var badges: some View {
        if showsInfo || showsMore {
            // The Untis timetable glyphs (untis_ic_timetable_additional_info / _more), grey #8A96A1.
            HStack(spacing: Self.badgeSpacing) {
                if showsInfo { badge(asset: "untis_ic_timetable_additional_info", symbol: "info.circle.fill") }
                if showsMore { badge(asset: "untis_ic_timetable_more", symbol: "ellipsis") }
            }
            .padding(.trailing, Self.badgeInset)
            .padding(.bottom, Self.badgeInset)
        }
    }

    private func badge(asset: String, symbol: String) -> some View {
        UntisIcon(asset: asset, symbol: symbol)
            .foregroundStyle(UntisPalette.badgeGlyph)
            .frame(width: badgeSize * 0.66, height: badgeSize * 0.66)
            .frame(width: badgeSize, height: badgeSize)
            .background(UntisPalette.badgeBackground.opacity(0.4), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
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

    private var classesLine: some View {
        Text(classText)
            .font(.system(size: fontSize, weight: .regular))
            .strikethrough(isCancelled)
            .foregroundStyle(primaryText)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private var teacherLine: some View {
        HStack(spacing: 3) {
            Text(entry.teacher.isEmpty ? "—" : entry.teacher)
                .font(.system(size: fontSize, weight: .bold))
                .strikethrough(isCancelled)
                .foregroundStyle(primaryText)
                .lineLimit(1)
                .minimumScaleFactor(minScale)
                .layoutPriority(1)
            if entry.status == .substitution, !entry.originalTeacher.isEmpty, entry.originalTeacher != entry.teacher {
                Text(entry.originalTeacher)
                    .font(.system(size: strikeFontSize, weight: .regular))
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
                .minimumScaleFactor(minScale)
                .layoutPriority(1)
            if entry.status == .substitution, !entry.originalSubject.isEmpty, entry.originalSubject != entry.subject {
                Text(entry.originalSubject)
                    .font(.system(size: strikeFontSize, weight: .regular))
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
                    .minimumScaleFactor(minScale)
                    .padding(.horizontal, 3)
                    .background(UntisPalette.changeBorder, in: RoundedRectangle(cornerRadius: 2))
                    .layoutPriority(1)
                if !entry.originalRoom.isEmpty, entry.originalRoom != entry.room {
                    Text(entry.originalRoom)
                        .font(.system(size: strikeFontSize, weight: .regular))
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
                .minimumScaleFactor(minScale)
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
    }
}
