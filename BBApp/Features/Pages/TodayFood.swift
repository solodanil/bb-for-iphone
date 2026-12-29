import SwiftUI

/// Еда за вчера: калории и белок против цели, а если цель превышена — из-за чего.
struct FoodDayGroup: View {
    let title: String
    let text: String?
    let food: FoodDay

    var body: some View {
        if food.isBarelyLogged {
            PageGroup(title: title, aside: food.extras.walk == nil ? nil : aside, text: text) {
                if let walk = food.extras.walk { ExtraLine(line: walk).padding(.vertical, 14) } else {
                    Text(aside.capitalizedFirst).font(.bb(.body)).foregroundStyle(BBColor.secondary).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                }
            }
        } else {
            PageGroup(title: title, text: text, inset: 18) {
                HStack(alignment: .top, spacing: 12) {
                    GoalArc(value: food.kcal, goal: food.goalKcal, zone: FoodDay.corridor(food.goalKcal), isOver: food.status == .over, isMuted: food.isMuted, caption: "из \(Ru.number(food.goalKcal)) ккал")
                    GoalArc(value: food.protein, goal: food.goalProtein, isMuted: food.isMuted, caption: "из \(Ru.number(food.goalProtein)) г белка")
                }
                if let cause = food.cause { FoodCause(food: food, cause: cause).padding(.top, 18) } else { ExtraLines(extras: food.extras).padding(.top, 18) }
                Footnote(text: food.footnote)
            }
        }
    }

    private var aside: String { food.kcal > 0 ? "почти не записана" : "не записана" }
}

/// Еда за неделю: средние и точки по дням.
struct FoodWeekGroup: View {
    let title: String
    let text: String?
    let food: FoodWeek

    var body: some View {
        PageGroup(title: title, text: text, inset: 18) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 10) {
                    GoalArc(value: food.kcal, goal: food.goalKcal ?? 0, zone: FoodDay.corridor(food.goalKcal ?? 0), isOver: food.isOver, caption: "в среднем из \(goal(food.goalKcal)) ккал")
                    dots("Калории") { day in
                        switch day.status {
                        case .over: (.fill(BBColor.failed), "сверх цели")
                        case .under: (.fill(BBColor.tertiary), "меньше цели")
                        default: (.fill(BBColor.text), "в цели")
                        }
                    }
                }
                VStack(spacing: 10) {
                    GoalArc(value: food.protein, goal: food.goalProtein ?? 0, caption: "в среднем из \(goal(food.goalProtein)) г белка")
                    dots("Белок") { $0.isProteinMet ? (.fill(BBColor.text), "добран") : (.ring, "не добран") }
                }
            }
            if food.loggedDays == 0 {
                Text("За неделю ничего не записано").font(.bb(.body)).foregroundStyle(BBColor.secondary).frame(maxWidth: .infinity).padding(.top, 18)
            } else {
                ExtraLines(extras: food.extras).padding(.top, 18)
                Footnote(text: food.footnote)
            }
        }
    }

    private enum Dot { case fill(Color), ring }

    private func goal(_ value: Double?) -> String { value.map { Ru.number($0) } ?? "—" }

    /// Точка на каждый день недели; пунктир — день не записан.
    private func dots(_ title: String, _ mark: @escaping (FoodDay) -> (Dot, String)) -> some View {
        HStack(spacing: 6) {
            ForEach(food.days, id: \.self) { day in
                Group {
                    if !day.isCounted {
                        Circle().strokeBorder(BBColor.tertiary, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    } else {
                        switch mark(day).0 {
                        case .fill(let color): Circle().fill(color)
                        case .ring: Circle().strokeBorder(BBColor.text, lineWidth: 1.5)
                        }
                    }
                }
                .frame(width: 11, height: 11)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): " + food.days.map { day in
            "\(Ru.day(day.day).map { Ru.shortWeekday($0) } ?? "") \(day.isCounted ? mark(day).1 : "не записан")"
        }.joined(separator: ", "))
    }
}

/// Калории по дням недели с коридором цели.
struct KcalGroup: View {
    let week: FoodWeek

    var body: some View {
        let scale = week.scale
        let ticks = stride(from: 0, through: scale, by: 1000).map { GraphTick(title: $0 == 0 ? "0" : "\(Int($0 / 1000))к", place: CGFloat(1 - $0 / scale)) }
        let days = week.days.map { day in
            GraphDay(title: Ru.day(day.day).map { Ru.shortWeekday($0).lowercased() } ?? "", spoken: day.status == .missing ? "не записан" : "\(Ru.number(day.kcal)) ккал")
        }
        PageGroup(title: "Калории по дням", inset: 18) {
            DayGraph(days: days, ticks: ticks, height: 130) { height in
                if let goal = week.goalKcal, goal > 0 {
                    let zone = FoodDay.corridor(goal)
                    RoundedRectangle(cornerRadius: 3).fill(BBColor.text.opacity(0.08))
                        .frame(height: CGFloat((zone.upperBound - zone.lowerBound) / scale) * height)
                        .offset(y: CGFloat(1 - zone.upperBound / scale) * height)
                    DashedLine().offset(y: CGFloat(1 - goal / scale) * height)
                }
            } bar: { index, height in
                bar(week.days[index], scale, height)
            }
        }
    }

