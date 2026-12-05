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
    /// GridEntryGroupCell: a column of parallel lessons is at least 47 dp wide (`x6p.c()`); what does not
    /// fit is replaced by a 14 dp strip with the number of hidden lessons (`x6p.d()`, OverflowGridEntry).
    static let minCardWidth: CGFloat = 47
    static let overflowStripWidth: CGFloat = 14

    private struct Placed: Identifiable {
        let item: PositionedEntry
        let x: CGFloat
        let width: CGFloat
        var id: String { item.id }
    }

    private struct Strip: Identifiable {
        let id: Int
        let first: TimetableEntry
        let startRow: Int
        let span: Int
        let count: Int
    }

    /// Places the parallel lessons of each layout group; groups that are too wide for the column
    /// show only as many columns as fit and get an overflow strip.
    private func resolve(_ positioned: [PositionedEntry]) -> (cards: [Placed], strips: [Strip]) {
        let maxVisible = max(1, Int(width / Self.minCardWidth))
        var cards: [Placed] = []
        var strips: [Strip] = []

        for (key, members) in Dictionary(grouping: positioned, by: { $0.groupKey }).sorted(by: { $0.key < $1.key }) {
            let columns = members.map { $0.columns }.max() ?? 1
            guard columns > maxVisible else {
                for item in members {
                    cards.append(Placed(item: item, x: CGFloat(item.x) * width, width: CGFloat(item.width) * width))
                }
                continue
            }

            let visibleColumns = maxVisible
            let columnWidth = (width - Self.overflowStripWidth) / CGFloat(visibleColumns)
            var hidden: [TimetableEntry] = []
            for item in members {
                let spanColumns = max(1, Int((item.width * Double(columns)).rounded()))
                if item.column >= visibleColumns {
                    hidden.append(item.entry)
                    continue
                }
                let visibleSpan = min(spanColumns, visibleColumns - item.column)
                cards.append(Placed(item: item, x: CGFloat(item.column) * columnWidth, width: CGFloat(visibleSpan) * columnWidth))
            }
            if let first = hidden.first {
                let startRow = members.map { $0.entry.startRow }.min() ?? first.startRow
                let endRow = members.map { $0.entry.endRow }.max() ?? first.endRow
                strips.append(Strip(id: key, first: first, startRow: startRow, span: max(1, endRow - startRow), count: hidden.count))
            }
        }
        return (cards, strips)
    }

    /// Re-evaluated every 30 seconds so cards darken as soon as the time line has passed them.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
    }

    /// The Untis app: `entry.duration.end.isBefore(LocalDateTime.now())`.
    static func hasEnded(_ entry: TimetableEntry, now: Date) -> Bool {
        guard !entry.isPlaceholder, !entry.isHidden, !entry.endTime.isEmpty else { return false }
        let minutes = UntisCalendar.minutes(fromClock: entry.endTime)
        guard let end = UntisCalendar.calendar.date(byAdding: .minute, value: minutes, to: UntisCalendar.startOfDay(entry.date)) else {
            return false
        }
        return end < now
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let positioned = EntryLayout.position(entries)
        let placement = resolve(positioned)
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

            ForEach(placement.cards) { placed in
                let item = placed.item
                if let range = axis.frame(startRow: item.entry.startRow, span: item.entry.span) {
                    let cardWidth = max(1, placed.width - gap)
                    let cardHeight = max(1, CGFloat(range.bottom - range.top) - inset * 2)

                    LessonBlockView(
                        entry: item.entry,
                        size: CGSize(width: cardWidth, height: cardHeight),
                        zoom: zoom,
                        showRooms: showRooms,
                        showSubjectColours: showSubjectColours,
                        classText: classLine.text(for: item.entry),
                        isPast: Self.hasEnded(item.entry, now: now)
                    )
                    .frame(width: cardWidth, height: cardHeight)
                    .contentShape(Rectangle())
                    .onTapGesture { onTap(item.entry) }
                    .offset(x: placed.x + gap / 2, y: CGFloat(range.top) + inset)
                }
            }

            ForEach(placement.strips) { strip in
                if let range = axis.frame(startRow: strip.startRow, span: strip.span) {
                    let stripHeight = max(1, CGFloat(range.bottom - range.top) - inset * 2)

                    Text("\(strip.count)")
                        .font(.system(size: 12, weight: .bold))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .foregroundStyle(UntisPalette.lessonTitle)
                        .frame(width: Self.overflowStripWidth, height: stripHeight)
                        .background(UntisPalette.lessonBackground, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .contentShape(Rectangle())
                        // The detail page lists everything that runs at the same time as tabs.
                        .onTapGesture { onTap(strip.first) }
                        .offset(x: width - Self.overflowStripWidth, y: CGFloat(range.top) + inset)
                }
            }

            CurrentTimeLine(
                axis: axis,
                width: width,
                isToday: UntisCalendar.calendar.isDateInToday(date)
            )
        }
        .frame(width: width, height: CGFloat(axis.totalHeight), alignment: .topLeading)
    }
}

