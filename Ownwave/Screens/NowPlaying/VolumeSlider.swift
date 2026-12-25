//
//  VolumeSlider.swift
//  Ownwave
//

import MediaPlayer
import SwiftUI

/// The system's volume slider in the accent, between a quiet and a loud
/// speaker; it moves the device's volume as its buttons do, and follows
/// them. The Mac build has none: a Mac's volume belongs to its menu bar and
/// keyboard.
struct VolumeSlider: View {
  static let isAvailable = !AppPlatform.isMac
  /// Its height, which the player keeps room for.
  static let height: CGFloat = 34

  @Environment(\.palette) private var palette

  var body: some View {
    HStack(spacing: 12) {
      speaker("speaker.fill")
      Group {
        #if DEBUG
          // The simulator draws no system slider.
          if Self.debugStandIn {
            Self.debugTrack(palette)
          } else {
            SystemSlider(tint: UIColor(palette.accent))
          }
        #else
          SystemSlider(tint: UIColor(palette.accent))
        #endif
      }
      .frame(maxWidth: .infinity)
      speaker("speaker.wave.3.fill")
    }
    .frame(height: Self.height)
  }

  private func speaker(_ systemImage: String) -> some View {
    Image(systemName: systemImage)
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(palette.secondary)
      .frame(width: 22)
      .accessibilityHidden(true)
  }

  private struct SystemSlider: UIViewRepresentable {
    let tint: UIColor

    func makeUIView(context: Context) -> MPVolumeView {
      let view = MPVolumeView()
      // AirPlay has its own button in the player's header. The property is
      // deprecated, so it is set by name while the class still has it.
      if view.responds(to: NSSelectorFromString("setShowsRouteButton:")) {
        view.setValue(false, forKey: "showsRouteButton")
      }
      return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
      view.tintColor = tint
    }
  }
}
