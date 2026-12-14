import SwiftUI

/// Horizontal FLAT ◄──●──► SHARP meter. `cents` is the offset from the target note (nil = not singing).
struct PitchMeterView: View {
    let cents: Double?
    var tolerance: Double = GradingConfig.toleranceCents
    /// Meter shows -range ... +range cents.
    var range: Double = 100

    private var status: (text: String, color: Color) {
        guard let cents else { return ("Listening…", .secondary) }
        if abs(cents) <= tolerance { return ("In tune!", .green) }
        return cents < 0 ? ("Flat — sing higher", .orange) : ("Sharp — sing lower", .orange)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("FLAT").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                Spacer()
                Text("SHARP").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                let width = proxy.size.width
                let zoneWidth = width * CGFloat(tolerance / range)   // total width of the in-tune zone
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(Color.green.opacity(0.28))
                        .frame(width: zoneWidth)
                        .offset(x: (width - zoneWidth) / 2)
                    Rectangle().fill(Color.secondary.opacity(0.6))
                        .frame(width: 2)
                        .offset(x: width / 2 - 1)
                    if let cents {
                        let clamped = max(-range, min(range, cents))
                        Circle()
                            .fill(abs(cents) <= tolerance ? Color.green : Color.orange)
                            .frame(width: 22, height: 22)
                            .offset(x: width / 2 + CGFloat(clamped / range) * (width / 2) - 11)
                            .animation(.easeOut(duration: 0.12), value: clamped)
                    }
                }
            }
            .frame(height: 22)
            Text(status.text)
                .font(.headline)
                .foregroundStyle(status.color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pitch meter")
        .accessibilityValue(status.text)
    }
}

#Preview {
    VStack(spacing: 30) {
        PitchMeterView(cents: nil)
        PitchMeterView(cents: -70)
        PitchMeterView(cents: 5)
    }.padding()
}