// MARK: - Current-time line, as in the Untis app (TimeLine.kt, TimetableTimeLine(modifier, isToday))
//
// Decoded from the 6.8.3 smali (p2p.d): a Row holding one Divider with weight 1, so it fills the column.
// Today's column draws it 3 dp thick, every other visible day 1 dp thick (centred in the same 3 dp slot).
// It is the app's orange (#FF6033) in light and dark mode. There is no dot.

private struct CurrentTimeLine: View {
    let axis: TimeAxis
    let width: CGFloat
    let isToday: Bool

    private static let todayThickness: CGFloat = 3
    private static let otherThickness: CGFloat = 1

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let parts = UntisCalendar.calendar.dateComponents([.hour, .minute, .second], from: context.date)
            let minute = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) + Double(parts.second ?? 0) / 60

            if let y = axis.y(atMinute: minute) {
                Rectangle()
                    .fill(UntisPalette.nowLine)
                    .frame(width: width, height: isToday ? Self.todayThickness : Self.otherThickness)
                    .offset(y: CGFloat(y) - (isToday ? Self.todayThickness : Self.otherThickness) / 2)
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
    /// Lines are 14 sp apart for a 12 sp text in the Untis app (DefaultLayout), the same ratio as here.
    static let lineFactor: CGFloat = 1.18
    static let minFont: CGFloat = 8
    static let baseFont: CGFloat = 14

    let fontSize: CGFloat
    let lines: Int

    /// PeriodCell.calculatePadding: the vertical padding depends on the card height only.
    /// Under 19 dp it is 1 dp, from 19 dp to 23 dp it is 2 dp, from 23 dp on it is 4 dp.
    static func verticalPadding(forHeight height: CGFloat) -> CGFloat {
        if height < 19 { return 1 }
        if height < 23 { return 2 }
        return 4
    }

    init(size: CGSize, zoom: CGFloat, wantedLines: Int) {
        // The Untis app never scales the text with the zoom level or with the column width. Week view
        // and narrow cards keep the same size; long words are cut with "…" and the number of lines
        // follows the card height: floor(contentHeight / lineHeight), where 0.9...1.0 still counts as one.
        fontSize = Self.baseFont
        let content = max(0, size.height - Self.verticalPadding(forHeight: size.height) * 2)
        let ratio = content / (Self.baseFont * Self.lineFactor)
        let fitting = (0.9...1.0).contains(ratio) ? 1 : Int(ratio)
        lines = min(max(0, fitting), max(1, wantedLines))
    }
}

