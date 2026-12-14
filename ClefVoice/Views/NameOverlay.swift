//
//  NameOverlay.swift
//  ClefVoice
//
//  Created by temp on 12/6/26.
//

import Foundation

import SwiftUI

/// A small "now we've got it" badge that floats near the bottom of a screen.
/// It ignores touches (allowsHitTesting(false)), so every button underneath
/// still works, and VoiceOver skips it.
struct NameOverlay: ViewModifier {
    /// Extra points above the bottom safe area (the tab bar or home indicator).
    /// Each screen passes its own value so the badge sits clear of that screen's UI.
    var lift: CGFloat = 12

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            Text("Renee Raven Z23596812")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .opacity(0.85)
                .padding(.bottom, lift)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(.easeInOut(duration: 0.3), value: lift)
        }
    }
}

extension View {
    /// Adds the name badge. Raise `lift` on screens with bottom buttons.
    func nameOverlay(lift: CGFloat = 12) -> some View {
        modifier(NameOverlay(lift: lift))
    }
}

