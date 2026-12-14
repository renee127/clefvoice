import SwiftUI

/// Animated welcome screen shown on launch when nobody is signed in (not signed in and not a guest).
/// The "Get Started" button moves on to the Login / Sign Up screen (AuthView).
/// AppRootView decides when this screen appears; see AppRootView.swift.
struct SplashView: View {
    /// Called when the user taps "Get Started".
    let onGetStarted: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    // Intro animation flags, switched on one after another in `runIntro()`.
    @State private var staffDrawn = false
    @State private var clefShown = false
    @State private var notesShown = false
    @State private var titleShown = false
    @State private var buttonShown = false
    /// Starts the looping animations (floating notes, glow, waveform pulse) after the intro.
    @State private var looping = false

    var body: some View {
        ZStack {
            background

            FloatingNotesLayer(active: looping && !reduceMotion)

            VStack(spacing: 0) {
                Spacer(minLength: 24)

                emblem
                    .frame(height: 210)

                VStack(spacing: 10) {
                    Text("ClefVoice")
                        .font(.system(size: 54, weight: .bold, design: .rounded))
                        .foregroundStyle(
                            LinearGradient(colors: titleColors,
                                           startPoint: .topLeading,
                                           endPoint: .bottomTrailing)
                        )
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.08),
                                radius: 8, y: 4)

                    Text("Sight-singing and ear training")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 28)
                .opacity(titleShown ? 1 : 0)
                .scaleEffect(titleShown ? 1 : 0.85)
                .offset(y: titleShown ? 0 : 16)
                .accessibilityElement(children: .combine)

                Spacer(minLength: 24)

                getStartedButton
                    .opacity(buttonShown ? 1 : 0)
                    .offset(y: buttonShown ? 0 : 24)
                    // Keep it tappable only once it's visible.
                    .allowsHitTesting(buttonShown)
                    .accessibilityHidden(!buttonShown)

                // Room for the "now we've got it" badge underneath the button.
                Spacer()
                    .frame(height: 84)
            }
            .padding(.horizontal, 32)
        }
        .task { await runIntro() }
    }

    // MARK: Background

    private var background: some View {
        ZStack {
            LinearGradient(colors: backgroundColors,
                           startPoint: .top,
                           endPoint: .bottom)
            // Soft glow behind the emblem.
            RadialGradient(colors: [Color.accentColor.opacity(colorScheme == .dark ? 0.35 : 0.22),
                                    .clear],
                           center: .center,
                           startRadius: 10,
                           endRadius: 320)
                .offset(y: -80)
                .scaleEffect(looping && !reduceMotion ? 1.12 : 1)
                .animation(looping && !reduceMotion
                           ? .easeInOut(duration: 3.2).repeatForever(autoreverses: true)
                           : .default,
                           value: looping)
        }
        .ignoresSafeArea()
    }

    private var backgroundColors: [Color] {
        if colorScheme == .dark {
            return [Color(red: 0.05, green: 0.06, blue: 0.16),
                    Color(red: 0.13, green: 0.09, blue: 0.30),
                    Color(red: 0.07, green: 0.16, blue: 0.26)]
        } else {
            return [Color(red: 0.95, green: 0.94, blue: 1.00),
                    Color(red: 0.86, green: 0.90, blue: 1.00),
                    Color(red: 0.84, green: 0.95, blue: 0.95)]
        }
    }

    private var titleColors: [Color] {
        if colorScheme == .dark {
            return [.white, Color(red: 0.78, green: 0.74, blue: 1.00)]
        } else {
            return [Color(red: 0.22, green: 0.16, blue: 0.55),
                    Color(red: 0.10, green: 0.42, blue: 0.62)]
        }
    }

    // MARK: Emblem: glowing circle, staff lines drawing in, a music note and a waveform

    private var emblem: some View {
        ZStack {
            Circle()
                .fill(.ultraThinMaterial)
                .overlay(Circle().strokeBorder(.white.opacity(colorScheme == .dark ? 0.18 : 0.6), lineWidth: 1))
                .shadow(color: Color.accentColor.opacity(0.30), radius: 24, y: 8)
                .frame(width: 200, height: 200)
                .scaleEffect(clefShown ? 1 : 0.7)
                .opacity(clefShown ? 1 : 0)

            // Five staff lines that draw in from left to right.
            StaffLinesShape()
                .trim(from: 0, to: staffDrawn ? 1 : 0)
                .stroke(Color.primary.opacity(0.28),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .frame(width: 160, height: 64)
                .offset(y: -14)

            Image(systemName: "music.note")
                .font(.system(size: 92, weight: .regular))
                .foregroundStyle(
                    LinearGradient(colors: [Color.accentColor, .purple],
                                   startPoint: .top,
                                   endPoint: .bottom)
                )
                .scaleEffect(clefShown ? 1 : 0.4)
                .rotationEffect(.degrees(clefShown ? 0 : -12))
                .opacity(clefShown ? 1 : 0)
                .offset(y: -14)

            // Pulsing waveform under the staff.
            Image(systemName: "waveform")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.pulse, options: .repeating, isActive: looping && !reduceMotion)
                .opacity(notesShown ? 0.9 : 0)
                .offset(y: 62)
        }
        .accessibilityHidden(true)
    }

    // MARK: Get Started

    private var getStartedButton: some View {
        Button {
            onGetStarted()
        } label: {
            HStack(spacing: 10) {
                Text("Get Started")
                    .font(.title3.weight(.semibold))
                Image(systemName: "arrow.right")
                    .font(.title3.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                LinearGradient(colors: [Color.accentColor, .purple],
                               startPoint: .leading,
                               endPoint: .trailing),
                in: Capsule()
            )
            .shadow(color: Color.accentColor.opacity(0.35), radius: 14, y: 6)
        }
        .buttonStyle(SplashPressStyle())
        .accessibilityHint("Opens the log in and sign up screen")
    }

    // MARK: Intro sequence

    @MainActor
    private func runIntro() async {
        guard !staffDrawn else { return }   // only play the intro once

        if reduceMotion {
            // Simple fade-in, no movement.
            withAnimation(.easeIn(duration: 0.4)) {
                staffDrawn = true
                clefShown = true
                notesShown = true
                titleShown = true
            }
            try? await Task.sleep(for: .milliseconds(400))
            withAnimation(.easeIn(duration: 0.4)) { buttonShown = true }
            return
        }

        withAnimation(.easeInOut(duration: 0.9)) { staffDrawn = true }
        try? await Task.sleep(for: .milliseconds(450))
        withAnimation(.spring(response: 0.7, dampingFraction: 0.65)) { clefShown = true }
        try? await Task.sleep(for: .milliseconds(450))
        withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) {
            titleShown = true
            notesShown = true
        }
        looping = true
        try? await Task.sleep(for: .milliseconds(550))
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { buttonShown = true }
    }
}

