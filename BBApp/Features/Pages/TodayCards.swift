import SwiftUI
import UniformTypeIdentifiers

// MARK: План

/// Шкала дня со всеми событиями и список под ней. Отсчёт до ближайшего идёт сам.
struct PlanGroup: View {
    let plan: DayPlan

    var body: some View {
        TimelineView(.everyMinute) { context in
            let time = Calendar.current.dateComponents([.hour, .minute], from: context.date)
            let minute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
            PageGroup(title: "План") {
                if !plan.events.isEmpty { DayScale(plan: plan, minute: minute).padding(.top, 18).padding(.bottom, 8).accessibilityHidden(true) }
                PageRows(items: plan.allDay) { row($0, time: plan.events.isEmpty ? nil : "", note: $0.hint?.capitalizedFirst) }
                if !plan.allDay.isEmpty, !plan.events.isEmpty { BBColor.line.frame(height: 1) }
                PageRows(items: plan.events) { event in
                    row(event.item, time: event.item.time, note: plan.note(of: event, at: minute)).opacity(event.to <= minute ? 0.45 : 1)
                }
            }
        }
    }

    private func row(_ item: TodayBrief.PlanItem, time: String?, note: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let time { Text(time).font(.bb(.body)).monospacedDigit().foregroundStyle(BBColor.secondary).frame(width: 50, alignment: .leading) }
            TwoLines(title: item.title, note: note)
            Circle().fill(item.kind.color).frame(width: 8, height: 8).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }.accessibilityHidden(true)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}

private extension TodayBrief.PlanItem.Kind {
    /// Цвета те же, что на шкале в вебе.
    var color: Color {
        switch self {
        case .work: .solo(light: 0x3E8BFF, dark: 0x5A9CFF)
        case .call: .solo(light: 0x5E5CE6, dark: 0x7D7AFF)
        case .people: .solo(light: 0xFF9F0A, dark: 0xFFB340)
        case .travel, .place: .solo(light: 0x2BB5A0, dark: 0x40C8B5)
        case .sport: .solo(light: 0x34C759, dark: 0x30D158)
        case .study: .solo(light: 0xAF52DE, dark: 0xBF5AF2)
        case .fun: .solo(light: 0xFF5A4E, dark: 0xFF6961)
        case .event: BBColor.tertiary
        }
    }
}

/// Полоса дня: события по дорожкам, риска — сейчас.
private struct DayScale: View {
    let plan: DayPlan
    let minute: Int

    var body: some View {
        let hours = [8, 12, 16, 20].filter { $0 * 60 >= plan.start }
        let height = CGFloat(plan.lanes) * 16 + 8
        GeometryReader { box in
            let width = box.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(BBColor.line.opacity(0.5)).frame(height: height)
                ForEach(hours, id: \.self) { hour in
                    BBColor.line.frame(width: 1, height: height).offset(x: place(hour * 60, width))
                    label(hour).offset(x: hour * 60 == plan.start ? 0 : place(hour * 60, width) - 12, y: height + 4)
                        .frame(width: 24, alignment: hour * 60 == plan.start ? .leading : .center)
                }
                label(24).frame(width: width, alignment: .trailing).offset(y: height + 4)
                ForEach(plan.events, id: \.self) { event in
                    let from = place(event.from, width)
                    RoundedRectangle(cornerRadius: 4).fill(event.item.kind.color)
                        .frame(width: max(4, place(event.to, width) - from - 1), height: 12)
                        .offset(x: from, y: CGFloat(event.lane) * 16 + 6)
                        .opacity(event.to <= minute ? 0.35 : 1)
                }
                if minute >= plan.start { Capsule().fill(BBColor.text).frame(width: 2, height: height + 8).offset(x: place(minute, width) - 1, y: -4) }
            }
        }
        .frame(height: height + 20)
    }

    private func place(_ minute: Int, _ width: CGFloat) -> CGFloat {
        CGFloat(min(minute, DayPlan.end) - plan.start) / CGFloat(DayPlan.end - plan.start) * width
    }

    private func label(_ hour: Int) -> some View { Text(String(hour)).font(.bb(.caption)).monospacedDigit().foregroundStyle(BBColor.secondary) }
}

