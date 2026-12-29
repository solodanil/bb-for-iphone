import SwiftUI

/// Траты за вчера или за неделю и бюджет месяца.
struct MoneyGroup: View {
    let title: String
    let text: String?
    let money: MoneyReport

    var body: some View {
        PageGroup(title: title, text: text) {
            Headline(value: Ru.rubles(money.spent), extra: money.change.map { ($0 > 0 ? "+" : "−") + "\(Ru.number(abs($0)))%" },
                     extraColor: (money.change ?? 0) > 0 ? BBColor.failed : BBColor.secondary, caption: money.caption)
                .padding(.top, 18)
            if !money.days.isEmpty { chart.padding(.top, 18) }
            if money.rows.isEmpty {
                Text("Трат не было").font(.bb(.body)).foregroundStyle(BBColor.secondary).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            } else {
                VStack(spacing: 0) { PageRows(items: money.rows) { row($0) } }.padding(.top, 8)
            }
            if let rest = money.rest {
                BBColor.line.frame(height: 1)
                Text(rest).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
            }
            if let budget = money.budget {
                BBColor.line.frame(height: 1)
                BudgetLine(budget: budget).padding(.vertical, 16)
            }
        }
    }

    /// Столбики по дням, пунктир — обычный день.
    private var chart: some View {
        let top = max(money.days.map(\.value).max() ?? 0, money.usualDay ?? 0, 1)
        return DayGraph(days: money.days.map { GraphDay(title: $0.title, isStrong: $0.isCurrent, spoken: Ru.rubles($0.value)) }, height: 80) { height in
            if let usual = money.usualDay, usual > 0 { DashedLine().offset(y: CGFloat(1 - usual / top) * height) }
        } bar: { index, height in
            let day = money.days[index]
            // Маленькая трата не должна пропасть, а нулевой день оставляет след.
            let length = max(CGFloat(day.value / top), day.value > 0 ? 0.08 : 0.04) * height
            GraphBar(isStrong: day.isCurrent, height: length).offset(y: height - length)
        }
    }

    private func row(_ row: MoneyReport.Row) -> some View {
        HStack(spacing: 12) {
            RowIcon(name: row.icon)
            TwoLines(title: row.name, note: row.hint)
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.value).font(.bb(.body, .medium)).foregroundStyle(row.isIncome ? Self.good : BBColor.text)
                if let hint = row.valueHint {
                    Text(hint).font(.bb(.subheadline)).foregroundStyle(row.tone == .bad ? BBColor.failed : row.tone == .good ? Self.good : BBColor.secondary)
                }
            }
            .monospacedDigit().fixedSize()
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }

    private static let good = Color.solo(light: 0x1F9D4D, dark: 0x30D158)
}

/// Бюджет месяца. Риска — сколько месяца прошло, красное — траты впереди него.
private struct BudgetLine: View {
    let budget: MoneyReport.Budget

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if budget.isPace {
                    Text(budget.title).foregroundStyle(BBColor.text)
                    Spacer(minLength: 0)
                    Text(budget.progress).font(.bb(.subheadline)).foregroundStyle(budget.percent > 100 ? BBColor.failed : BBColor.secondary)
                } else {
                    if budget.left > 0 {
                        Text("\(Text(budget.title)) \(Text(Ru.rubles(budget.left)).fontWeight(.semibold))").foregroundStyle(BBColor.text)
                    } else {
                        Text("Лимит исчерпан").foregroundStyle(BBColor.failed)
                    }
                    Spacer(minLength: 0)
                    if let day = budget.perDay { Text("≈ \(Ru.rubles(day)) в день").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary) }
                }
            }
            .font(.bb(.body)).monospacedDigit()
            bar
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("Потрачено \(budget.percent)% лимита")
    }

    private var bar: some View {
        let isOver = budget.used > 1, isAhead = budget.isPaced && budget.used > budget.pace
        return PageBar(share: budget.used, color: isOver || isAhead ? BBColor.failed : BBColor.text)
            .overlay { if isAhead, !isOver { GeometryReader { Capsule().fill(BBColor.text).frame(width: $0.size.width * budget.pace) } } }
            .overlay { if budget.isPaced, !isOver { Marker(place: budget.pace, height: 12) } }
    }
}