// MARK: - Staff lines

/// Five horizontal lines across the rectangle, joined so one `trim` draws them all in order.
private struct StaffLinesShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let spacing = rect.height / 4
        for index in 0..<5 {
            let y = rect.minY + CGFloat(index) * spacing
            // Alternate direction so the pen "snakes" from one line to the next.
            if index.isMultiple(of: 2) {
                path.move(to: CGPoint(x: rect.minX, y: y))
                path.addLine(to: CGPoint(x: rect.maxX, y: y))
            } else {
                path.move(to: CGPoint(x: rect.maxX, y: y))
                path.addLine(to: CGPoint(x: rect.minX, y: y))
            }
        }
        return path
    }
}

// MARK: - Floating notes

private struct FloatingNote: Identifiable {
    let id: Int
    let symbol: String
    let x: CGFloat          // 0...1 across the width
    let size: CGFloat
    let startY: CGFloat     // 0...1 down the height, where the note starts
    let travel: CGFloat     // how far up it drifts, in points
    let duration: Double
    let opacity: Double

    static let all: [FloatingNote] = [
        FloatingNote(id: 0, symbol: "music.note", x: 0.12, size: 26, startY: 0.62, travel: 70, duration: 5.0, opacity: 0.35),
        FloatingNote(id: 1, symbol: "music.quarternote.3", x: 0.86, size: 34, startY: 0.55, travel: 90, duration: 6.0, opacity: 0.30),
        FloatingNote(id: 2, symbol: "music.note.list", x: 0.20, size: 22, startY: 0.30, travel: 50, duration: 5.5, opacity: 0.25),
        FloatingNote(id: 3, symbol: "music.note", x: 0.80, size: 20, startY: 0.22, travel: 60, duration: 4.5, opacity: 0.30),
        FloatingNote(id: 4, symbol: "music.quarternote.3", x: 0.10, size: 24, startY: 0.80, travel: 60, duration: 6.5, opacity: 0.22),
        FloatingNote(id: 5, symbol: "music.note", x: 0.90, size: 28, startY: 0.78, travel: 80, duration: 5.2, opacity: 0.28)
    ]
}

private struct FloatingNotesLayer: View {
    /// True once the intro is done; starts the drifting loop.
    let active: Bool

    var body: some View {
        GeometryReader { geo in
            ForEach(FloatingNote.all) { note in
                Image(systemName: note.symbol)
                    .font(.system(size: note.size))
                    .foregroundStyle(Color.accentColor)
                    .opacity(active ? note.opacity : 0)
                    .rotationEffect(.degrees(active ? 8 : -8))
                    .position(x: geo.size.width * note.x,
                              y: geo.size.height * note.startY - (active ? note.travel : 0))
                    .animation(active
                               ? .easeInOut(duration: note.duration)
                                   .repeatForever(autoreverses: true)
                                   .delay(Double(note.id) * 0.3)
                               : .easeIn(duration: 0.6),
                               value: active)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Button press style

/// Slightly shrinks the button while it's pressed.
private struct SplashPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

#Preview("Splash") {
    SplashView(onGetStarted: {})
        .nameOverlay(lift: 16)
}

#Preview("Splash – Dark") {
    SplashView(onGetStarted: {})
        .nameOverlay(lift: 16)
        .preferredColorScheme(.dark)
}
