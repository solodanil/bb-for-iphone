import Charts
import SwiftUI

struct UsageView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("usage.period") private var period = 7

    var body: some View {
        let limits = model.pages.limits, records = model.pages.records
        let errors = [model.pages.errors[.limits], model.pages.errors[.records]].compactMap(\.self)
        PageScroll(isReady: limits != nil || records != nil, error: errors.first, reload: { _ in await model.pages.loadUsage() }) {
            if let limits, !limits.isEmpty {
                if let advice = UsageLimit.advice(limits) { LeadText(text: advice) }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Лимиты, использовано").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).accessibilityAddTraits(.isHeader)
                    ForEach(limits) { LimitCard(limit: $0) }
                }
            }
            if let records {
                let report = UsageReport(records, days: period)
                CostChart(report: report)
                lines("По моделям", report.models)
                lines("По проектам", report.projects)
            }
        }
        .pageHeader { PageTitle(text: "Расход") } trailing: {
            Menu {
                Picker("Период", selection: $period) { ForEach(UsageReport.periods, id: \.self) { Text(Self.name($0)).tag($0) } }
            } label: { PillLabel(title: Self.name(period)) }
                .accessibilityLabel("Период, \(Self.name(period))")
        }
    }

    private static func name(_ days: Int) -> String { Ru.plural(days, "день", "дня", "дней") }

    @ViewBuilder private func lines(_ title: String, _ lines: [UsageReport.Line]) -> some View {
        if !lines.isEmpty { PageGroup(title: title) { PageRows(items: lines) { ValueRow(title: $0.title, value: Ru.dollars($0.cost)) } } }
    }
}

private struct LimitCard: View {
    let limit: UsageLimit

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(limit.name).font(.bb(.body, .semibold)).foregroundStyle(BBColor.text)
            if limit.windows.isEmpty { Text(limit.hasFailed ? "Не загрузилось" : "Нет данных").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary) }
            ForEach(limit.windows, id: \.self) { window in
                VStack(spacing: 8) {
                    HStack(spacing: 14) {
                        Text(window.title).foregroundStyle(BBColor.text)
                        Spacer(minLength: 0)
                        if let date = window.resetsAt, date > .now { Text("сброс \(UsageLimit.reset(date))").foregroundStyle(BBColor.secondary) }
                        Text("\(window.used)%").fontWeight(.medium).foregroundStyle(window.isLow ? BBColor.waiting : BBColor.text)
                    }
                    .font(.bb(.subheadline))
                    Capsule().fill(BBColor.line).frame(height: 6)
                        .overlay {
                            GeometryReader { box in
                                Capsule().fill(window.isLow ? BBColor.waiting : BBColor.text).frame(width: window.used == 0 ? 0 : max(6, box.size.width * CGFloat(window.used) / 100))
                            }
                        }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .pageCard()
    }
}

private struct CostChart: View {
    let report: UsageReport

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Токены по ценам API").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
            Text(Ru.dollars(report.total)).font(.bb(.title, .semibold)).foregroundStyle(BBColor.text)
            chart.frame(height: 150).padding(.top, 22)
        }
        .pageCard()
    }

    private var chart: some View {
        let isWeek = report.days.count <= 7
        let signed = Set(report.days.reversed().enumerated().filter { $0.offset.isMultiple(of: 7) }.map(\.element.id))
        return Chart(report.days) { day in
            BarMark(x: .value("День", day.id), y: .value("Доллары", day.cost), width: isWeek ? .fixed(26) : .ratio(0.7))
                .foregroundStyle(BBColor.text)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: isWeek ? 6 : 2, topTrailingRadius: isWeek ? 6 : 2))
                .accessibilityLabel(Ru.dayMonth(day.date))
                .accessibilityValue(Ru.dollars(day.cost))
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(BBColor.line)
                AxisValueLabel { if let cost = value.as(Double.self) { Text(Ru.number(Int(cost))).font(.bb(.caption)).foregroundStyle(BBColor.secondary) } }
            }
        }
        .chartXAxis {
            // За месяц подписан каждый седьмой день, считая от сегодняшнего.
            AxisMarks { value in
                AxisValueLabel(collisionResolution: .disabled) {
                    if let key = value.as(String.self), let date = Ru.day(key), isWeek || signed.contains(key) {
                        Text(isWeek ? Ru.shortWeekday(date) : String(Calendar.current.component(.day, from: date))).font(.bb(.caption)).foregroundStyle(BBColor.secondary).fixedSize()
                    }
                }
            }
        }
    }
}