/// Lesson card, built after the Untis `PeriodCell`:
/// - The text lines follow the server's positions. For a class timetable that is teacher, subject, room,
///   classes. The first line is bold.
/// - Lines that do not fit are cut from the bottom, and then the "⋮" glyph appears.
/// - A changed resource shows only its new name, highlighted. One that was removed without a
///   replacement is struck through.
/// - On the left is a 4 pt rounded bar in the lesson colour (white when the school set none),
///   50 % opaque in dark mode and 100 % in light mode. The card background is never tinted.
/// - The server's icons (notes, homework, online, office hour) sit in the bottom-right corner.
struct LessonBlockView: View {
    let entry: TimetableEntry
    /// Size of the card on screen; text shrinks in narrow columns and lines drop out when they do not fit.
    let size: CGSize
    let zoom: CGFloat
    let showRooms: Bool
    let showSubjectColours: Bool
    /// Classes line ("07A,07B,08A"), "" when it is not shown.
    var classText: String = ""
    /// `true` once the period has ended (end < now). The Untis app then darkens the card (dark mode),
    /// drops its outline (light mode) and halves the opacity of the colour bar.
    var isPast: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    private struct Line: Identifiable {
        let id: EntryLine
        let text: String
        /// New resource replacing another one (Untis status ADDED): highlighted.
        var isChange = false
        /// Removed resource without a replacement: struck through.
        var isRemoved = false
    }

    private var zoomScale: CGFloat { min(max(zoom, 0.85), 1.6) }
    private var isCancelled: Bool { entry.status == .cancelled }
    private var isNormal: Bool { entry.status == .normal }
    private var isNarrow: Bool { size.width < 60 }

    private var lines: [Line] {
        var result: [Line] = []
        for kind in entry.lineOrder {
            let line: Line?
            switch kind {
            case .teacher: line = resourceLine(kind, entry.teacher, original: entry.originalTeacher)
            case .subject:
                line = resourceLine(kind, entry.subject, original: entry.originalSubject) ?? Line(id: kind, text: "—")
            case .room: line = showRooms ? resourceLine(kind, entry.room, original: entry.originalRoom) : nil
            case .classes: line = classText.isEmpty ? nil : Line(id: kind, text: classText)
            case .groups: line = entry.groupNames.isEmpty ? nil : Line(id: kind, text: entry.groupNames)
            case .info: line = entry.infoNames.isEmpty ? nil : Line(id: kind, text: entry.infoNames)
            }
            if let line { result.append(line) }
        }
        return result
    }

    private func resourceLine(_ kind: EntryLine, _ current: String, original: String) -> Line? {
        if !current.isEmpty {
            return Line(id: kind, text: current, isChange: !original.isEmpty && original != current)
        }
        if !original.isEmpty { return Line(id: kind, text: original, isRemoved: true) }
        return nil
    }

    private var metrics: CardMetrics {
        CardMetrics(size: size, zoom: zoom, wantedLines: max(1, lines.count))
    }
    private var fontSize: CGFloat { metrics.fontSize }
    private var lineHeight: CGFloat { fontSize * CardMetrics.lineFactor }
    /// Never shrink a line below 8 pt; past that it is truncated with "…".
    private var minScale: CGFloat { min(1, max(0.6, CardMetrics.minFont / fontSize)) }

    /// Untis shows the "⋮" glyph when the text does not fit the card.
    private var showsMore: Bool { metrics.lines < lines.count && size.width - 4 > 6 }

    /// The server's icons (`EntryIconEnum`) with the Untis timetable glyphs.
    private var iconGlyphs: [(asset: String, symbol: String)] {
        var seen = Set<String>()
        return entry.icons.filter { seen.insert($0).inserted }.compactMap { icon in
            switch icon {
            case EntryIcon.notes: return ("untis_ic_timetable_additional_info", "info.circle.fill")
            case EntryIcon.homework: return ("untis_ic_timetable_homework", "book")
            case EntryIcon.online: return ("untis_ic_timetable_online_lesson", "video")
            case EntryIcon.officeHour: return ("untis_ic_timetable_clock_badge", "clock")
            default: return nil
            }
        }
    }

