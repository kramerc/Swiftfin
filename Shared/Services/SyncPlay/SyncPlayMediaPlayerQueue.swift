//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Combine
import Foundation
import JellyfinAPI

/// Mirrors the queue of a group, which the server owns.
@MainActor
@Observable
final class SyncPlayMediaPlayerQueue: MediaPlayerQueue {

    private static let pageSize = 50

    @ObservationIgnored
    private var loadTask: AnyCancellable?

    private var currentPlaylistItemID: String?
    private(set) var items: [ItemEntry] = []
    @ObservationIgnored
    private weak var mediaSession: MediaSession?
    private var playlist: [SyncPlayQueueItem] = []
    private var repeatsAll = false
    private(set) var state: MediaPlayerQueueState = .initial
    @ObservationIgnored
    private weak var userSession: UserSession?

    init(userSession: UserSession) {
        self.userSession = userSession
    }

    /// The group decides the current item, or the session itself once it left the group.
    private var currentIndex: Int? {
        if mediaSession?.isCoordinated == false {
            let itemID = mediaSession?.item.id

            return items.firstIndex { $0.id.occurrence == currentPlaylistItemID && $0.itemID == itemID }
                ?? items.firstIndex { $0.itemID == itemID }
        }

        return items.firstIndex { $0.id.occurrence == currentPlaylistItemID }
    }

    var currentEntryID: ItemEntry.ID? {
        currentIndex.map { items[$0].id }
    }

    var nextItem: PlaybackIntent? {
        guard let currentIndex else { return nil }

        return (items[safe: currentIndex + 1] ?? (repeatsAll ? items.first : nil)).map(makeIntent(for:))
    }

    var previousItem: PlaybackIntent? {
        guard let currentIndex, currentIndex > 0 else { return nil }

        return makeIntent(for: items[currentIndex - 1])
    }

    /// Keeps track of the entry after leaving the group, since an item can be in the queue more than once.
    func resolve(_ intent: PlaybackIntent, userSession: UserSession) async throws -> PlaybackIntent {
        if mediaSession?.isCoordinated == false, let playlistItemID = intent.item.playlistItemID {
            currentPlaylistItemID = playlistItemID
        }

        return intent
    }

    func observe(_ mediaSession: MediaSession) -> AnyCancellable {
        self.mediaSession = mediaSession

        return AnyCancellable { [weak self] in
            MainActor.assumeIsolated {
                self?.mediaSession = nil
            }
        }
    }

    func select(_ entry: ItemEntry) {
        guard items.contains(entry) else { return }

        mediaSession?.playNewItem(intent: makeIntent(for: entry))
    }

    func update(playlist: [SyncPlayQueueItem], currentPlaylistItemID: String?, repeatsAll: Bool) {
        self.currentPlaylistItemID = currentPlaylistItemID
        self.repeatsAll = repeatsAll

        guard self.playlist != playlist else { return }

        self.playlist = playlist
        refresh()
    }

    func refresh() {
        guard let userSession else { return }

        let playlist = playlist
        if items.isEmpty {
            state = .loading
        }

        loadTask = Task { [weak self] in
            do {
                let entries = try await Self.load(playlist, userSession: userSession)
                try Task.checkCancellation()

                self?.items = entries
                self?.state = .content
            } catch {
                guard !Task.isCancelled else { return }

                self?.items = []
                self?.state = .error
            }
        }
        .asAnyCancellable()
    }

    private static func load(_ playlist: [SyncPlayQueueItem], userSession: UserSession) async throws -> [ItemEntry] {
        let itemIDs = Array(Set(playlist.compactMap(\.itemID)))
        var records: [String: ItemRecord] = [:]

        for start in stride(from: 0, to: itemIDs.count, by: pageSize) {
            var parameters = Paths.GetItemsParameters()
            parameters.userID = userSession.user.id
            parameters.ids = Array(itemIDs[start ..< min(start + pageSize, itemIDs.count)])
            parameters.enableUserData = true
            parameters.fields = PosterSubtitleField.itemFields

            let response = try await userSession.send(Paths.getItems(parameters: parameters))
            try Task.checkCancellation()

            for record in response.items {
                records[record.id] = record
            }
        }

        return playlist.compactMap { item in
            item.itemID
                .flatMap { records[$0] }
                .map { ItemEntry(item: $0, occurrence: item.playlistItemID) }
        }
    }

    private func makeIntent(for entry: ItemEntry) -> PlaybackIntent {
        var configuration = MediaPlaybackConfiguration()
        configuration.startSeconds = .zero
        if let mediaSession {
            configuration.requestedBitrate = mediaSession.playbackBitrate
        }

        return PlaybackIntent(item: entry.snapshot, configuration: configuration, queue: self)
    }
}
