import SwiftUI
import UIKit

// MARK: - App navigation

private enum MainTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case timetable = "Timetable"
    case profile = "Profile"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .home: return "untis_ic_home"
        case .timetable: return "untis_ic_timetable"
        case .profile: return "untis_ic_profile"
        }
    }

    var symbolName: String {
        switch self {
        case .home: return "building.2"
        case .timetable: return "calendar"
        case .profile: return "person.crop.circle"
        }
    }
}

private enum TimetableViewMode: String, CaseIterable, Identifiable {
    case day = "Day"
    case twoDays = "2 Days"
    case threeDays = "3 Days"
    case week = "Week"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .day: return "untis_ic_tt_day"
        case .twoDays: return "untis_ic_tt_2_day"
        case .threeDays: return "untis_ic_tt_3_day"
        case .week: return "untis_ic_tt_week"
        }
    }

    var numberOfDays: Int {
        switch self {
        case .day: return 1
        case .twoDays: return 2
        case .threeDays: return 3
        case .week: return 5
        }
    }
}

private enum AppSheetKind {
    case lessonEditor(Lesson, isNew: Bool)
    case setPasscode
    case enterPasscode
    case goToDate
    case classPicker
    case options
    case help
    case info
    case whatsNew
}

private struct AppSheet: Identifiable {
    let id = UUID()
    let kind: AppSheetKind
}

private enum FullScreenPage: Identifiable {
    case login

    var id: String { "login" }
}

/// The tapped period plus every period that runs at the same time (shown as tabs).
private struct DetailItem: Identifiable {
    let id = UUID()
    let group: [TimetableEntry]
    let selected: Int
}

// MARK: - Main screen

struct ContentView: View {
    @StateObject private var app = AppModel()
    @StateObject private var timetable = TimetableStore()
    @StateObject private var passcodes = PasscodeStore()
    @StateObject private var overrides = LocalOverrideStore()

    @State private var selectedTab: MainTab = .timetable
    @State private var selectedDate = UntisCalendar.normalized(Date())
    @State private var displayMode: TimetableViewMode = .day
    @State private var isEditMode = false
    @State private var activeSheet: AppSheet?
    @State private var fullScreenPage: FullScreenPage?
    @State private var detailItem: DetailItem?
    @State private var showResetConfirmation = false
    @State private var editingDate: Date?
    @State private var pendingRow: Int?
    @State private var showClearConfirmation = false
    @State private var refreshToken = 0
    /// Links the grid pager and the date-strip pager (a plain object: moving them never re-renders SwiftUI).
    @State private var pagerLink = PagerLink()

    @AppStorage("untis.mobile.showCancelledLessons") private var showCancelledLessons = true
    @AppStorage("untis.mobile.showRooms") private var showRooms = true
    @AppStorage("untis.mobile.showSubjectColours") private var showSubjectColours = true
    @AppStorage("untis.mobile.zoom") private var storedZoom = 1.0
    @AppStorage("untis.mobile.onboardingDone") private var onboardingDone = false

    private let timeColumnWidth: CGFloat = 42

