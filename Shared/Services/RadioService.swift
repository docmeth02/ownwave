//
//  RadioService.swift
//  Ownwave
//

import Alamofire
import Foundation

class RadioService {
  static let shared = RadioService()

  func getAllRadios() async throws -> [Radio] {
    let response: DataResponse<SubsonicEnvelope<RadioList>, AFError> =
      await APIManager.shared.subsonicRequest(
        endpoint: API.SubsonicEndpoint.radios, parameters: nil)
    return try response.result.get().payload { $0?.internetRadioStation ?? [] }
  }

  func getSimilarSongs(id: String, count: Int = 100) async throws -> [Song] {
    let params: [String: Any] = ["id": id, "count": count]

    let response: DataResponse<SubsonicEnvelope<SubsonicSongList<SimilarSongsKey>>, AFError> =
      await APIManager.shared.subsonicRequest(
        endpoint: API.SubsonicEndpoint.similarSongs, parameters: params)
    return await SmartPlaybackService.shared.byArtistInChosenLibrary(
      try response.result.get().payload { $0?.songs ?? [] })
  }

  /// The artist's most played songs, looked up by id (OpenSubsonic
  /// topSongsByArtistId), so artists that share a name stay apart. Like the
  /// similar songs they keep to the music library chosen. The server has no
  /// such filter for either, so more are asked for than `count` while one
  /// is chosen.
  func getTopSongs(artistId: String, count: Int = 20) async throws -> [Song] {
    let asked = UserDefaultsManager.musicLibrary == nil ? count : count * 3
    let params: [String: Any] = ["id": artistId, "count": asked]

    let response: DataResponse<SubsonicEnvelope<SubsonicSongList<TopSongsKey>>, AFError> =
      await APIManager.shared.subsonicRequest(
        endpoint: API.SubsonicEndpoint.topSongs, parameters: params)
    let songs = await SmartPlaybackService.shared.byArtistInChosenLibrary(
      try response.result.get().payload { $0?.songs ?? [] })
    return Array(songs.prefix(count))
  }
}