    @ViewBuilder private func bar(_ day: FoodDay, _ scale: Double, _ height: CGFloat) -> some View {
        if day.status == .missing {
            if let goal = week.goalKcal, goal > 0 {
                let length = CGFloat(goal / scale) * height
                RoundedRectangle(cornerRadius: 4).strokeBorder(BBColor.tertiary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(maxWidth: 26).frame(height: length).offset(y: height - length)
            }
        } else if day.kcal > 0 {
            let length = max(2, CGFloat(day.kcal / scale) * height)
            GraphBar(isStrong: day.status == .ok || day.status == .over, color: day.status == .over ? BBColor.failed : BBColor.text, height: length).offset(y: height - length)
        }
    }
}

/// Дуга «сколько из цели». Бледный отрезок — куда нужно попасть.
private struct GoalArc: View {
    let value: Double?
    let goal: Double
    /// Без коридора цель — всё, что от неё и выше.
    var zone: ClosedRange<Double>?
    var isOver = false
    var isMuted = false
    let caption: String

    var body: some View {
        let top = goal > 0 ? goal * 1.2 : 1
        let color = isMuted ? BBColor.tertiary : isOver ? BBColor.failed : BBColor.text
        ZStack {
            arc(0, 1, BBColor.line)
            if let value {
                if !isMuted { arc((zone?.lowerBound ?? goal) / top, (zone?.upperBound ?? top) / top, BBColor.tertiary.opacity(0.55)) }
                if value > 0 { arc(0, isOver ? 1 : value / top, color) }
            }
            VStack(spacing: 0) {
                Text(value.map { Ru.number($0) } ?? "—").font(.bb(.title2, .semibold)).foregroundStyle(value == nil ? BBColor.secondary : BBColor.text)
                Text(caption).font(.bb(.caption)).foregroundStyle(BBColor.secondary).multilineTextAlignment(.center).lineLimit(2)
            }
            .monospacedDigit().minimumScaleFactor(0.7)
            .padding(.horizontal, 16)
        }
        .frame(width: 128, height: 128)
        // Нижняя четверть круга пустая.
        .padding(.bottom, -22)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Доли дуги в 240 градусов, открытой снизу.
    private func arc(_ from: Double, _ to: Double, _ color: Color) -> some View {
        Circle().trim(from: min(max(from, 0), 1) * 2 / 3, to: min(max(to, 0), 1) * 2 / 3)
            .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
            .rotationEffect(.degrees(150))
            .padding(4.5)
    }
}

private struct ExtraLines: View {
    let extras: FoodExtras

    var body: some View {
        VStack(spacing: 14) {
            ForEach(extras.food, id: \.self) { ExtraLine(line: $0) }
            if let walk = extras.walk { ExtraLine(line: walk) }
        }
    }
}

private struct ExtraLine: View {
    let line: FoodExtras.Line

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(line.title).foregroundStyle(BBColor.text)
                Spacer(minLength: 8)
                Text(line.value).fontWeight(.medium).foregroundStyle(BBColor.text)
                Text(line.goal).foregroundStyle(BBColor.secondary)
            }
            .font(.bb(.subheadline)).monospacedDigit()
            PageBar(share: line.share)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Приём, который вывел день за цель. Риска на полосе — цель дня.
private struct FoodCause: View {
    let food: FoodDay
    let cause: FoodDay.Cause

    var body: some View {
        let meals = FoodDay.Meal.allCases.filter { food.meals[$0] != nil }
        let total = max(1, food.meals.values.reduce(0, +))
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(cause.meal.title).font(.bb(.body, .semibold)).foregroundStyle(BBColor.text)
                Spacer(minLength: 0)
                Text("\(Ru.number(cause.kcal)) ккал при плане \(Ru.number(cause.goal))").font(.bb(.subheadline)).foregroundStyle(BBColor.failed)
            }
            ShareBar(parts: meals.map { .init(share: (food.meals[$0] ?? 0) / total, color: $0 == cause.meal ? BBColor.failed : BBColor.line) })
                .overlay { Marker(place: min(food.goalKcal / total, 1), height: 16) }
            VStack(spacing: 8) {
                ForEach(cause.items, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.name).foregroundStyle(BBColor.text).lineLimit(1)
                        if let amount = item.amount { Text(amount).foregroundStyle(BBColor.secondary).fixedSize() }
                        Spacer(minLength: 8)
                        Text(Ru.number(item.kcal)).fontWeight(.medium).foregroundStyle(BBColor.text)
                    }
                    .font(.bb(.subheadline))
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .monospacedDigit()
    }
}

/// Риска поперёк полосы.
struct Marker: View {
    let place: Double
    let height: CGFloat

    var body: some View {
        GeometryReader { box in
            Capsule().fill(BBColor.text).frame(width: 2, height: height).position(x: box.size.width * place, y: box.size.height / 2)
        }
        .accessibilityHidden(true)
    }
}

private struct Footnote: View {
    let text: String

    var body: some View {
        Text(text).font(.bb(.footnote)).foregroundStyle(BBColor.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 16)
    }
}
