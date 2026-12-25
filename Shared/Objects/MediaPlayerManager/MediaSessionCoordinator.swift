//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

/// Decides what happens to playback requests of a session that is shared with others.
/// Requests are not applied to the player until the coordinator does so.
@MainActor
protocol MediaSessionCoordinator: AnyObject {

    func mediaSession(
        _ mediaSession: MediaSession,
        didRequestPlayback status: MediaSession.PlaybackRequestStatus,
        origin: MediaSession.PlaybackRequestOrigin
    )

    func mediaSession(_ mediaSession: MediaSession, didRequestSeekTo position: Duration)

    /// - Returns: Whether the coordinator will play the item. Otherwise, the session loads it by itself.
    func mediaSession(_ mediaSession: MediaSession, didRequestItem intent: PlaybackIntent) -> Bool

    func mediaSessionDidEndItem(_ mediaSession: MediaSession)
}
