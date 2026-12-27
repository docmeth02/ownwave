//
//  LyricsPanel.swift
//  Ownwave
//

import SwiftUI

/// The lyrics over the Up Next panel of a wide window. A pull down on its
/// header or at the text's top closes it, and so does a tap on its handle:
/// a Mac takes a drag at the top of its window for moving the window.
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
        .reach()
        .onTapGesture(perform: close)
        .accessibilityElement()
        .accessibilityLabel("Close lyrics")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { close() }
      HStack(spacing: 8) {
        PanelTitle(title: "Lyrics", detail: song.title)
        actions
      }
    }
    .panelHeader()
    .gesture(UpNextPanel.pull { open in if !open { close() } })
  }
}

/// The microphone that shows and hides the lyrics, tinted while they show.
struct LyricsButton: View {
  let tint: Color

  @EnvironmentObject private var scene: SceneModel
  @Environment(\.palette) private var palette

  var body: some View {
    GlassCircle(systemImage: Glyph.lyrics) { scene.show(lyrics: !scene.showsLyrics) }
      .foregroundStyle(scene.showsLyrics ? tint : palette.text)
      .accessibilityLabel("Lyrics")
      .accessibilityAddTraits(scene.showsLyrics ? .isSelected : [])
  }
}
