//
//  LyricsView.swift
//  Ownwave
//

import SwiftUI

/// The song's lyrics, over the cover's place or in a panel. Synced ones
/// scroll with the song and seek it at a tap. Its owner gives it a new
/// identity per queue entry, so nothing of one song shows over the next.
struct LyricsView: View {
  let songId: String
  let font: Font
  /// What a pull down at the top does; nil where the lyrics stay.
  var close: (() -> Void)?

  @EnvironmentObject private var player: PlayerViewModel
  @Environment(\.palette) private var palette
  /// Nil while the first answer is on its way.
  @State private var answer: LyricsStore.Answer?
  @State private var canReachServer = ConnectivityMonitor.shared.canReachServer

  var body: some View {
    Group {
      switch answer {
      case nil: skeleton
      case .found(let lyrics):
        LyricsText(lyrics: lyrics, font: font, close: close, clock: player.clock)
      case .none?: message("No lyrics for this song")
      case .unavailable:
        message(canReachServer ? "Could not load the lyrics" : .notAvailableOffline)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onReceive(ConnectivityMonitor.shared.canReachServerChanges) { canReachServer = $0 }
    // Asks again once the server answers: a kept answer returns at once.
    .task(id: canReachServer) { await load() }
  }

  private func load() async {
    #if DEBUG
      if let sample = Self.debugSample {
        (answer, canReachServer) = (sample.answer, sample.canReachServer)
        return
      }
    #endif
    answer = LyricsStore.shared.kept(for: songId)
    let loaded = await LyricsStore.shared.lyrics(for: songId)
    guard !Task.isCancelled else { return }
    answer = loaded
  }

  private func message(_ text: String) -> some View {
    StateView(kind: .empty(text), systemImage: Glyph.lyrics)
  }

  private var skeleton: some View {
    VStack(alignment: .leading, spacing: LyricsText.spacing) {
      ForEach([220, 270, 180, 240], id: \.self) { width in
        Text(" ")
          .font(font)
          .frame(maxWidth: width)
          .background(palette.hairline, in: RoundedRectangle(cornerRadius: 8))
      }
    }
    .padding(.top, LyricsText.fade)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .accessibilityElement()
    .accessibilityLabel("Loading lyrics")
  }
}

/// The lines in a scroll view. Synced ones keep the line being sung about a
/// third from the top, until a scroll by hand holds them for a moment.
private struct LyricsText: View {
  let lyrics: Lyrics
  let font: Font
  let close: (() -> Void)?
  /// Observed, so a seek moves the highlight of a paused song too.
  @ObservedObject var clock: PlayerClock

  @EnvironmentObject private var player: PlayerViewModel
  @Environment(\.palette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isFollowing = true
  @State private var phase = ScrollPhase.idle

  static let spacing: CGFloat = 14
  /// How far the text fades out at the top and the bottom.
  static let fade: CGFloat = 28
  /// How long a scroll by hand holds the text.
  private static let hold: Duration = .seconds(4)

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        // Lines need no more than five looks a second; the line being sung
        // redraws its words itself.
        TimelineView(
          .animation(minimumInterval: 0.2, paused: !lyrics.isSynced || !player.isPlaying)
        ) { _ in
          let current = lyrics.lineIndex(at: position)
          lines(current)
            .onChange(of: lyrics.isSynced && isFollowing ? current ?? 0 : nil, initial: true) {
              old, line in
              guard let line else { return }
              // The first one is where the text opens.
              withAnimation(reduceMotion || old == line ? nil : .smooth(duration: 0.5)) {
                proxy.scrollTo(line, anchor: UnitPoint(x: 0.5, y: 0.33))
              }
            }
        }
        .padding(.vertical, Self.fade)
      }
    }
    .scrollIndicators(.hidden)
    .onScrollPhaseChange { old, new, context in
      phase = new
      if new == .interacting { isFollowing = false }
      let geometry = context.geometry
      if old == .interacting,
        geometry.contentOffset.y + geometry.contentInsets.top < -NowPlayingView.threshold
      {
        close?()
      }
    }
    .task(id: phase) {
      guard phase == .idle, !isFollowing, (try? await Task.sleep(for: Self.hold)) != nil
      else { return }
      isFollowing = true
    }
    .mask {
      VStack(spacing: 0) {
        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
          .frame(height: Self.fade)
        Color.black
        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
          .frame(height: Self.fade)
      }
    }
  }

  private var position: Double {
    #if DEBUG
      if let sample = LyricsView.debugSample { return sample.position }
    #endif
    return player.position
  }

  private func lines(_ current: Int?) -> some View {
    VStack(alignment: .leading, spacing: Self.spacing) {
      ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
        if !line.isBlank {
          row(line, isCurrent: index == current)
        } else if index > 0, !lyrics.lines[index - 1].isBlank {
          // One gap for a pause, however many empty lines it has.
          Color.clear.frame(height: Self.spacing)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private func row(_ line: Lyrics.Line, isCurrent: Bool) -> some View {
    if let section = line.section {
      Text(section).font(.meta.weight(.semibold)).foregroundStyle(palette.secondary)
    } else if let start = line.start {
      Button {
        seek(to: start)
      } label: {
        Group {
          if isCurrent, !line.words.isEmpty {
            TimelineView(.animation(paused: !player.isPlaying)) { _ in
              SungWords(words: line.words, position: position)
            }
          } else {
            Text(line.text)
              .foregroundStyle(isCurrent ? palette.text : palette.secondary)
              .animation(.smooth(duration: 0.3), value: isCurrent)
          }
        }
        .lyricLine(font)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(line.text)
      .accessibilityAddTraits(isCurrent ? .isSelected : [])
      .accessibilityHint("Plays from here")
    } else {
      Text(line.text).foregroundStyle(palette.text).lyricLine(font)
    }
  }

  private func seek(to start: Double) {
    guard player.totalDuration > 0 else { return }
    player.seek(to: start / player.totalDuration)
    isFollowing = true
  }
}

/// A line whose words fill in as they are sung: the muted text under the
/// same text in the full color, drawn as far as each word is sung.
private struct SungWords: View {
  let words: [Lyrics.Word]
  let position: Double

  @Environment(\.palette) private var palette

  var body: some View {
    let text = words.reduce(Text(verbatim: "")) { line, word in
      let word = Text(verbatim: word.text)
        .customAttribute(Sung(progress: word.progress(at: position)))
      return Text("\(line)\(word)")
    }
    text
      .foregroundStyle(palette.secondary)
      .overlay { text.foregroundStyle(palette.text).textRenderer(SungRenderer()) }
  }

  private struct Sung: TextAttribute {
    let progress: Double
  }

  private struct SungRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
      for run in layout.flatMap({ $0 }) {
        guard let progress = run[Sung.self]?.progress, progress > 0 else { continue }
        guard progress < 1 else {
          context.draw(run)
          continue
        }
        var word = context
        var sung = run.typographicBounds.rect
        sung.size.width *= progress
        word.clip(to: Path(sung))
        word.draw(run)
      }
    }
  }
}

extension View {
  fileprivate func lyricLine(_ font: Font) -> some View {
    self.font(font)
      .multilineTextAlignment(.leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
  }
}

extension Font {
  /// A line of lyrics in the cover's place.
  static let lyrics = brand(22, relativeTo: .title2)
  /// A line of lyrics in a wide window's panel.
  static let panelLyrics = brand(30, relativeTo: .title)
}