    private var badgeSize: CGFloat { min(15, max(9, fontSize * 0.85)) }
    private static let badgeSpacing: CGFloat = 3
    private static let badgeInset: CGFloat = 4
    /// Space the last text line leaves free for the badges in the bottom-right corner.
    private var badgeReserve: CGFloat {
        let count = iconGlyphs.count + (showsMore ? 1 : 0)
        guard count > 0 else { return 0 }
        return CGFloat(count) * badgeSize + CGFloat(count - 1) * Self.badgeSpacing + Self.badgeInset
    }

    /// Untis `PeriodColor`: 4 dp wide, fully rounded.
    private static let barWidth: CGFloat = 4
    private var barInset: CGFloat { isNarrow ? 2.5 : 3.5 }
    private var textLeading: CGFloat { barInset + Self.barWidth + (isNarrow ? 3 : 5) }

    /// The lesson colour, or white (`GridColors.DEFAULT_GRID_COLOR`) when there is none or the option is off.
    private var barColour: Color {
        let hex = showSubjectColours && SubjectColour.isValid(entry.colorHex) ? entry.colorHex : "#FFFFFF"
        return Color(hex: hex).opacity(isPast ? 0.5 : 1)
    }

    private var primaryText: Color {
        let base = baseText
        return isPast ? base.opacity(0.72) : base
    }

    private var baseText: Color {
        switch entry.status {
        case .normal: return UntisPalette.lessonTitle
        case .cancelled: return UntisPalette.cancelledText
        default: return UntisPalette.title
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
        let visible = Array(lines.prefix(metrics.lines))

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, line in
                text(line, bold: index == 0)
                    .frame(height: lineHeight)
                    .padding(.trailing, index == visible.count - 1 ? badgeReserve : 0)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, textLeading)
        .padding(.trailing, 3)
        .padding(.vertical, CardMetrics.verticalPadding(forHeight: size.height))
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
            Capsule(style: .continuous)
                .fill(barColour)
                .frame(width: Self.barWidth)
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
            shape.strokeBorder(borderColour(accent: accent), lineWidth: isNormal ? 0.65 : 1.6)
        }
    }

    /// Dark mode: periods that are over use `#323D45` for every state; everything else keeps its state colour.
    private var cardFill: Color {
        if isPast && colorScheme == .dark { return UntisPalette.pastBackground }
        return entry.status.fill
    }

    /// Current / upcoming: state outline. Past: coloured outline in dark mode, no outline in light mode.
    private func borderColour(accent: Color) -> Color {
        if isNormal { return isPast && colorScheme == .dark ? Color.clear : UntisPalette.lessonBorder }
        guard isPast else { return accent }
        guard colorScheme == .dark else { return Color.clear }
        switch entry.status {
        case .cancelled: return UntisPalette.pastCancelledBorder
        case .exam: return UntisPalette.pastExamBorder
        default: return UntisPalette.pastChangeBorder
        }
    }

    private func text(_ line: Line, bold: Bool) -> some View {
        Text(line.text)
            .font(.system(size: fontSize, weight: bold ? .bold : .regular))
            .strikethrough(isCancelled || line.isRemoved)
            .foregroundStyle(line.isChange ? UntisPalette.changeHighlight : primaryText)
            .lineLimit(1)
            .minimumScaleFactor(line.id == .classes ? 1 : minScale)
            .truncationMode(.tail)
    }

    /// Bottom-right corner: the server's icons, then "⋮" when the text does not fit.
    @ViewBuilder
    private var badges: some View {
        let glyphs = iconGlyphs
        if !glyphs.isEmpty || showsMore {
            HStack(spacing: Self.badgeSpacing) {
                ForEach(glyphs, id: \.asset) { glyph in badge(asset: glyph.asset, symbol: glyph.symbol) }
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
