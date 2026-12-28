import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @AppStorage("today.scope") private var scope = TodayBrief.Scope.day
    let push: (PluginPage) -> Void
    let open: (String) -> Void

    var body: some View {
        let brief = model.pages.briefs[scope]
        PageScroll(isReady: brief != nil, error: model.pages.errors[.today(scope)], key: scope.rawValue, reload: { await model.pages.loadToday(scope, isFresh: $0) }) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.bb(.title, .semibold)).foregroundStyle(BBColor.text).accessibilityAddTraits(.isHeader)
                Text(scope == .day ? Ru.weekday(.now) : "Итоги недели").font(.bb(.body)).foregroundStyle(BBColor.secondary)
            }
            if let brief { content(brief) }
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

    @ViewBuilder private func content(_ brief: TodayBrief) -> some View {
        if !brief.hasBrief { missing(brief) }
        if let lead = brief.texts["lead"] { LeadText(text: lead) }
        if !brief.plan.isEmpty {
            let hasTime = brief.plan.contains { $0.time != nil }
            PageGroup(title: "План") {
                PageRows(items: brief.plan) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        if hasTime { Text(item.time ?? "").font(.bb(.body)).monospacedDigit().foregroundStyle(BBColor.secondary).frame(width: 50, alignment: .leading) }
                        TwoLines(title: item.title, note: item.note)
                    }
                    .padding(.vertical, 11)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        if !brief.promises.isEmpty {
            PageGroup(title: "Ты обещал") { PageRows(items: brief.promises) { promise($0, isDone: brief.done.contains($0.id)) } }
        }
        if scope == .week, !brief.ahead.isEmpty {
            PageGroup(title: "Впереди") {
                PageRows(items: brief.ahead) { item in
                    TwoLines(title: item.title, note: [Ru.day(item.day).map { Ru.dayMonth($0) }, item.note].compactMap(\.self).joined(separator: ", ")).padding(.vertical, 11)
                }
            }
        }
        let facts = brief.facts(scope, sections: model.pages.sections[scope] ?? [:])
        if !facts.isEmpty {
            PageGroup(title: scope == .day ? "Вчера" : "За неделю") {
                PageRows(items: facts) { fact in
                    if fact.isOpenable {
                        Button { push(.fact(fact)) } label: { ValueRow(title: fact.title, value: fact.value, opens: true) }.buttonStyle(.plain)
                    } else {
                        ValueRow(title: fact.title, value: fact.value)
                    }
                }
            }
        }
        if scope == .day {
            if !model.waitingThreads.isEmpty {
                PageGroup(title: "Ждут ответа") {
                    PageRows(items: model.waitingThreads) { thread in
                        Button { open(thread.id) } label: { linkRow(thread.title, model.homeQuestions.questions[thread.id]?.summary) }.buttonStyle(.plain)
                    }
                }
            }
            if !brief.posts.isEmpty {
                PageGroup(title: "Из каналов") {
                    PageRows(items: brief.posts) { post in
                        if let link = post.link {
                            Button { openURL(link) } label: { linkRow(post.title, post.channel) }.buttonStyle(.plain).accessibilityAddTraits(.isLink)
                        } else {
                            TwoLines(title: post.title, note: post.channel).padding(.vertical, 11)
                        }
                    }
                }
            }
        }
    }

    private func linkRow(_ title: String, _ note: String?) -> some View {
        HStack(spacing: 10) {
            TwoLines(title: title, note: note)
            RowArrow()
        }
        .padding(.vertical, 11)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func promise(_ item: TodayBrief.Promise, isDone: Bool) -> some View {
        Button { Task { await model.pages.mark(item, done: !isDone) } } label: {
            HStack(alignment: .top, spacing: 12) {
                CheckMark(isOn: isDone)
                TwoLines(title: item.what, note: isDone ? nil : [item.who.nonEmpty, item.isLate ? "просрочено" : nil].compactMap(\.self).joined(separator: ", ").nonEmpty, isStruck: isDone)
            }
            .padding(.vertical, 11)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isDone)
        .accessibilityAddTraits(isDone ? .isSelected : [])
    }

    @ViewBuilder private func missing(_ brief: TodayBrief) -> some View {
        let isBuilding = brief.isBuilding || model.pages.sending.contains("build")
        VStack(alignment: .leading, spacing: 14) {
            Text(isBuilding ? "Собираю бриф, это займёт несколько минут." : "Брифа пока нет. Он соберётся сам в \(brief.morningHour):00.").font(.bb(.body)).foregroundStyle(BBColor.secondary)
            if let error = brief.buildError, !isBuilding { Text(error).font(.bb(.subheadline)).foregroundStyle(BBColor.failed) }
            MainButton(title: isBuilding ? "Собираю" : "Собрать сейчас", isBusy: isBuilding) { Task { await model.pages.buildBrief(scope) } }
        }
    }
}

/// Подробности строки «Вчера».
struct FactView: View {
    let fact: DayFact

    var body: some View {
        PageScroll(isReady: true, reload: { _ in }) {
            VStack(alignment: .leading, spacing: 2) {
                Text(fact.value).font(.bb(.title, .semibold)).foregroundStyle(BBColor.text)
            }
            if let text = fact.text { LeadText(text: text) }
            ForEach(Array(fact.groups.enumerated()), id: \.offset) { _, group in
                PageGroup(title: group.title) { PageRows(items: group.lines) { ValueRow(title: $0.title, value: $0.value) } }
            }
        }
        .navigationTitle(fact.title)
    }
}