    var body: some View {
        // A real TabView: on iOS 26 this is the system Liquid Glass tab bar (hold and drag between tabs);
        // on iOS 16–25 it is the regular system tab bar.
        TabView(selection: $selectedTab) {
            tabPage(.home) {
                HomeScreen(
                    schoolName: homeTitle,
                    events: { upcomingEvents },
                    showRooms: showRooms
                )
            }
            .tabItem { tabLabel(.home) }
            .tag(MainTab.home)

            tabPage(.timetable) {
                timetableContent
            }
            .sheet(item: $detailItem) { item in
                LessonDetailView(group: item.group, selected: item.selected, showRooms: showRooms) {
                    detailItem = nil
                }
                .presentationDetents([.large])
                .opaqueSheetBackground(UntisPalette.surface)
            }
            .tabItem { tabLabel(.timetable) }
            .tag(MainTab.timetable)

            tabPage(.profile) {
                ProfileScreen(
                    app: app,
                    onLogin: { fullScreenPage = .login },
                    onAbout: { activeSheet = AppSheet(kind: .info) },
                    onWhatsNew: { activeSheet = AppSheet(kind: .whatsNew) }
                )
            }
            .tabItem { tabLabel(.profile) }
            .tag(MainTab.profile)
        }
        .tint(UntisPalette.tabTint)
        .sheet(item: $activeSheet) { sheet in
            sheetContent(for: sheet)
        }
        .fullScreenCover(item: $fullScreenPage) { page in
            fullScreenContent(for: page)
        }
        .confirmationDialog(
            "Reset the timetable to the original sample week?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset to default", role: .destructive) {
                timetable.resetToDefault()
                isEditMode = false
                selectedDate = UntisCalendar.normalized(Date())
                displayMode = .day
            }
            Button("Cancel", role: .cancel) { }
        }
        .confirmationDialog(
            "Revert all local changes to this timetable?",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Revert all", role: .destructive) {
                if let scope = overrideScope { overrides.clear(scope: scope) }
            }
            Button("Cancel", role: .cancel) { }
        }
        .task(id: loadKey) {
            await app.ensureLoaded(for: visibleDates + pageDates(1) + pageDates(-1))
        }
        .onAppear {
            if !onboardingDone && !app.isLive { fullScreenPage = .login }
        }
        .onChange(of: selectedTab) { newValue in
            if newValue != .timetable { isEditMode = false }
        }
        .onChange(of: app.isLive) { _ in
            isEditMode = false
        }
    }

    private func tabLabel(_ tab: MainTab) -> some View {
        Label {
            Text(tab.rawValue)
        } icon: {
            tabImage(tab)
        }
    }

    private func tabImage(_ tab: MainTab) -> Image {
        if tab == .timetable,
           let icon = TabIcon.timetable(day: UntisCalendar.calendar.component(.day, from: Date())) {
            return Image(uiImage: icon)
        }
        return Image(tab.iconName)
    }

    private func tabPage<Content: View>(_ tab: MainTab, @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            // Paint the complete device canvas, including the status-bar area.
            UntisPalette.timetableBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                navigationHeader(for: tab)
                content()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private var timetableContent: some View {
        if isEditMode { editModeBanner }
        if app.isLive, let message = app.errorMessage { errorBanner(message) }
        dateStrip
        timetableBody
    }

    // MARK: Sheets and pages

    @ViewBuilder
    private func sheetContent(for sheet: AppSheet) -> some View {
        switch sheet.kind {
        case .lessonEditor(let lesson, let isNew):
            LessonEditorSheet(
                lesson: lesson,
                isNew: isNew,
                periods: activePeriods,
                onSave: { saveLesson($0) },
                onDelete: { deleteLesson($0) }
            )
        case .setPasscode:
            PasscodeSheet(passcodes: passcodes, mode: .set, onSuccess: {
                activeSheet = nil
            })
        case .enterPasscode:
            PasscodeSheet(passcodes: passcodes, mode: .enter, onSuccess: {
                activeSheet = nil
                isEditMode = true
                selectedTab = .timetable
            })
        case .goToDate:
            GoToDateSheet(selectedDate: Binding(
                get: { selectedDate },
                set: { selectedDate = UntisCalendar.normalized($0) }
            ))
        case .classPicker:
            ClassPickerSheet(app: app)
        case .options:
            TimetableOptionsSheet(
                showCancelledLessons: $showCancelledLessons,
                showRooms: $showRooms,
                showSubjectColours: $showSubjectColours
            )
        case .help:
            HelpSheet(isLive: app.isLive)
        case .info:
            InfoSheet(isLive: app.isLive)
        case .whatsNew:
            WhatsNewSheet()
        }
    }

    @ViewBuilder
    private func fullScreenContent(for page: FullScreenPage) -> some View {
        switch page {
        case .login:
            LoginView(app: app, allowsDemo: !app.isLive) {
                onboardingDone = true
                fullScreenPage = nil
            }
        }
    }

    // MARK: Header and menu

    private var headerTitle: String {
        app.isLive ? (app.element?.name ?? "Timetable") : "Demo"
    }

    @ViewBuilder
    private func navigationHeader(for tab: MainTab) -> some View {
        switch tab {
        case .timetable: timetableHeader
        case .profile:
            // Untis: small centred title, no buttons.
            Text("Profile")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(UntisPalette.navigationTitle)
                .frame(maxWidth: .infinity)
                .frame(height: 57)
                .padding(.top, 3)
                .padding(.bottom, 4)
                .background(UntisPalette.timetableBackground)
        case .home:
            // The Home page draws its own title (the school name).
            EmptyView()
        }
    }

    private var timetableHeader: some View {
        ZStack {
            Button {
                if app.isLive {
                    activeSheet = AppSheet(kind: .classPicker)
                } else {
                    fullScreenPage = .login
                }
            } label: {
                HStack(spacing: 6) {
                    Text(headerTitle)
                        .font(.system(size: 19, weight: .regular))
                    UntisIcon(asset: "untis_ic_arrow_down_small", symbol: "chevron.down")
                        .frame(width: 15, height: 15)
                }
                .foregroundStyle(UntisPalette.navigationTitle)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 0) {
                Spacer(minLength: 0)

                HStack(spacing: 17) {
                    Button {
                        activeSheet = AppSheet(kind: .info)
                    } label: {
                        UntisIcon(asset: "untis_ic_info", symbol: "info.circle")
                            .foregroundStyle(UntisPalette.text)
                            .frame(width: 24, height: 24)
                            .frame(width: 34, height: 38)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Info")

                    timetableMenu
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .modifier(UntisLiquidGlassCapsule())
            }
        }
        .frame(height: 57)
        .padding(.horizontal, 17)
        .padding(.top, 3)
        .padding(.bottom, 4)
        .background(UntisPalette.timetableBackground)
    }

    private var timetableMenu: some View {
        Menu {
            if passcodes.hasPasscode {
                Button("Enter code") { activeSheet = AppSheet(kind: .enterPasscode) }
            } else {
                Button("Set code") { activeSheet = AppSheet(kind: .setPasscode) }
            }

            Button {
                activeSheet = AppSheet(kind: .goToDate)
            } label: {
                UntisLabel("Go to Date", icon: "untis_ic_datepicker")
            }

            Section("View") {
                Picker("View", selection: $displayMode) {
                    ForEach(TimetableViewMode.allCases) { mode in
                        UntisLabel(mode.rawValue, icon: mode.iconName).tag(mode)
                    }
                }
                .pickerStyle(.inline)
            }

            Button {
                activeSheet = AppSheet(kind: .options)
            } label: {
                UntisLabel("Options", icon: "untis_ic_cogwheel")
            }

            Button {
                activeSheet = AppSheet(kind: .help)
            } label: {
                UntisLabel("Help", icon: "untis_ic_help")
            }

            if hasLocalChanges {
                Divider()
                Button("Revert all", role: .destructive) { showClearConfirmation = true }
            }

            if !app.isLive {
                Divider()
                Button("Reset to default", role: .destructive) { showResetConfirmation = true }
            }
        } label: {
            UntisIcon(asset: "untis_ic_more_vert", symbol: "ellipsis")
                .foregroundStyle(UntisPalette.text)
                .frame(width: 24, height: 24)
                .frame(width: 30, height: 38)
        }
        .accessibilityLabel("More")
    }

    private var editModeBanner: some View {
        HStack(spacing: 8) {
            UntisIcon(asset: "untis_ic_edit", symbol: "pencil")
                .foregroundStyle(UntisPalette.brand)
                .frame(width: 15, height: 15)

            Text("Edit Mode Active – Tap any lesson to edit")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(UntisPalette.title)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Spacer(minLength: 4)

            Button("Done") { isEditMode = false }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(UntisPalette.brand)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(UntisPalette.brand.opacity(0.08))
        .overlay(alignment: .bottom) {
            Rectangle().fill(UntisPalette.separator).frame(height: 0.6)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            UntisIcon(asset: "untis_ic_info_filled", symbol: "exclamationmark.circle.fill")
                .foregroundStyle(UntisPalette.cancelledBorder)
                .frame(width: 16, height: 16)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(UntisPalette.title)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Retry") {
                refreshToken += 1
                Task { await app.ensureLoaded(for: visibleDates, force: true) }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(UntisPalette.brand)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(UntisPalette.cancelledBackground.opacity(0.9))
        .overlay(alignment: .bottom) {
            Rectangle().fill(UntisPalette.cancelledBorder.opacity(0.5)).frame(height: 0.6)
        }
    }

    // MARK: Date strip

    private var dateStrip: some View {
        GeometryReader { geometry in
            let dates = visibleDates
            let dayWidth = max(40, (geometry.size.width - timeColumnWidth) / CGFloat(max(dates.count, 1)))

            HStack(spacing: 0) {
                // Untis: "W 50" regular, the month bold below it.
                VStack(alignment: .leading, spacing: 2) {
                    Text("W \(UntisCalendar.weekNumber(of: selectedDate))")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(UntisPalette.text)
                    Text(UntisFormat.monthShort.string(from: selectedDate))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(UntisPalette.dateText)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                // Padding inside the rail width, so the day labels sit exactly above the grid columns.
                .padding(.leading, 5)
                .frame(width: timeColumnWidth, height: Self.dateStripHeight, alignment: .leading)

                // Same native pager as the grid, linked to it, so both move together under the finger.
                HorizontalPager(pageKey: pageKey, link: pagerLink, onCommit: { step in moveSelection(by: step) }) { offset in
                    HStack(spacing: 0) {
                        ForEach(pageDates(offset), id: \.self) { date in
                            Button {
                                selectedDate = date
                            } label: {
                                // Orange only for today; every other day is white (dark mode).
                                VStack(spacing: 2) {
                                    Text(String(UntisFormat.weekdayShort.string(from: date).prefix(2)))
                                        .font(.system(size: 13, weight: .regular))
                                    Text("\(UntisCalendar.calendar.component(.day, from: date))")
                                        .font(.system(size: 17, weight: .bold))
                                }
                                .foregroundStyle(UntisCalendar.calendar.isDateInToday(date) ? UntisPalette.brand : UntisPalette.dateText)
                                .frame(width: dayWidth, height: Self.dateStripHeight)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(width: dayWidth * CGFloat(max(dates.count, 1)), height: Self.dateStripHeight, alignment: .leading)
                }
                .frame(width: dayWidth * CGFloat(max(dates.count, 1)), height: Self.dateStripHeight)
            }
            // No separator line: in Untis the grey grid simply starts below the black strip.
            .background(UntisPalette.timetableBackground)
        }
        .frame(height: Self.dateStripHeight)
    }

    private static let dateStripHeight: CGFloat = 48

    /// Identity of the page on screen. When it changes, both pagers re-centre on the new page.
    private var pageKey: AnyHashable {
        AnyHashable("\(displayMode.rawValue)|\(UntisCalendar.key(visibleDates.first ?? selectedDate))")
    }

    /// Classes line on the cards: hidden where Untis hides it (see `ClassLineRule`).
    private var classLineRule: ClassLineRule {
        guard app.isLive, let element = app.element else { return ClassLineRule() }
        switch element.type {
        case 1: return ClassLineRule(ownClassName: element.name)
        case 5: return ClassLineRule(hidesSingleClass: true)
        default: return ClassLineRule()
        }
    }

    // MARK: Timetable

    private var timetableBody: some View {
        TimetableGridView(
            dates: visibleDates,
            periods: activePeriods,
            entriesFor: entries(for:),
            isEditMode: isEditMode,
            showRooms: showRooms,
            showSubjectColours: showSubjectColours,
            zoom: Binding(
                get: { CGFloat(storedZoom) },
                set: { storedZoom = Double($0) }
            ),
            timeColumnWidth: timeColumnWidth,
            onTap: handleEntryTap,
            onSwipe: { step in moveSelection(by: step) },
            onRefresh: { await app.ensureLoaded(for: visibleDates, force: true) },
            pageDates: { pageDates($0) },
            pageKey: pageKey,
            pagerLink: pagerLink,
            classLine: classLineRule
        )
        .overlay(alignment: .top) {
            if app.isLive && app.isLoading {
                ProgressView()
                    .padding(8)
                    .background(UntisPalette.surface.opacity(0.9), in: Capsule())
                    .padding(.top, 8)
            }
        }
    }

    // MARK: Data helpers

    /// Identifies the timetable that local test changes belong to (nil for the demo week).
    private var overrideScope: String? {
        guard let profile = app.profile, let element = app.element else { return nil }
        return "\(profile.server)|\(profile.school)|\(element.type)-\(element.id)"
    }

    /// True when the current timetable has local test changes that "Revert all" can remove.
    private var hasLocalChanges: Bool {
        guard let scope = overrideScope else { return false }
        return overrides.hasOverrides(scope: scope)
    }

    private func saveLesson(_ lesson: Lesson) {
        guard app.isLive, let scope = overrideScope else {
            timetable.upsert(lesson)
            return
        }
        let periods = activePeriods
        guard let row = periods.firstIndex(where: { $0.number == lesson.periodNumber }) else { return }
        let week = UntisCalendar.monday(of: editingDate ?? selectedDate)
        let date = UntisCalendar.addingDays(week, lesson.dayIndex)
        overrides.set(lesson, dateKey: UntisCalendar.key(date), row: row, scope: scope)
    }

    private func deleteLesson(_ id: UUID) {
        guard app.isLive, let scope = overrideScope, let date = editingDate else {
            timetable.delete(id: id)
            return
        }
        let periods = activePeriods
        // The slot is blanked; the editor was opened for exactly this slot.
        guard let row = pendingRow, row < periods.count else { return }
        let blank = Lesson(dayIndex: UntisCalendar.dayIndex(of: date), periodNumber: periods[row].number, subject: "", teacher: "", room: "")
        overrides.set(blank, dateKey: UntisCalendar.key(date), row: row, removed: true, scope: scope)
    }

    private var activePeriods: [PeriodDefinition] {
        app.isLive ? app.livePeriods : timetable.periods
    }

    private func entries(for date: Date) -> [TimetableEntry] {
        if app.isLive {
            return OverrideApplier.apply(
                to: app.entries(for: date),
                date: date,
                periods: app.livePeriods,
                overrides: overrideScope.map { overrides.overrides(scope: $0) } ?? [],
                isEditMode: isEditMode,
                showCancelled: showCancelledLessons
            )
        }
        return EntryBuilder.demoEntries(
            for: date,
            lessons: timetable.lessons,
            periods: timetable.periods,
            isEditMode: isEditMode,
            showCancelled: showCancelledLessons
        )
    }

    /// Home title: the school name in capitals, like Untis ("KANT-GYMNASIUM BOPPARD").
    private var homeTitle: String {
        guard let profile = app.profile else { return "DEMO SCHOOL" }
        let name = profile.school.isEmpty ? profile.schoolName : profile.school
        return name.uppercased()
    }

    /// "My events": exams in the next three school weeks that are already loaded (local changes included).
    private var upcomingEvents: [TimetableEntry] {
        let today = UntisCalendar.normalized(Date())
        return (0..<15)
            .map { UntisCalendar.addingWeekdays(today, $0) }
            .flatMap { date in entries(for: date).filter { $0.status == .exam && !$0.isPlaceholder && !$0.isHidden } }
            .sorted { ($0.date, $0.startRow) < ($1.date, $1.startRow) }
    }

    /// The dates currently on screen. Day views skip weekends and may cross into the next week.
    private var visibleDates: [Date] {
        if displayMode == .week {
            let monday = UntisCalendar.monday(of: selectedDate)
            return (0..<5).map { UntisCalendar.addingDays(monday, $0) }
        }
        return (0..<displayMode.numberOfDays).map { UntisCalendar.addingWeekdays(selectedDate, $0) }
    }

    private var loadKey: String {
        let weeks = (visibleDates + pageDates(1) + pageDates(-1))
            .map { String(UntisCalendar.key(UntisCalendar.monday(of: $0))) }
            .joined(separator: ",")
        return "\(app.profile?.username ?? "demo")|\(app.element?.id ?? 0)|\(weeks)|\(refreshToken)"
    }

    /// The dates of the page `offset` pages away from the current one (-1, 0, +1).
    private func pageDates(_ offset: Int) -> [Date] {
        if offset == 0 { return visibleDates }
        if displayMode == .week {
            let monday = UntisCalendar.addingDays(UntisCalendar.monday(of: selectedDate), 7 * offset)
            return (0..<5).map { UntisCalendar.addingDays(monday, $0) }
        }
        let first = UntisCalendar.addingWeekdays(selectedDate, offset * displayMode.numberOfDays)
        return (0..<displayMode.numberOfDays).map { UntisCalendar.addingWeekdays(first, $0) }
    }

    /// Moves one page forward (+1) or back (-1). The pager has already animated the slide,
    /// so the change must not animate again.
    private func moveSelection(by step: Int) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            selectedDate = pageDates(step).first ?? selectedDate
        }
    }

    /// Periods on the same day that overlap in time with `entry`; the detail page shows them as tabs.
    /// Tabs follow the cards from left to right, as in Untis.
    private func parallelGroup(for entry: TimetableEntry) -> [TimetableEntry] {
        let overlapping = EntryLayout.position(entries(for: entry.date)).filter {
            !$0.entry.isPlaceholder && !$0.entry.isHidden
                && $0.entry.startRow < entry.endRow && entry.startRow < $0.entry.endRow
        }
        let sorted = overlapping
            .sorted { ($0.x, $0.entry.startRow, $0.entry.id) < ($1.x, $1.entry.startRow, $1.entry.id) }
            .map(\.entry)
        return sorted.isEmpty ? [entry] : sorted
    }

    private func handleEntryTap(_ entry: TimetableEntry) {
        if isEditMode {
            let periods = activePeriods
            guard entry.startRow < periods.count else { return }
            let dayIndex = UntisCalendar.dayIndex(of: entry.date)
            editingDate = entry.date
            pendingRow = entry.startRow

            if entry.isPlaceholder {
                let lesson = Lesson(
                    dayIndex: dayIndex,
                    periodNumber: periods[entry.startRow].number,
                    subject: "",
                    teacher: "",
                    room: ""
                )
                activeSheet = AppSheet(kind: .lessonEditor(lesson, isNew: true))
            } else if app.isLive {
                let lesson = Lesson(
                    dayIndex: dayIndex,
                    periodNumber: periods[entry.startRow].number,
                    subject: entry.subject,
                    teacher: entry.teacher,
                    room: entry.room,
                    subjectColorHex: entry.colorHex,
                    status: entry.status,
                    cancelledDisplayMode: entry.isHidden ? .hidden : .strikethrough,
                    originalSubject: entry.originalSubject,
                    originalTeacher: entry.originalTeacher,
                    originalRoom: entry.originalRoom,
                    infoText: entry.infoText
                )
                activeSheet = AppSheet(kind: .lessonEditor(lesson, isNew: false))
            } else if let existing = timetable.lessons.first(where: { $0.id.uuidString == entry.id }) {
                activeSheet = AppSheet(kind: .lessonEditor(existing, isNew: false))
            }
            return
        }

        guard !entry.isPlaceholder, !entry.isHidden else { return }
        let group = parallelGroup(for: entry)
        detailItem = DetailItem(group: group, selected: group.firstIndex(where: { $0.id == entry.id }) ?? 0)
    }
}

// MARK: - Home

/// Laid out like the Untis Home tab: the school name in capitals, then "My events" and "Contact hours".
private struct HomeScreen: View {
    let schoolName: String
    let events: () -> [TimetableEntry]
    let showRooms: Bool

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    Text(schoolName)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(UntisPalette.text)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 2)

                    VStack(spacing: 0) {
                        NavigationLink {
                            EventsPage(events: events(), showRooms: showRooms)
                        } label: {
                            HomeRow(asset: "untis_ic_homework", symbol: "doc.text", title: "My events")
                        }
                        Rectangle().fill(UntisPalette.separator).frame(height: 0.6).padding(.leading, 14)
                        NavigationLink {
                            ContactHoursPage()
                        } label: {
                            HomeRow(asset: "untis_ic_contact_hour", symbol: "person.wave.2", title: "Contact hours")
                        }
                    }
                    .buttonStyle(.plain)
                    .background(UntisPalette.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(.horizontal, 13)
                .padding(.top, 62)
                .padding(.bottom, 20)
            }
            .background(UntisPalette.timetableBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private struct HomeRow: View {
    let asset: String
    let symbol: String
    let title: String

    var body: some View {
        HStack(spacing: 12) {
            UntisIcon(asset: asset, symbol: symbol)
                .foregroundStyle(UntisPalette.text)
                .frame(width: 24, height: 24)
            Text(title)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(UntisPalette.title)
            Spacer(minLength: 8)
            UntisIcon(asset: "untis_ic_arrow_right", symbol: "chevron.right")
                .foregroundStyle(UntisPalette.navigationTint)
                .frame(width: 16, height: 16)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 15)
        .contentShape(Rectangle())
    }
}

/// Home → My events: upcoming exams from the loaded timetable.
private struct EventsPage: View {
    let events: [TimetableEntry]
    let showRooms: Bool

    var body: some View {
        ScrollView(showsIndicators: false) {
            if events.isEmpty {
                Text("No events")
                    .font(.system(size: 15))
                    .foregroundStyle(UntisPalette.subtitle)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
            } else {
                VStack(spacing: 0) {
                    ForEach(events) { event in
                        row(event)
                        if event.id != events.last?.id {
                            Rectangle().fill(UntisPalette.separator).frame(height: 0.6).padding(.leading, 50)
                        }
                    }
                }
                .background(UntisPalette.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 13)
                .padding(.top, 12)
            }
        }
        .background(UntisPalette.timetableBackground.ignoresSafeArea())
        .navigationTitle("My events")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ event: TimetableEntry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            UntisIcon(asset: "untis_ic_exam", symbol: "doc.text")
                .foregroundStyle(UntisPalette.examBorder)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.subjectLong.isEmpty ? (event.subject.isEmpty ? "Exam" : event.subject) : event.subjectLong)
                    .font(.system(size: 17))
                    .foregroundStyle(UntisPalette.title)
                Text("\(UntisFormat.detailDate.string(from: event.date))  \(UntisFormat.shortClock(event.startTime)) - \(UntisFormat.shortClock(event.endTime))")
                    .font(.system(size: 14))
                    .foregroundStyle(UntisPalette.subtitle)
                let details = [event.teacher, showRooms ? event.room : ""].filter { !$0.isEmpty }.joined(separator: " | ")
                if !details.isEmpty {
                    Text(details)
                        .font(.system(size: 14))
                        .foregroundStyle(UntisPalette.subtitle)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }
}

/// Home → Contact hours. This app does not load contact hours from the school.
private struct ContactHoursPage: View {
    var body: some View {
        Text("No contact hours")
            .font(.system(size: 15))
            .foregroundStyle(UntisPalette.subtitle)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 60)
            .background(UntisPalette.timetableBackground.ignoresSafeArea())
            .navigationTitle("Contact hours")
            .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Profile

/// Laid out like the Untis Profile tab: account card (initial, name, role), then
/// What's new · Rate app | About, then Log out.
private struct ProfileScreen: View {
    @ObservedObject var app: AppModel
    let onLogin: () -> Void
    let onAbout: () -> Void
    let onWhatsNew: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var showLogoutConfirmation = false

    private var title: String { app.profile?.username ?? "Demo profile" }

    /// The role shown under the name: personType 1 class, 2 teacher, 5 student.
    private var role: String {
        guard let profile = app.profile else { return "Demo" }
        switch profile.personType {
        case 1: return "Class"
        case 2: return "Teacher"
        case 12: return "Parent"
        default: return "Student"
        }
    }

    /// The official Untis app in the App Store (id 926186904).
    private static let rateURL = URL(string: "https://apps.apple.com/app/id926186904?action=write-review")

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                accountCard

                VStack(spacing: 0) {
                    row(asset: "untis_ic_megaphone", symbol: "megaphone", title: "What's new", action: onWhatsNew)
                    row(asset: "untis_ic_rateapp", symbol: "star.square", title: "Rate app") {
                        if let url = Self.rateURL { openURL(url) }
                    }
                    Rectangle().fill(UntisPalette.separator).frame(height: 0.6).padding(.leading, 52)
                    row(asset: "untis_ic_about_info", symbol: "info.circle", title: "About", action: onAbout)
                }
                .background(UntisPalette.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(spacing: 0) {
                    if app.isLive {
                        row(asset: "untis_ic_logout", symbol: "rectangle.portrait.and.arrow.right", title: "Log out") {
                            showLogoutConfirmation = true
                        }
                    } else {
                        row(asset: "untis_ic_profile", symbol: "person.crop.circle", title: "Log in", action: onLogin)
                    }
                }
                .background(UntisPalette.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(.horizontal, 13)
            .padding(.top, 6)
            .padding(.bottom, 18)
        }
        .confirmationDialog("Log out?", isPresented: $showLogoutConfirmation, titleVisibility: .visible) {
            Button("Log out", role: .destructive) { app.logout() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("After logging out, you can log in again with your password")
        }
    }

    private var accountCard: some View {
        HStack(spacing: 12) {
            Text(String(title.prefix(1)).uppercased())
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 38, height: 38)
                .background(UntisPalette.subtitle, in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(UntisPalette.title)
                    .lineLimit(1)
                Text(role)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(hex: "#1C1C1E"))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1.5)
                    .background(UntisPalette.subtitle, in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(UntisPalette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contextMenu {
            if let name = app.profile?.username {
                Button("Copy Username") { UIPasteboard.general.string = name }
            }
        }
    }

    private func row(asset: String, symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                UntisIcon(asset: asset, symbol: symbol)
                    .foregroundStyle(UntisPalette.text)
                    .frame(width: 24, height: 24)
                Text(title)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(UntisPalette.title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
