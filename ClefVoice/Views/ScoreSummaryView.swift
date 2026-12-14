import SwiftUI

/// Inline score card shown over the Active Practice screen when a drill ends.
struct ScoreSummaryView: View {
    let summary: SessionSummary
    var onDone: () -> Void
    /// "Ask AI Coach": nil hides the button (for example in a preview with no tab bar).
    /// ActivePracticeView passes a closure that closes the drill and opens the AI Coach tab
    /// with a question about this session already sent.
    var onAskCoach: (() -> Void)? = nil

    private var percent: Int { Int((summary.accuracy * 100).rounded()) }

    private var headline: String {
        switch percent {
        case 90...: return "Outstanding!"
        case 70..<90: return "Nice work!"
        case 40..<70: return "Getting there"
        default: return "Keep practicing"
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            Text(headline).font(.title2.bold())

            ZStack {
                Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: summary.accuracy)
                    .stroke(percent >= 70 ? Color.green : Color.orange,
                            style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack {
                    Text("\(percent)%").font(.system(size: 40, weight: .bold, design: .rounded))
                    Text("\(summary.correctCount) of \(summary.totalQuestions)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(width: 140, height: 140)

            if summary.missedItems.isEmpty {
                Label("No misses — perfect run!", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Missed").font(.subheadline.bold())
                    ForEach(Array(summary.missedItems.enumerated()), id: \.offset) { _, item in
                        Label(item, systemImage: "xmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(spacing: 8) {
                // Opens the AI Coach tab and asks about this session (mode, score, and misses).
                if let onAskCoach {
                    Button(action: onAskCoach) {
                        Label("Ask AI Coach", systemImage: "sparkles")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .accessibilityHint("Closes this drill and asks the AI Coach how to improve on what you missed.")
                }

                Button(action: onDone) {
                    Text("Done").bold().frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .shadow(radius: 20)
    }
}
