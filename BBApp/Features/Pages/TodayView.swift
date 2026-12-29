import SwiftUI

/// Та же страница, что «Сегодня» в вебе: блоки, их порядок и цифры совпадают, вид свой.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @AppStorage("today.scope") private var scope = TodayBrief.Scope.day
    let open: (String) -> Void

    var body: some View {
        let brief = model.pages.briefs[scope]
        PageScroll(isReady: brief != nil, error: model.pages.errors[.today(scope)], key: scope.rawValue, reload: { await model.pages.loadToday(scope, isFresh: $0) }) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.bb(.title, .semibold)).foregroundStyle(BBColor.text).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.bb(.body)).foregroundStyle(BBColor.secondary)
            }
            if let brief {
                if let lead = brief.texts["lead"] { LeadText(text: lead) }
                if scope == .day { day(brief) } else { week(brief) }
            }
        }
        .pageHeader { EmptyView() } trailing: {
            Menu {
                Picker("Период", selection: $scope) { ForEach(TodayBrief.Scope.allCases, id: \.self) { Text($0.title).tag($0) } }
            } label: { PillLabel(title: scope.title) }
                .accessibilityLabel("Период, \(scope.title)")
        }
        .modifier(FreshQuestions())
    }

    private var title: String {
        guard scope == .week else { return Ru.dayMonth(.now) }
        let week = TodayBrief.week(of: .now)
        guard let first = week.first.flatMap({ Ru.day($0) }), let last = week.last.flatMap({ Ru.day($0) }) else { return "Неделя" }
        let isOneMonth = Calendar.current.isDate(first, equalTo: last, toGranularity: .month)
        return isOneMonth ? "\(Calendar.current.component(.day, from: first))–\(Ru.dayMonth(last))" : "\(Ru.dayMonth(first)) – \(Ru.dayMonth(last))"
    }

    private var subtitle: String {
        guard scope == .week else { return Ru.weekday(.now) }
        return TodayBrief.week(of: .now).last == Ru.key(.now) ? "Эта неделя" : "Прошлая неделя"
    }

    // MARK: День и неделя

    @ViewBuilder private func day(_ brief: TodayBrief) -> some View {
        if !brief.hasBrief { missing(brief) }
        if !brief.plan.isEmpty { PlanGroup(plan: DayPlan(brief.plan)) }
        promises(brief)
        SleepGroup(brief: brief, scope: .day)
        WorkoutGroup(brief: brief, scope: .day)
        section(.food)
        section(.finance)
        ahead(brief)
        if !brief.posts.isEmpty { channels(brief) }
        ThreadsGroup(open: open)
        if !brief.pulls.isEmpty { pulls(brief) }
        if !brief.drafts.isEmpty { drafts(brief.drafts) }
    }

    @ViewBuilder private func week(_ brief: TodayBrief) -> some View {
        if !brief.hasBrief { missing(brief) }
        section(.food)
        promises(brief)
        SleepGroup(brief: brief, scope: .week)
        WorkoutGroup(brief: brief, scope: .week)
        if let data = model.pages.sections[.week]?[.food]?.data { KcalGroup(week: FoodWeek(data)) }
        section(.finance)
        ahead(brief)
    }

    // MARK: Еда и деньги

    @ViewBuilder private func section(_ source: TodaySection.Source) -> some View {
        let title = (source == .food ? "Еда" : "Деньги") + (scope == .day ? " вчера" : "")
        let texts = model.pages.briefs[scope]?.texts ?? [:]
        if let section = model.pages.sections[scope]?[source] {
            if section.status == .needsLogin {
                SourceGroup(title: title, hint: "Войди в SoloFinance один раз", action: "Войти") { await signIn(.finance) }
            } else if let data = section.data {
                VStack(alignment: .leading, spacing: 8) {
                    switch source {
                    case .food where scope == .day:
                        let food = FoodDay(data)
                        FoodDayGroup(title: title, text: texts["food"] ?? food.summary, food: food)
                    case .food:
                        let food = FoodWeek(data)
                        FoodWeekGroup(title: title, text: texts["food"] ?? food.summary, food: food)
                    case .finance:
                        if let money = MoneyReport(data, scope) { MoneyGroup(title: title, text: texts["finance"] ?? money.summary, money: money) }
                    }
                    if section.status == .error, let date = section.loadedAt {
                        Text("Обновить не удалось, показаны данные на \(Ru.clock(date)).").font(.bb(.footnote)).foregroundStyle(BBColor.secondary)
                    }
                }
            } else {
                SourceGroup(title: title, hint: section.message ?? "Данные не загрузились", action: "Повторить") { await model.pages.reload(source, scope) }
            }
        } else {
            PageGroup(title: title) { WorkingMark().frame(maxWidth: .infinity, minHeight: 110) }
        }
    }

    private func signIn(_ service: TodayService) async {
        if let url = await model.pages.connect(service) { openURL(url) }
    }

    // MARK: Списки

    @ViewBuilder private func promises(_ brief: TodayBrief) -> some View {
        if !brief.promises.isEmpty {
            let count = brief.promises.count { brief.done.contains($0.id) }
            PageGroup(title: "Ты обещал", aside: count > 0 ? "сделано \(count) из \(brief.promises.count)" : nil, text: brief.texts["promises"]) {
                FoldedRows(items: brief.promises, shown: 4) { "Ещё \(Ru.plural($0, "обещание", "обещания", "обещаний"))" } row: { promise($0, isDone: brief.done.contains($0.id)) }
            }
        }
    }

    private func promise(_ item: TodayBrief.Promise, isDone: Bool) -> some View {
        Button { Task { await model.pages.mark(item, done: !isDone) } } label: {
            HStack(alignment: .top, spacing: 12) {
                CheckMark(isOn: isDone)
                TwoLines(title: item.what, note: item.who.nonEmpty, alert: item.isLate && !isDone ? "просрочено" : nil, isStruck: isDone)
            }
            .padding(.vertical, 11)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isDone)
        .accessibilityAddTraits(isDone ? .isSelected : [])
    }

    @ViewBuilder private func ahead(_ brief: TodayBrief) -> some View {
        if !brief.ahead.isEmpty {
            PageGroup(title: "Впереди", text: brief.texts["ahead"]) {
                FoldedRows(items: brief.ahead, shown: 5) { "Ещё \(Ru.plural($0, "дата", "даты", "дат"))" } row: { item in
                    let date = Ru.day(item.day)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(date.map { String(Calendar.current.component(.day, from: $0)) } ?? "").font(.bb(.body)).monospacedDigit().foregroundStyle(BBColor.text)
                            Text(date.map { Ru.shortWeekday($0).lowercased() } ?? "").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                        }
                        .frame(width: 28, alignment: .leading)
                        .accessibilityElement()
                        .accessibilityLabel(date.map { Ru.dayMonth($0) } ?? "")
                        TwoLines(title: item.title, note: item.note)
                    }
                    .padding(.vertical, 11)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func channels(_ brief: TodayBrief) -> some View {
        let isOld = brief.postsDay != Ru.key(.now)
        return PageGroup(title: "Из каналов", aside: isOld ? brief.postsDay.flatMap { Ru.day($0) }.map { Ru.dayMonth($0) } : nil) {
            FoldedRows(items: brief.posts, shown: 4) { "Ещё \(Ru.plural($0, "пост", "поста", "постов"))" } row: { post in
                LinkRow(title: post.title, note: post.channel, link: post.link) {
                    NameMark(name: post.channel, image: post.handle.flatMap { model.pages.channelAvatars[$0] })
                        .task { if let handle = post.handle { await model.pages.loadChannelAvatar(handle) } }
                }
            }
        }
    }

    private func pulls(_ brief: TodayBrief) -> some View {
        PageGroup(title: "PR на мерж", aside: String(brief.pulls.count)) {
            FoldedRows(items: brief.pulls, shown: 4) { "Ещё \($0) PR" } row: { pull in
                LinkRow(title: pull.title, note: [pull.note, pull.updatedAt.map { shortAge(since: $0) }].compactMap(\.self).joined(separator: ", "), link: pull.link) { RowIcon(name: pull.isDraft ? "glyph-pull-draft" : "glyph-pull-open") }
            }
            if brief.olderPulls > 0 {
                BBColor.line.frame(height: 1)
                Text("И ещё \(Ru.plural(brief.olderPulls, "старый PR", "старых PR", "старых PR")): не менялись больше месяца")
                    .font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            }
        }
    }

    private func drafts(_ drafts: [TodayBrief.Draft]) -> some View {
        PageGroup(title: "Черновики ответов", aside: "за сутки") {
            FoldedRows(items: drafts, shown: 3) { "Ещё \(Ru.plural($0, "черновик", "черновика", "черновиков"))" } row: { draft in
                LinkRow(title: draft.name, note: draft.reason.nonEmpty, link: draft.link) { NameMark(name: draft.name) }
            }
        }
    }

    // MARK: Брифа нет

    /// Когда соберётся сам, и кнопка собрать сейчас.
    private func missing(_ brief: TodayBrief) -> some View {
        let isBuilding = brief.isBuilding || model.pages.sending.contains("build")
        let time = Calendar.current.dateComponents([.hour, .minute], from: .now)
        let isEarly = (time.hour ?? 0) * 60 + (time.minute ?? 0) < brief.morningHour * 60 + 15
        let hint = if isBuilding { "Собираю, это пара минут" } else if let error = brief.buildError { error } else if scope == .week {
            "Соберутся сами в воскресенье вечером"
        } else { isEarly ? "Соберётся сам в \(brief.morningHour):15" : "Сборка займёт пару минут" }
        return VStack(alignment: .leading, spacing: 14) {
            TwoLines(title: scope == .day ? "Плана на сегодня ещё нет" : "Итогов недели ещё нет", note: hint)
            MainButton(title: isBuilding ? "Собираю" : "Собрать сейчас", isBusy: isBuilding) { Task { await model.pages.buildBrief(scope) } }
        }
    }
}

/// Треды, где агент ждёт ответа, и непрочитанные результаты.
private struct ThreadsGroup: View {
    @Environment(AppModel.self) private var model
    let open: (String) -> Void

    var body: some View {
        let threads = model.attentionThreads
        if !threads.isEmpty {
            let since = Date.now.addingTimeInterval(-3 * 86400)
            let waiting = threads.count { $0.activity == .waiting }
            let fresh = threads.count { $0.activity == .waiting || $0.updatedAt >= since }
            PageGroup(title: "Треды", aside: waiting > 0 ? "ждут ответа: \(waiting)" : nil) {
                FoldedRows(items: threads, shown: min(max(fresh, 3), 6)) { rest in
                    "Ещё " + (rest <= threads.count - fresh ? Ru.plural(rest, "старый тред", "старых треда", "старых тредов") : Ru.plural(rest, "тред", "треда", "тредов"))
                } row: { row($0) }
            }
        }
    }

    private func row(_ thread: ThreadSummary) -> some View {
        HStack(spacing: 8) {
            Button { open(thread.id) } label: {
                HStack(spacing: 12) {
                    Group { if thread.activity == .waiting { WaitingMark() } else if thread.activity == .failed { FailedMark() } else { UnreadMark() } }.frame(width: 34)
                    TwoLines(title: thread.title, note: note(thread))
                }
                .padding(.vertical, 11)
                .contentShape(.rect)
                .accessibilityElement(children: .combine)
            }
            if thread.activity != .waiting {
                Button { withAnimation(.smooth(duration: 0.25)) { model.markRead(thread) } } label: {
                    Icon("glyph-check", size: 18).foregroundStyle(BBColor.secondary).frame(width: 44, height: 44).contentShape(.rect)
                }
                .accessibilityLabel("Отметить прочитанным: \(thread.title)")
                .padding(.trailing, -13)
            }
        }
        .buttonStyle(.plain)
    }

    private func note(_ thread: ThreadSummary) -> String {
        switch thread.activity {
        case .waiting: model.homeQuestions.questions[thread.id]?.summary ?? "Ждёт ответа"
        case .working: "Работает, есть новый ответ"
        case .failed: "Ошибка \(Ru.ago(thread.updatedAt)), не открыт"
        case .idle: "Готово \(Ru.ago(thread.updatedAt)), не открыт"
        }
    }
}
