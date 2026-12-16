import AppKit
import SwiftUI
import OverlayCore

/// Colours from the Windows overlay, as light/dark pairs.
enum Palette {
    static let panel = dynamic(0xF7F7F7, 0x1C1C1E)
    static let card = dynamic(0xFFFFFF, 0x2A2A2D)
    static let mainText = dynamic(0x1A1A1A, 0xF5F5F5)
    static let secondaryText = dynamic(0x5F5E5A, 0xB4B2A9)
    static let border = dynamic(0xDADADA, 0x3A3A3D)
    static let separator = dynamic(0xE4E4E4, 0x3A3A3D)
    static let finished = dynamic(0x185FA5, 0x85B7EB)
    static let tileBorder = dynamic(0xE4E4E4, 0x2A2A2D)
    static let idleAccent = dynamic(0x854F0B, 0xFAC775)
    static let idlePill = dynamic(0xFAEEDA, 0x633806)
    static let idlePillText = dynamic(0x633806, 0xFAC775)
    static let stopAccent = dynamic(0x1D6FE0, 0x7FB2FF)
    static let stopPill = dynamic(0xE3EEFF, 0x123F80)
    static let stopPillText = dynamic(0x0B3D91, 0xCFE0FF)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return rgb(isDark ? dark : light)
        })
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// View state shared by the visible overlay and the hidden copy used to measure its height.
final class OverlayUIState: ObservableObject {
    @Published var finishedExpanded = false
}

struct OverlayView: View {
    @ObservedObject var model: AppModel
    var onClose: () -> Void
    var onSettings: () -> Void
    @ObservedObject var ui: OverlayUIState
    /// The hidden copy lays everything out without scrolling, so its fitting size is the content height.
    var measuring = false

    private var finishedExpanded: Bool { ui.finishedExpanded }

    private var snapshot: PresentationSnapshot { model.snapshot }

    private var duplicateNames: Set<String> {
        var counts: [String: Int] = [:]
        let names = snapshot.activeRows.map(\.vehicleName) + snapshot.stopRows.map(\.vehicleName)
            + snapshot.finishedRows.map(\.period.vehicleName) + snapshot.finishedStopRows.map(\.stop.vehicleName)
        names.forEach { counts[$0, default: 0] += 1 }
        return Set(counts.filter { $0.value > 1 }.keys)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                header
                counters
                if model.stopAlertsPaused {
                    notice("Stopped-truck alerts paused: yards couldn't be loaded")
                }
                if model.status != .connected {
                    notice(model.status.label)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Rectangle().fill(Palette.separator).frame(height: 1)

            if measuring {
                sectionsPadded
            } else {
                ScrollView(.vertical) { sectionsPadded }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: measuring ? nil : .infinity, alignment: .top)
        .background(Palette.panel)
        .foregroundColor(Palette.mainText)
    }

    private var sectionsPadded: some View {
        sections
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            Text("Truck activity").font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 4)
            if let updated = model.lastUpdate {
                Text("Updated \(updated.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 11))
                    .foregroundColor(Palette.secondaryText)
            }
            iconButton("gearshape", help: "Settings", action: onSettings)
            iconButton("xmark", help: "Hide until trucks are active again", action: onClose)
        }
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .foregroundColor(Palette.secondaryText)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var counters: some View {
        HStack(spacing: 6) {
            tile("Idling", snapshot.activeRows.count, Palette.idleAccent)
            tile("Stopped", snapshot.stopRows.count, Palette.stopAccent)
            tile("Finished", snapshot.finishedRows.count + snapshot.finishedStopRows.count, Palette.finished)
        }
    }

    private func tile(_ label: String, _ count: Int, _ accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("\(count)").font(.system(size: 18, weight: .semibold)).monospacedDigit()
                .foregroundColor(count > 0 ? accent : Palette.secondaryText)
            Text(label).font(.system(size: 11)).foregroundColor(Palette.secondaryText)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.tileBorder, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.system(size: 11))
            .foregroundColor(Palette.secondaryText)
    }

    // MARK: Sections

