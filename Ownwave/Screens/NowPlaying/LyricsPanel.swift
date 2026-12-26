//
//  LyricsPanel.swift
//  Ownwave
//

import SwiftUI

/// The lyrics over the Up Next panel of a wide window. A tap on its header
/// and a pull down there or at the text's top close it.
struct LyricsPanel<Actions: View>: View {
  let song: QueueEntity
  let close: () -> Void
  /// The buttons that end the title row, where the panel has any.
  @ViewBuilder let actions: Actions

  var body: some View {
    VStack(spacing: 0) {
      header
      LyricsView(songId: song.id ?? "", font: .panelLyrics, close: close)
        .id(song.objectID)
        .padding(.horizontal, UpNextPanel.margin)
    }
    .upNextPanel()
    .accessibilityAction(.escape, close)
  }

  private var header: some View {
    VStack(spacing: 8) {
      PanelHandle()
        .accessibilityElement()
        .accessibilityLabel("Close lyrics")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { close() }
      HStack(spacing: 8) {
        PanelTitle(title: "Lyrics", detail: song.title)
        actions
      }
    }
    .padding(.top, 10)
    .padding(.horizontal, UpNextPanel.margin)
    .padding(.bottom, 6)
    .contentShape(Rectangle())
    .onTapGesture(perform: close)
    .gesture(
      DragGesture(minimumDistance: 10).onEnded {
        if $0.translation.height > NowPlayingView.threshold / 2 { close() }
      })
  }
}

/// The microphone that shows and hides the lyrics, tinted while they show.
struct LyricsButton: View {
  let tint: Color

  @EnvironmentObject private var scene: SceneModel
  @Environment(\.palette) private var palette

  var body: some View {
    GlassCircle(systemImage: Glyph.lyrics, action: scene.toggleLyrics)
      .foregroundStyle(scene.showsLyrics ? tint : palette.text)
      .accessibilityLabel("Lyrics")
      .accessibilityAddTraits(scene.showsLyrics ? .isSelected : [])
  }
}