// MARK: Сон

struct SleepGroup: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let brief: TodayBrief
    let scope: TodayBrief.Scope

    var body: some View {
        if let report = scope == .day ? SleepReport(day: Ru.key(.now), brief.nights) : SleepReport(week: TodayBrief.week(of: .now), brief.nights) {
            PageGroup(title: report.title, aside: report.aside, text: brief.texts["sleep"], inset: 18) {
                Headline(value: report.value, caption: report.caption)
                chart(report).padding(.top, 18)
                if !report.stages.isEmpty { stages(report.stages).padding(.top, 18) }
            }
        } else {
            let last = brief.nights.last.flatMap { Ru.day($0.day) }.map { "Последняя запись \(Ru.dayMonth($0))" }
            let hint = last ?? (brief.hasSleepSource ? "P.R.O. подключён, ждём первую ночь" : "Войди в P.R.O., сон будет приходить сам")
            SourceGroup(title: "Сон", hint: hint, action: brief.hasSleepSource ? "Обновить" : "Войти") {
                if brief.hasSleepSource { await model.pages.syncSleep(scope) } else if let url = await model.pages.connect(.pro) { openURL(url) }
            }
        }
    }

    /// Полоса от отбоя до подъёма, над ней часы сна.
    private func chart(_ report: SleepReport) -> some View {
        let scale = report.scale, length = CGFloat(scale.to - scale.from)
        let ticks = scale.ticks.map { GraphTick(title: String(format: "%02d:00", ($0 / 60 + 24) % 24), place: CGFloat($0 - scale.from) / length) }
        let days = report.bars.map { bar in
            GraphDay(title: Ru.day(bar.day).map { Ru.shortWeekday($0).lowercased() } ?? "", value: bar.night.map { Self.hours($0.minutes) } ?? "—", isStrong: bar.isStrong,
                     spoken: bar.night.map { "\(Ru.duration(minutes: $0.minutes)), \($0.start)–\($0.end)" } ?? "нет записи")
        }
        return DayGraph(days: days, ticks: ticks, height: 150) { _ in EmptyView() } bar: { index, height in
            if let night = report.bars[index].night {
                GraphBar(isStrong: report.bars[index].isStrong, height: CGFloat(night.to - night.from) / length * height)
                    .offset(y: CGFloat(night.from - scale.from) / length * height)
            }
        }
    }

    private static func hours(_ minutes: Int) -> String { String(format: "%.1f", Double(minutes) / 60).replacing(".", with: ",") }

    private func stages(_ stages: [SleepReport.Stage]) -> some View {
        let colors = [BBColor.text, BBColor.secondary, BBColor.tertiary.opacity(0.5)]
        return VStack(alignment: .leading, spacing: 10) {
            ShareBar(parts: zip(stages, colors).map { .init(share: $0.share, color: $1) })
            HStack(spacing: 14) {
                ForEach(Array(stages.enumerated()), id: \.offset) { index, stage in
                    HStack(spacing: 6) {
                        Circle().fill(colors[index]).frame(width: 8, height: 8)
                        Text("\(stage.title) \(Int((stage.share * 100).rounded()))%")
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.bb(.footnote)).foregroundStyle(BBColor.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Тренировки

struct WorkoutGroup: View {
    @Environment(AppModel.self) private var model
    @State private var isPicking = false
    let brief: TodayBrief
    let scope: TodayBrief.Scope

    var body: some View {
        content.fileImporter(isPresented: $isPicking, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            if case .success(let file) = result { Task { await model.pages.importWorkouts(file, scope) } }
        }
    }

    @ViewBuilder private var content: some View {
        if scope == .day, let report = WorkoutReport(day: Ru.key(.now), brief.workouts) {
            PageGroup(title: report.title, text: brief.texts["workout"]) {
                Headline(value: report.value, caption: report.caption).padding(.top, 18).padding(.bottom, 8)
                PageRows(items: report.exercises) { exercise in
                    HStack(spacing: 10) {
                        TwoLines(title: exercise.name, note: Ru.plural(exercise.sets, "подход", "подхода", "подходов"))
                        Text(exercise.best).font(.bb(.body)).foregroundStyle(BBColor.text)
                    }
                    .padding(.vertical, 11)
                    .accessibilityElement(children: .combine)
                }
                update
            }
        } else if scope == .week, let month = WorkoutMonth(week: TodayBrief.week(of: .now), brief.workouts) {
            PageGroup(title: month.title, text: brief.texts["workout"]) {
                Headline(value: String(month.count), extra: "из \(WorkoutMonth.goal) за месяц", caption: "\(month.weekCount) за эту неделю").padding(.top, 18)
                grid(month).padding(.vertical, 18)
                update
            }
        } else {
            let last = brief.workouts.last.flatMap { Ru.day($0.day) }.map { "Последняя в выгрузке \(Ru.dayMonth($0))" }
            SourceGroup(title: "Тренировки", hint: last ?? "Нужен CSV из Hevy", action: "CSV", isBusy: isSending) { isPicking = true }
        }
    }

    private var isSending: Bool { model.pages.sending.contains("workouts") }

    @ViewBuilder private var update: some View {
        BBColor.line.frame(height: 1)
        Button { isPicking = true } label: {
            Text(isSending ? "Загружаю" : "Обновить из Hevy").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                .frame(maxWidth: .infinity, minHeight: 46).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isSending)
    }

    private func grid(_ month: WorkoutMonth) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
            ForEach(["пн", "вт", "ср", "чт", "пт", "сб", "вс"], id: \.self) { Text($0).font(.bb(.footnote)).foregroundStyle(BBColor.secondary) }
            ForEach(Array(month.cells.enumerated()), id: \.offset) { _, day in
                let isTrained = day.map { month.trained.contains($0) } ?? false
                Text(day.map { String($0) } ?? "").font(.bb(.footnote, isTrained ? .semibold : .regular)).monospacedDigit()
                    .foregroundStyle(isTrained ? BBColor.background : BBColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background { if isTrained { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(BBColor.text) } }
                    .accessibilityHidden(!isTrained)
                    .accessibilityLabel("\(day ?? 0), тренировка")
            }
        }
    }
}

// MARK: Общее для карточек

/// Главное число карточки.
struct Headline: View {
    let value: String
    var extra: String?
    var extraColor = BBColor.secondary
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(value).font(.bb(.title, .semibold)).foregroundStyle(BBColor.text)
                if let extra { Text(extra).font(.bb(.body)).foregroundStyle(extraColor) }
            }
            Text(caption).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Источник без данных: одна строка с действием вместо пустой карточки.
struct SourceGroup: View {
    let title: String
    let hint: String
    let action: String
    var isBusy = false
    let perform: () async -> Void
    @State private var isRunning = false

    var body: some View {
        PageGroup(title: title) {
            HStack(spacing: 12) {
                Text(hint).font(.bb(.body)).foregroundStyle(BBColor.secondary).frame(maxWidth: .infinity, alignment: .leading)
                if isBusy || isRunning { WorkingMark() } else {
                    Button(action) {
                        isRunning = true
                        Task {
                            await perform()
                            isRunning = false
                        }
                    }
                    .font(.bb(.body, .semibold)).foregroundStyle(BBColor.text).buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .accessibilityLabel("\(action): \(title)")
                }
            }
            .padding(.vertical, 6)
            .frame(minHeight: 56)
        }
    }
}

/// Строка со ссылкой наружу.
struct LinkRow<Mark: View>: View {
    @Environment(\.openURL) private var openURL
    let title: String
    let note: String?
    let link: URL?
    @ViewBuilder let mark: Mark

    var body: some View {
        if let link {
            Button { openURL(link) } label: { row }.buttonStyle(.plain).accessibilityAddTraits(.isLink)
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            mark
            TwoLines(title: title, note: note)
            if link != nil { RowArrow() }
        }
        .padding(.vertical, 11)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct RowIcon: View {
    let name: String

    var body: some View { Icon(name, size: 20).foregroundStyle(BBColor.secondary).frame(width: 34, height: 34) }
}

/// Аватарка, а без неё первая буква имени на цвете, как в Telegram.
struct NameMark: View {
    let name: String
    var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Self.color(name).overlay {
                    Text(name.first { $0.isLetter || $0.isNumber }?.uppercased() ?? "?").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                }
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }

    /// Цвет зависит только от имени и совпадает с вебом.
    private static func color(_ name: String) -> Color {
        let colors: [UInt32] = [0xE17076, 0xEDA86C, 0xA695E7, 0x7BC862, 0x6EC9CB, 0x65AADD, 0xEE7AAE]
        let hash = name.unicodeScalars.reduce(UInt32(0)) { $0 &* 31 &+ $1.value }
        return Color(hex: colors[Int(hash % UInt32(colors.count))])
    }
}

/// Полоса из долей одного целого.
struct ShareBar: View {
    struct Part {
        let share: Double
        let color: Color
    }

    let parts: [Part]
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { box in
            let free = max(0, box.size.width - CGFloat(max(0, parts.count - 1)) * 2)
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in part.color.frame(width: free * part.share) }
            }
        }
        .frame(height: height)
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }
}

// MARK: Столбики по дням

nonisolated struct GraphDay: Hashable {
    let title: String
    /// Подпись над столбиком.
    var value: String?
    var isStrong = false
    /// Что прочитает VoiceOver.
    let spoken: String
}

nonisolated struct GraphTick: Hashable {
    let title: String
    /// 0 — верх графика, 1 — низ.
    let place: CGFloat
}

struct GraphBar: View {
    let isStrong: Bool
    var color = BBColor.text
    let height: CGFloat

    var body: some View { RoundedRectangle(cornerRadius: 4).fill(isStrong ? color : color.opacity(0.22)).frame(maxWidth: 26).frame(height: max(0, height)) }
}

/// Дни в ряд: шкала слева, подписи снизу. Столбик рисует сама карточка, отсчёт сверху.
struct DayGraph<Back: View, Bar: View>: View {
    private static var gutter: CGFloat { 38 }

    let days: [GraphDay]
    var ticks: [GraphTick] = []
    let height: CGFloat
    /// Что лежит под столбиками, кроме линий шкалы.
    @ViewBuilder let back: (CGFloat) -> Back
    @ViewBuilder let bar: (Int, CGFloat) -> Bar

    var body: some View {
        VStack(spacing: 6) {
            if days.contains(where: { $0.value != nil }) { row { Text($0.value ?? "").fontWeight(.medium).foregroundStyle($0.isStrong ? BBColor.text : BBColor.secondary) } }
            HStack(spacing: 8) {
                if !ticks.isEmpty {
                    ZStack(alignment: .topTrailing) {
                        ForEach(ticks, id: \.self) { Text($0.title).frame(height: 14).offset(y: height * $0.place - 7) }
                    }
                    .foregroundStyle(BBColor.secondary)
                    .frame(width: Self.gutter, height: height, alignment: .topTrailing)
                }
                HStack(spacing: 6) {
                    ForEach(days.indices, id: \.self) { index in
                        // День без записи всё равно занимает своё место.
                        ZStack(alignment: .top) {
                            Color.clear
                            bar(index, height)
                        }
                        .frame(height: height)
                    }
                }
                .background(alignment: .top) {
                    ZStack(alignment: .top) {
                        ForEach(ticks, id: \.self) { BBColor.line.frame(height: 1).offset(y: height * $0.place) }
                        back(height)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: height, alignment: .top)
                }
            }
            row { Text($0.title).foregroundStyle($0.isStrong ? BBColor.text : BBColor.secondary) }
        }
        .font(.bb(.caption)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(days.map { "\($0.title): \($0.spoken)" }.joined(separator: "; "))
    }

    private func row(@ViewBuilder _ label: @escaping (GraphDay) -> some View) -> some View {
        HStack(spacing: 8) {
            if !ticks.isEmpty { Color.clear.frame(width: Self.gutter, height: 1) }
            HStack(spacing: 6) { ForEach(days.indices, id: \.self) { label(days[$0]).frame(maxWidth: .infinity) } }
        }
    }
}

/// Пунктир обычного или цели.
struct DashedLine: View {
    var body: some View {
        Line().stroke(BBColor.tertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 3])).frame(height: 1)
    }

    private struct Line: Shape {
        nonisolated func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}
