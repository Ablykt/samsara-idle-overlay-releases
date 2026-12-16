import SwiftUI

/// Edits a list of "from N minutes, use this colour" rules in Settings.
struct ColorRulesEditor: View {
    @Binding var rules: [ColorRule]
    /// The colour trucks keep before the first rule, e.g. "amber".
    var usualColor: String
    /// Where a new first rule starts, e.g. the alert threshold.
    var startMinutes: Int

    private static let suggestedOrder: [ColorChoice] = [.yellow, .orange, .red, .purple, .green, .blue, .gray]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(rules.isEmpty
                 ? "Trucks show in \(usualColor). Add a color to change it after a number of minutes."
                 : "Before the first color, trucks show in \(usualColor). Each color lasts until the next one starts.")
                .font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(rules) { rule in
                row(binding(for: rule.id))
            }
            Button {
                addRule()
            } label: {
                Label("Add color", systemImage: "plus")
            }
        }
    }

    private func row(_ rule: Binding<ColorRule>) -> some View {
        HStack(spacing: 8) {
            Circle().fill(rule.wrappedValue.color.pill)
                .overlay(Circle().stroke(rule.wrappedValue.color.pillTextColor, lineWidth: 2))
                .frame(width: 14, height: 14)
            Stepper(value: rule.fromMinutes, in: ColorRule.minutesRange) {
                Text("From \(rule.wrappedValue.fromMinutes) min").monospacedDigit()
            }
            Spacer(minLength: 4)
            Picker("Color", selection: rule.color) {
                ForEach(ColorChoice.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .frame(width: 100)
            Button {
                rules.removeAll { $0.id == rule.wrappedValue.id }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove this color")
        }
    }

    /// Looks rules up by id, so removing one never leaves a row bound to a stale index.
    private func binding(for id: UUID) -> Binding<ColorRule> {
        Binding(
            get: { rules.first { $0.id == id } ?? ColorRule(fromMinutes: startMinutes, color: .yellow) },
            set: { newValue in
                if let index = rules.firstIndex(where: { $0.id == id }) { rules[index] = newValue }
            })
    }

    /// Starts 5 minutes after the latest rule, with the next unused colour from yellow, orange, red…
    private func addRule() {
        let from = (rules.map(\.fromMinutes).max()).map { $0 + 5 } ?? max(startMinutes, ColorRule.minutesRange.lowerBound)
        let used = Set(rules.map(\.color))
        let color = Self.suggestedOrder.first { !used.contains($0) } ?? .red
        rules.append(ColorRule(fromMinutes: min(from, ColorRule.minutesRange.upperBound), color: color))
    }
}
