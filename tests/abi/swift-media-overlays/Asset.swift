// SPDX-License-Identifier: MIT
import AVFoundation
import CoreMedia
import Darwin
import Foundation
import _Concurrency

@main
struct Probe {
    static func trackLoadFails(_ asset: AVAsset, property: AVAsyncProperty<AVAsset, [AVAssetTrack]>) async -> Bool {
        do {
            _ = try await asset.load(property)
            return false
        } catch {
            guard let underlying = error._getEmbeddedNSError() as? NSError else { return false }
            return underlying.code == -11800 && underlying.domain == "AVFoundationErrorDomain"
        }
    }

    static func main() async throws {
        let media = URL(fileURLWithPath: CommandLine.arguments[1])
        let asset: AVAsset = AVURLAsset(url: media._bridgeToObjectiveC(), options: nil)!
        let tracksProperty: AVAsyncProperty<AVAsset, [AVAssetTrack]> = .tracks
        guard case .notYetLoaded = asset.status(of: tracksProperty) else {
            fatalError("Track status did not start unloaded")
        }
        let (duration, tracks) = try await asset.load(.duration, tracksProperty)
        precondition(abs(duration.seconds - 1.2) < 0.000001)
        precondition(tracks.count == 2 && Set(tracks.map(\.trackID)).count == 2)
        let kinds = Set(tracks.compactMap(\.mediaType))
        precondition(kinds == ["vide", "soun"])
        guard case .loaded(let cached) = asset.status(of: tracksProperty) else {
            fatalError("Track status did not become loaded")
        }
        precondition(cached.first === tracks.first && cached.last === tracks.last)
        let (firstTime, repeated, lastTime) = try await asset.load(.duration, tracksProperty, .duration)
        precondition(firstTime == duration && lastTime == duration && repeated.first === tracks.first)

        let missingPath = CommandLine.arguments[2]
        let missing = URL(fileURLWithPath: missingPath)
        let removed: AVAsset = AVURLAsset(url: missing._bridgeToObjectiveC(), options: nil)!
        precondition(missingPath.withCString { unlink($0) } == 0)
        async let firstFailure = trackLoadFails(removed, property: tracksProperty)
        async let secondFailure = trackLoadFails(removed, property: tracksProperty)
        let (firstFailed, secondFailed) = await (firstFailure, secondFailure)
        precondition(firstFailed && secondFailed)
        guard case .failed(let failure) = removed.status(of: tracksProperty) else {
            fatalError("Missing media never reported a track failure")
        }
        precondition(failure.code == -11800)
        print("Swift AVFoundation batch loaded duration and two real media tracks")
    }
}
