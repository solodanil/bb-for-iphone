import SwiftUI
import UIKit

enum WidgetSize { case small, medium, large }

/// Цвета виджетов из макета «A». Свой набор, потому что расширение не видит палитру приложения.
enum WidgetInk {
    static let background = color(0xFFFFFF, 0x1C1C1E)
    static let text = color(0x0D0D0D, 0xF4F4F5)
    static let secondary = color(0x6B6B70, 0xA1A1A8)
    static let line = color(0xE7E7E9, 0x38383B)
    static let bar = color(0xD9D9DD, 0x48484C)

    static func tone(_ tone: WidgetFace.Tone, _ normal: Color = text) -> Color {
        switch tone {
        case .normal: normal
        case .attention: color(0xB86700, 0xFFB340)
        case .good: color(0x23883F, 0x4CD471)
        case .danger: color(0xD6383E, 0xFF6961)
        }
    }

    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { rgb($0.userInterfaceStyle == .dark ? dark : light) })
    }

    private nonisolated static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Любой виджет bb. Одинаково рисует его на экране «Домой» и на странице «Виджеты».
/// Копия для превью на сервере: bb-plugin-widgets, lib/preview.ts. Меняются вместе.
struct WidgetCard<Check: View>: View {
    let face: WidgetFace
    let size: WidgetSize
    let clock: WidgetClock
    /// Кружок в строке: на экране «Домой» его нажатие обрабатывает AppIntent, в приложении обычная кнопка.
    @ViewBuilder let check: (WidgetFace.Check) -> Check

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer(minLength: 0)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Раскладка считана в точках: крупный системный шрифт обрезал бы цифры.
        .dynamicTypeSize(.large)
        .lineLimit(1)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(size == .small ? face.shortTitle ?? face.title : face.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(WidgetInk.text)
            if let side = face.side, size != .small {
                Spacer(minLength: 0)
                Text(side).font(.system(size: 15)).foregroundStyle(WidgetInk.secondary).layoutPriority(1)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if face.hero == nil, face.rows.isEmpty {
            Text(face.empty ?? "").font(.system(size: 15)).foregroundStyle(WidgetInk.secondary).lineLimit(3)
            Spacer(minLength: 0)
        } else {
            switch size {
            case .small:
                if face.hero == nil { rows(3) } else { figure; progress }
            case .medium:
                if face.hero == nil {
                    rows(3)
                } else {
                    HStack(alignment: .bottom, spacing: 20) {
                        figure.frame(minWidth: 112, alignment: .leading).layoutPriority(1)
                        if let chart = face.chart { WidgetBars(chart: chart) } else if !face.rows.isEmpty { rows(3) }
                    }
                    progress
                }
            case .large:
                if face.hero != nil {
                    figure
                    progress
                    Spacer(minLength: 0)
                }
                if let chart = face.chart {
                    WidgetBars(chart: chart)
                    Spacer(minLength: 0)
                }
                rows(face.hero == nil ? 8 : face.chart == nil ? 6 : 3)
            }
        }
    }

    @ViewBuilder private var figure: some View {
        if let hero = face.hero {
            let figure = WidgetFigure(hero, clock: clock, isSmall: size == .small)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(figure.value).font(.system(size: figure.size, weight: .bold)).foregroundStyle(WidgetInk.tone(figure.tone))
                    if let unit = figure.unit { Text(unit).font(.system(size: 17, weight: .semibold)).foregroundStyle(WidgetInk.secondary) }
                }
                .minimumScaleFactor(0.7)
                // У крупных цифр сверху и снизу пустая строка шрифта, в макете её нет.
                .padding(.vertical, -figure.size * 0.1)
                if let note = figure.note {
                    Text(note).font(.system(size: 13)).foregroundStyle(WidgetInk.secondary).minimumScaleFactor(0.8).padding(.top, 4)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func rows(_ count: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(face.rows.prefix(count).enumerated()), id: \.offset) { index, item in
                if index > 0 { WidgetInk.line.frame(height: 1) }
                row(item).frame(height: size == .large ? 40 : 33)
            }
        }
    }

    private func row(_ item: WidgetFace.Row) -> some View {
        HStack(spacing: 10) {
            switch item {
            case .until(let date):
                Text(clock.time(date)).fontWeight(.medium).monospacedDigit().foregroundStyle(WidgetInk.text)
                Spacer(minLength: 0)
                if clock.countsMinutes { Text(WidgetClock.span(clock.minutes(to: date))).monospacedDigit().foregroundStyle(WidgetInk.secondary) }
            case .text(let title, let value, let tone, let mark):
                // Нажимать можно и рядом с кружком, а место в строке он занимает прежнее.
                if let mark { check(mark).padding(.horizontal, -WidgetMark.reach.width).padding(.vertical, -WidgetMark.reach.height) }
                Text(title).fontWeight(.medium).foregroundStyle(mark?.isDone == true ? WidgetInk.secondary : WidgetInk.text)
                Spacer(minLength: 0)
                if let value { Text(value).foregroundStyle(WidgetInk.tone(tone, WidgetInk.secondary)).layoutPriority(1) }
            }
        }
        .font(.system(size: 15))
    }

    @ViewBuilder private var progress: some View {
        if let value = face.progress {
            Capsule().fill(WidgetInk.line).frame(height: 6)
                .overlay(alignment: .leading) {
                    GeometryReader { Capsule().fill(WidgetInk.text).frame(width: $0.size.width * value) }
                }
                .padding(.top, 10)
        }
    }
}

private struct WidgetBars: View {
    let chart: WidgetFace.Chart

    var body: some View {
        let top = max(chart.values.max() ?? 0, 1e-9)
        VStack(spacing: 5) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(chart.values.enumerated()), id: \.offset) { index, value in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(chart.highlight == nil || chart.highlight == index ? WidgetInk.text : WidgetInk.bar)
                        .frame(maxWidth: .infinity)
                        .frame(height: max(2, 76 * value / top))
                }
            }
            .frame(height: 76, alignment: .bottom)
            if chart.from != nil || chart.to != nil {
                HStack {
                    Text(chart.from ?? "")
                    Spacer(minLength: 0)
                    Text(chart.to ?? "")
                }
                .font(.system(size: 11))
                .foregroundStyle(WidgetInk.secondary)
            }
        }
    }
}

/// Кружок отметки в строке виджета.
struct WidgetMark: View {
    /// На сколько зона нажатия шире кружка. По высоте больше не даёт соседняя строка.
    static let reach = CGSize(width: 10, height: 6)

    let isDone: Bool

    var body: some View {
        ZStack {
            if isDone {
                Circle().fill(WidgetInk.text)
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(WidgetInk.background)
            } else {
                Circle().strokeBorder(WidgetInk.secondary, lineWidth: 1.5)
            }
        }
        .frame(width: 20, height: 20)
        .padding(.horizontal, Self.reach.width)
        .padding(.vertical, Self.reach.height)
        .contentShape(.rect)
    }
}
