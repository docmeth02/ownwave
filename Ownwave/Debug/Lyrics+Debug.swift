//
//  Lyrics+Debug.swift
//  Ownwave
//

#if DEBUG
  import SwiftUI

  // Simulator verification only. FLO_DEBUG_LYRICS=1 shows the lyrics as Now
  // Playing opens (with FLO_DEBUG_SCREEN=nowplaying).
  // FLO_DEBUG_LYRICS_ACTION=close then closes them two seconds later as the
  // panel's handle does.
  extension NowPlayingView {
    func runDebugLyrics(in scene: SceneModel) async {
      let env = ProcessInfo.processInfo.environment
      guard env["FLO_DEBUG_LYRICS"] == "1" else { return }
      scene.showsLyrics = true
      guard env["FLO_DEBUG_LYRICS_ACTION"] == "close" else { return }
      try? await Task.sleep(for: .seconds(2))
      scene.toggleLyrics()
      debugLog("lyrics hook: shown \(scene.showsLyrics), queue \(scene.showsQueue)")
    }
  }

  // FLO_DEBUG_LYRICS_SAMPLE=plain|synced|words|none|loading|offline[:<seconds>]
  // draws that state with a made-up text, held at that position of the song.
  extension LyricsView {
    struct DebugSample {
      let answer: LyricsStore.Answer?
      let position: Double
      let canReachServer: Bool
    }

    static let debugSample: DebugSample? = {
      guard let value = ProcessInfo.processInfo.environment["FLO_DEBUG_LYRICS_SAMPLE"] else {
        return nil
      }
      let parts = value.split(separator: ":")
      let answer: LyricsStore.Answer? =
        switch parts.first {
        case "plain", "synced", "words": .found(debugLyrics(form: parts[0]))
        case "none": LyricsStore.Answer.none
        case "offline": .unavailable
        default: nil
        }
      return DebugSample(
        answer: answer, position: parts.dropFirst().first.flatMap { Double($0) } ?? 0,
        canReachServer: parts.first != "offline")
    }()

    /// A line every four seconds, its words sung evenly through the first
    /// three.
    private static func debugLyrics(form: Substring) -> Lyrics {
      let text = """
        Morning trains are humming low
        Paper boats in melted snow
        I left a lantern by the door
        For anyone who walks the shore


        [Chorus]
        Carry me over the copper hills
        Until the river of traffic stills
        We are the echo, we are the bell
        We are the story the harbours tell

        Window lights go one by one
        Counting backwards to the sun
        Every street a quiet drum
        Calling out for us to come

        [Chorus]
        Carry me over the copper hills
        Until the river of traffic stills
        """
      let lines = text.components(separatedBy: "\n").enumerated().map { index, line in
        let start = Double(index) * 4
        let words = line.split(separator: " ")
        let length = 3 / Double(max(words.count, 1))
        return Lyrics.Line(
          text: line, start: form == "plain" ? nil : start,
          words: form != "words" || line.hasPrefix("[")
            ? []
            : words.enumerated().map { place, word in
              Lyrics.Word(
                text: place + 1 < words.count ? word + " " : String(word),
                start: start + Double(place) * length, end: start + Double(place + 1) * length)
            })
      }
      return Lyrics(lines: lines, isSynced: form != "plain")
    }
  }
#endif