    @ViewBuilder
    private var sections: some View {
        let dupes = duplicateNames
        VStack(alignment: .leading, spacing: 12) {
            if !snapshot.activeRows.isEmpty {
                section("Currently idling", "Over \(minutes(model.settings.thresholdMinutes)) · total idle time") {
                    ForEach(snapshot.activeRows, id: \.vehicleId) { row in
                        let rule = model.settings.idleColorRules.color(for: row.duration)
                        activeRow(name: row.vehicleName, id: row.vehicleId, duplicate: dupes.contains(row.vehicleName),
                                  place: row.placeName, duration: row.duration,
                                  pill: rule?.pill ?? Palette.idlePill, pillText: rule?.pillTextColor ?? Palette.idlePillText,
                                  state: "Currently idling", durationLabel: "Idle duration")
                    }
                }
            }
            if !snapshot.stopRows.isEmpty {
                section("Stopped outside a yard", "Engine off over \(minutes(model.settings.stoppedThresholdMinutes))") {
                    ForEach(snapshot.stopRows, id: \.vehicleId) { row in
                        let rule = model.settings.stopColorRules.color(for: row.duration)
                        activeRow(name: row.vehicleName, id: row.vehicleId, duplicate: dupes.contains(row.vehicleName),
                                  place: row.placeName, duration: row.duration,
                                  pill: rule?.pill ?? Palette.stopPill, pillText: rule?.pillTextColor ?? Palette.stopPillText,
                                  state: "Stopped outside a yard", durationLabel: "Engine off")
                    }
                }
            }
            let finishedCount = snapshot.finishedRows.count + snapshot.finishedStopRows.count
            if finishedCount > 0 {
                finished(count: finishedCount, dupes: dupes)
            }
            if snapshot.activeRows.isEmpty && snapshot.stopRows.isEmpty && finishedCount == 0 {
                Text(model.hasToken ? "No trucks idling or stopped right now." : "Add your Samsara API token in Settings to start.")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.secondaryText)
            }
        }
    }

    private func section<Content: View>(_ title: String, _ subtitle: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Text(subtitle).font(.system(size: 11)).foregroundColor(Palette.secondaryText)
            }
            VStack(spacing: 4) { content() }
        }
    }

    private func activeRow(name: String, id: String, duplicate: Bool, place: String, duration: TimeInterval,
                           pill: Color, pillText: Color, state: String, durationLabel: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if duplicate {
                        Text("ID \(id)").font(.system(size: 10)).foregroundColor(Palette.secondaryText).lineLimit(1)
                    }
                }
                Text(place).font(.system(size: 11)).foregroundColor(Palette.secondaryText).lineLimit(2)
            }
            Spacer(minLength: 4)
            Text(DurationText.clock(duration))
                .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundColor(pillText)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(pill))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.border.opacity(0.6), lineWidth: 1))
        .help("\(name)\nID: \(id)\n\(place)\n\(state)\n\(durationLabel): \(DurationText.clock(duration))")
        .accessibilityElement(children: .combine)
    }

    private func finished(count: Int, dupes: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                ui.finishedExpanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: finishedExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                    Text("\(count) finished in last \(model.settings.postIdleDisplayMinutes) min")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(Palette.finished)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if finishedExpanded {
                ForEach(finishedLines(dupes), id: \.key) { line in
                    Text(line.text)
                        .font(.system(size: 11))
                        .foregroundColor(Palette.secondaryText)
                        .lineLimit(1)
                        .help(line.help)
                }
            }
        }
    }

    private func finishedLines(_ dupes: Set<String>) -> [(key: String, ended: Date, text: String, help: String)] {
        func label(_ name: String, _ id: String) -> String { dupes.contains(name) ? "\(name) (ID \(id))" : name }
        let idle = snapshot.finishedRows.map { r in
            (key: "i\(r.period.vehicleId)\(r.period.startedAt.timeIntervalSince1970)", ended: r.period.endedAt,
             text: "\(label(r.period.vehicleName, r.period.vehicleId)) · idled \(DurationText.minutes(r.period.duration)) min · \(DurationText.minutes(r.sinceEnded)) min ago",
             help: r.period.placeName)
        }
        let stops = snapshot.finishedStopRows.map { r in
            (key: "s\(r.stop.vehicleId)\(r.stop.offAt.timeIntervalSince1970)", ended: r.stop.backOnAt,
             text: "\(label(r.stop.vehicleName, r.stop.vehicleId)) · off \(DurationText.minutes(r.stop.duration)) min · back on \(DurationText.minutes(r.sinceEnded)) min ago",
             help: r.stop.placeName)
        }
        return (idle + stops).sorted { $0.ended > $1.ended }
    }

    private func minutes(_ value: Int) -> String { "\(value) \(value == 1 ? "minute" : "minutes")" }
}
