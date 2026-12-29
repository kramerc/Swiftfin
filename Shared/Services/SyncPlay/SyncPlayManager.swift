//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Combine
import FactoryKit
import Foundation
import Get
import JellyfinAPI
import Logging

/// Keeps playback in time with the other members of a SyncPlay group.
///
/// Requests from this device are sent to the server. Playback only changes once the server
/// answers with a command, which every member runs at the same moment.
@MainActor
@Observable
final class SyncPlayManager {

    struct Group: Equatable {

        let id: String
        let name: String
        var participants: [String]
        var state: GroupStateType
    }

    /// Why this device does not follow the group. The group does not wait for it meanwhile.
    enum Hold: Equatable {

        case closed
        case failed
        case interrupted
    }

    private static let clockIntervals: (fast: Duration, slow: Duration) = (.seconds(1), .seconds(60))
    private static let positionTolerance: TimeInterval = 0.3
    private static let responseTimeout: Duration = .seconds(6)
    private static let seekDebounce: Duration = .milliseconds(250)
    private static let stallThreshold: Duration = .seconds(1)

    private(set) var group: Group?
    private(set) var hold: Hold?
    private(set) var isFollowing = false

    @ObservationIgnored
    let messages = PassthroughSubject<String, Never>()

    @ObservationIgnored
    private let logger = Logger.swiftfin()
    @ObservationIgnored
    private weak var userSession: UserSession?
    @ObservationIgnored
    private var serviceObservations: Set<AnyCancellable> = []

    // Group

    @ObservationIgnored
    private var clock = SyncPlayClock()
    @ObservationIgnored
    private var clockTask: AnyCancellable?
    @ObservationIgnored
    private var joinedAt: Date = .distantPast
    @ObservationIgnored
    private var playQueue: PlayQueueUpdate?
    @ObservationIgnored
    private var playQueueReceivedAt: Date = .distantPast
    @ObservationIgnored
    private var queue: SyncPlayMediaPlayerQueue?
    @ObservationIgnored
    private var requestTask: Task<Void, Never>?
    /// Whether the group plays, or will once every member is ready.
    @ObservationIgnored
    private var wantsPlaying = false {
        didSet {
            if !wantsPlaying {
                mediaSession?.isAwaitingCoordinator = false
            }
        }
    }

    @ObservationIgnored
    private var isSharingCurrentItem = false
    @ObservationIgnored
    private var requestedConfiguration: (itemID: String, configuration: MediaPlaybackConfiguration)?
    @ObservationIgnored
    private var queueRequestTask: AnyCancellable?

    // Playback

    @ObservationIgnored
    private weak var mediaSession: MediaSession?
    @ObservationIgnored
    private var sessionObservations: Set<AnyCancellable> = []
    @ObservationIgnored
    private var loadTask: AnyCancellable?
    @ObservationIgnored
    private var loadedPlaylistItemID: String?
    @ObservationIgnored
    private var isStoppingForGroup = false
    @ObservationIgnored
    private var hasEnded = false
    /// Whether this device reported buffering, and the group has not sent a command since.
    @ObservationIgnored
    private var isRecovering = false
    /// The server waits for this device to report that it is ready.
    @ObservationIgnored
    private var needsReady = false
    @ObservationIgnored
    private var stallTask: AnyCancellable?
    @ObservationIgnored
    private var positionDate: Date = .distantPast

    // Commands

    @ObservationIgnored
    private var lastCommand: SendCommand?
    @ObservationIgnored
    private var commandTask: AnyCancellable?
    @ObservationIgnored
    private var repeatedSeeks = 0
    @ObservationIgnored
    private var requestedSeek: Duration?
    @ObservationIgnored
    private var seekRequestTask: AnyCancellable?
    @ObservationIgnored
    private var seekRequestedAt: Date = .distantPast

    // Correction

    @ObservationIgnored
    private var isCorrecting = false
    @ObservationIgnored
    private var correctedAt: Date = .distantPast
    @ObservationIgnored
    private var corrector = SyncPlayCorrector()
    @ObservationIgnored
    private var rateTask: AnyCancellable?

    @ObservationIgnored
    @Injected(\.mediaPlayerManager)
    private var mediaPlayerManager

    var canCreateGroups: Bool {
        access == .createAndJoinGroups
    }

    var canJoinGroups: Bool {
        access != SyncPlayUserAccessType.none
    }

    private var access: SyncPlayUserAccessType {
        userSession?.userData.policy?.syncPlayAccess ?? .createAndJoinGroups
    }

    /// Whether the group has something to watch that this device does not show.
    var canResume: Bool {
        group != nil && !isFollowing && group?.state != .idle
    }

    private var currentQueueItem: SyncPlayQueueItem? {
        guard let index = playQueue?.playingItemIndex, index >= 0 else { return nil }

        return playQueue?.playlist?[safe: index]
    }

    static func canShare(_ item: BaseItemDto) -> Bool {
        item.id != nil && item.mediaType == .video && !item.isLiveStream && item.type != .program && item.type != .tvChannel
    }
}

// MARK: - Service

extension SyncPlayManager: UserSessionService {

    func willStart(userSession: UserSession) async {
        self.userSession = userSession
    }

    func didStart(userSession: UserSession) {
        let socket = userSession.serverSocketManager

        socket.syncPlayMessages
            .sink { [weak self] message in
                MainActor.assumeIsolated {
                    self?.receive(message)
                }
            }
            .store(in: &serviceObservations)

        socket.isConnected
            .removeDuplicates()
            .dropFirst()
            .filter(\.self)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.rejoin()
                }
            }
            .store(in: &serviceObservations)
    }

    func willStop(userSession: UserSession) {
        if group != nil {
            // The user session is about to be released, so the request needs its own client.
            let client = userSession.client
            Task { try? await client.send(Paths.syncPlayLeaveGroup) }
        }

        didLeave()
        serviceObservations.removeAll()
    }
}

// MARK: - Groups

extension SyncPlayManager {

    func groups() async throws -> [GroupInfoDto] {
        guard let userSession else { throw UserSessionError.missingCurrentSession }

        return try await userSession.client.send(Paths.syncPlayGetGroups).value
    }

    func createGroup(name: String) async throws {
        // A pending request to leave would otherwise leave the new group.
        await requestTask?.value
        let client = try connectedClient()

        isSharingCurrentItem = true
        do {
            _ = try await client.send(Paths.syncPlayCreateGroup(.init(groupName: name)))
        } catch {
            isSharingCurrentItem = false
            throw error
        }
    }

    func joinGroup(id: String) async throws {
        isSharingCurrentItem = false
        await requestTask?.value
        try await connectedClient().send(Paths.syncPlayJoinGroup(.init(groupID: id)))
    }

    func leaveGroup() {
        guard group != nil else { return }

        send(Paths.syncPlayLeaveGroup)
        didLeave()
    }

    /// Follow the group again after closing the player.
    func resume() {
        guard group != nil else { return }

        follow()
    }

    /// Commands arrive through the socket, so a group cannot be followed without it.
    private func connectedClient() throws -> JellyfinClient {
        guard let userSession else { throw UserSessionError.missingCurrentSession }
        guard userSession.serverSocketManager.isConnected.value else { throw ErrorMessage(L10n.syncPlayNotConnected) }

        return userSession.client
    }

    /// The server removes a member when its socket closes.
    private func rejoin() {
        guard let group else { return }

        logger.info("Rejoining the SyncPlay group")
        send(Paths.syncPlayJoinGroup(.init(groupID: group.id)))
    }

    private func didJoin(_ info: GroupInfoDto) {
        guard let id = info.groupID, let userSession else { return }

        let isRejoining = group?.id == id
        if !isRejoining {
            didLeave()
        }

        group = Group(
            id: id,
            name: info.groupName ?? L10n.syncPlay,
            participants: info.participants ?? [],
            state: info.state ?? .idle
        )
        joinedAt = info.lastUpdatedAt ?? .distantPast
        lastCommand = nil

        guard !isRejoining else {
            if hold != nil {
                setIgnoresWait(true)
            }
            return
        }

        queue = SyncPlayMediaPlayerQueue(userSession: userSession)
        startClock()
        messages.send(L10n.syncPlayJoinedGroup(info.groupName ?? L10n.syncPlay))

        if isSharingCurrentItem,
           let current = mediaPlayerManager.currentSession,
           current.hasActivePlayback,
           Self.canShare(current.item) {
            var intent = current.currentIntent()
            intent.configuration.startSeconds = current.seconds
            play(intent)
        }
        isSharingCurrentItem = false
    }

    private func didLeave() {
        detach()
        group = nil
        hold = nil
        clockTask = nil
        clock = .init()
        loadTask = nil
        lastCommand = nil
        playQueue = nil
        queue = nil
        queueRequestTask = nil
        requestedConfiguration = nil
        wantsPlaying = false
    }

    private func startClock() {
        clockTask = Task { [weak self] in
            var measurements = 0

            while !Task.isCancelled {
                guard let client = self?.userSession?.client else { return }

                do {
                    let requestSent = Date.now
                    let response = try await client.send(Paths.getUtcTime).value
                    let responseReceived = Date.now
                    guard !Task.isCancelled, let self else { return }

                    if let requestReceived = response.requestReceptionTime, let responseSent = response.responseTransmissionTime {
                        clock.add(.init(
                            requestSent: requestSent,
                            requestReceived: requestReceived,
                            responseSent: responseSent,
                            responseReceived: responseReceived
                        ))
                        measurements += 1
                        clockDidUpdate(isFirst: measurements == 1)

                        try await client.send(Paths.syncPlayPing(.init(ping: clock.ping)))
                    }
                } catch {
                    self?.logger.debug("Unable to measure the server clock: \(error.localizedDescription)")
                }

                try? await Task.sleep(for: measurements < 4 ? Self.clockIntervals.fast : Self.clockIntervals.slow)
            }
        }
        .asAnyCancellable()
    }

    private func clockDidUpdate(isFirst: Bool) {
        guard isFirst else { return }

        if let lastCommand {
            apply(lastCommand)
        }
        evaluateReadiness()
    }
}

// MARK: - Requests

extension SyncPlayManager {

    /// Requests are sent in order, since a group handles a seek before and after a pause differently.
    @discardableResult
    private func send(_ request: Request<Void>) -> Task<Void, Never>? {
        guard let client = userSession?.client else { return nil }

        let previous = requestTask
        let task = Task { [logger] in
            await previous?.value

            do {
                try await client.send(request)
            } catch {
                logger.error("SyncPlay request failed", metadata: ["error": .string(error.localizedDescription)])
            }
        }
        requestTask = task

        return task
    }

    private func setIgnoresWait(_ ignoresWait: Bool) {
        send(Paths.syncPlaySetIgnoreWait(.init(isIgnoreWait: ignoresWait)))
    }

    /// - Returns: Whether the group will play the item.
    @discardableResult
    func play(_ intent: PlaybackIntent) -> Bool {
        guard group != nil, let userSession, let itemID = intent.item.id else { return false }

        // Shuffling starts from a series or folder, which resolves to its first video.
        guard Self.canShare(intent.item) || intent.queue is ShuffleMediaPlayerQueue else { return false }

        let configuration = intent.configuration
        let start = max(.zero, configuration.startSeconds ?? ((intent.item.startSeconds ?? .zero) - configuration.resumeOffset))

        queueRequestTask = Task { [weak self] in
            do {
                let (itemIDs, index) = try await Self.queueItemIDs(for: intent, itemID: itemID, userSession: userSession)
                try Task.checkCancellation()
                guard let self, group != nil, let playingItemID = itemIDs[safe: index] else { return }

                requestedConfiguration = (playingItemID, configuration)
                await send(Paths.syncPlaySetNewQueue(.init(
                    playingItemPosition: index,
                    playingQueue: itemIDs,
                    startPositionTicks: start.ticks
                )))?.value

                // The server does not answer when a member may not watch an item.
                try await Task.sleep(for: Self.responseTimeout)
                requestedConfiguration = nil
                messages.send(L10n.syncPlayUnableToPlay)
                queueRequestTask = nil
            } catch {
                guard !Task.isCancelled else { return }

                self?.messages.send(error.localizedDescription)
                self?.queueRequestTask = nil
            }
        }
        .asAnyCancellable()

        return true
    }

    private static func queueItemIDs(
        for intent: PlaybackIntent,
        itemID: String,
        userSession: UserSession
    ) async throws -> (itemIDs: [String], index: Int) {
        if let queue = intent.queue, !(queue is EpisodeMediaPlayerQueue), !(queue is SyncPlayMediaPlayerQueue) {
            let resolved = try await queue.resolve(intent, userSession: userSession)
            let itemIDs = queue.items.map(\.itemID)

            if let index = itemIDs.firstIndex(where: { $0 == resolved.item.id }) {
                return (itemIDs, index)
            }

            return ([resolved.item.id ?? itemID], 0)
        }

        if intent.item.type == .episode,
           let seriesID = intent.item.seriesID,
           userSession.userData.configuration?.enableNextEpisodeAutoPlay == true {
            let parameters = Paths.GetEpisodesParameters(
                userID: userSession.user.id,
                isMissing: false,
                startItemID: itemID,
                limit: 100
            )
            let response = try? await userSession.send(Paths.getEpisodes(seriesID: seriesID, parameters: parameters))
            let itemIDs = response?.value.items?.compactMap(\.id) ?? []

            if itemIDs.first == itemID {
                return (itemIDs, 0)
            }
        }

        return ([itemID], 0)
    }
}

extension SyncPlayManager: MediaSessionCoordinator {

    func mediaSession(
        _ mediaSession: MediaSession,
        didRequestPlayback status: MediaSession.PlaybackRequestStatus,
        origin: MediaSession.PlaybackRequestOrigin
    ) {
        guard self.mediaSession === mediaSession else { return }

        switch (status, origin) {
        case (.paused, .system):
            guard hold == nil else { return }

            // An interruption of this device should not stop everyone.
            setHold(.interrupted)
            cancelCommand()
            mediaSession.applyPlaybackRequestStatus(.paused)

        case (.playing, .system):
            follow()

        case (.paused, .user):
            wantsPlaying = false
            cancelCommand()
            mediaSession.applyPlaybackRequestStatus(.paused)
            send(Paths.syncPlayPause)

        case (.playing, .user):
            let wasPlaying = wantsPlaying
            wantsPlaying = true

            if hold != nil {
                follow()
            }

            if !wasPlaying {
                // Otherwise, the group would start at the old position first.
                sendRequestedSeek()
                send(Paths.syncPlayUnpause)
            } else if group?.state == .waiting {
                // Playing right after a seek is part of the same action. Otherwise, start without the others.
                if seekRequestedAt.timeIntervalSinceNow < -2 {
                    send(Paths.syncPlayUnpause)
                }
            } else if mediaSession.playbackRequestStatus == .paused {
                needsReady = true
                evaluateReadiness()
            }
        }
    }

    func mediaSession(_ mediaSession: MediaSession, didRequestSeekTo position: Duration) {
        guard self.mediaSession === mediaSession else { return }

        seekRequestedAt = .now
        requestedSeek = position

        // Repeated jumps become one seek of the group.
        seekRequestTask = Task { [weak self, weak mediaSession] in
            do {
                try await Task.sleep(for: Self.seekDebounce)
                guard let self else { return }

                await sendRequestedSeek()?.value

                try await Task.sleep(for: Self.responseTimeout)
                mediaSession?.cancelRequestedSeek()
            } catch {}
        }
        .asAnyCancellable()
    }

    @discardableResult
    private func sendRequestedSeek() -> Task<Void, Never>? {
        guard let position = requestedSeek else { return nil }

        requestedSeek = nil

        return send(Paths.syncPlaySeek(.init(positionTicks: position.ticks)))
    }

    private func cancelSeekRequest() {
        requestedSeek = nil
        seekRequestTask = nil
    }

    func mediaSession(_ mediaSession: MediaSession, didRequestItem intent: PlaybackIntent) -> Bool {
        guard self.mediaSession === mediaSession, group != nil else { return false }

        if let playlistItemID = intent.item.playlistItemID,
           playQueue?.playlist?.contains(where: { $0.playlistItemID == playlistItemID }) == true {
            // Loading the current item again would only restart it on this device.
            guard playlistItemID != loadedPlaylistItemID else { return true }

            send(Paths.syncPlaySetPlaylistItem(.init(playlistItemID: playlistItemID)))
            return true
        }

        // Another version or quality of the same item only concerns this device.
        guard intent.item.id != mediaSession.item.id else { return false }

        if play(intent) {
            return true
        }

        setHold(.closed)
        detach()
        return false
    }

    func mediaSessionDidEndItem(_ mediaSession: MediaSession) {
        guard self.mediaSession === mediaSession, !hasEnded else { return }

        hasEnded = true
        stopCorrecting()

        let isLast = (playQueue?.playingItemIndex ?? 0) + 1 >= (playQueue?.playlist?.count ?? 0)
        if isLast, playQueue?.repeatMode ?? .repeatNone == .repeatNone {
            // The server would keep the group playing after the end of the queue.
            send(Paths.syncPlayStop)
            stopForGroup()
        } else {
            // Every member asks for the next item. The server ignores all but the first.
            send(Paths.syncPlayNextItem(.init(playlistItemID: loadedPlaylistItemID)))
        }
    }
}

// MARK: - Updates

extension SyncPlayManager {

    private func receive(_ message: ServerSocketManager.SyncPlayMessage) {
        switch message {
        case let .command(command):
            receive(command)
        case let .update(update):
            receive(update)
        }
    }

    private func receive(_ update: GroupUpdate) {
        switch update {
        case let .syncPlayGroupJoinedUpdate(update):
            guard let info = update.data else { return }

            didJoin(info)

        case .syncPlayGroupDoesNotExistUpdate:
            didLeave()
            messages.send(L10n.syncPlayGroupUnavailable)

        case .syncPlayLibraryAccessDeniedUpdate:
            didLeave()
            messages.send(L10n.syncPlayAccessDenied)

        case let .syncPlayGroupLeftUpdate(update):
            guard let group, update.groupID == group.id else { return }

            didLeave()
            messages.send(L10n.syncPlayLeftGroup)

        case .syncPlayNotInGroupUpdate:
            guard group != nil else { return }

            didLeave()
            messages.send(L10n.syncPlayLeftGroup)

        case let .syncPlayPlayQueueUpdate(update):
            guard let queue = update.data, update.groupID == group?.id else { return }

            receive(queue)

        case let .syncPlayStateUpdate(update):
            guard let data = update.data, let state = data.state, update.groupID == group?.id else { return }

            group?.state = state

            switch (state, data.reason) {
            case (.playing, _), (.waiting, .unpause):
                wantsPlaying = true
            case (.paused, _), (.idle, _), (.waiting, .pause):
                wantsPlaying = false
            default:
                break
            }

            // The server does not send a command to a member that caught up while playing.
            // Reporting ready again returns the new timing of the group.
            if state == .playing, isRecovering {
                isRecovering = false

                if hold == nil, mediaSession?.playbackRequestStatus == .playing {
                    needsReady = true
                    evaluateReadiness()
                }
            }

        case let .syncPlayUserJoinedUpdate(update):
            guard let name = update.data, let group, update.groupID == group.id else { return }

            if !group.participants.contains(name) {
                self.group?.participants.append(name)
            }
            messages.send(L10n.syncPlayUserJoined(name))

        case let .syncPlayUserLeftUpdate(update):
            guard let name = update.data, update.groupID == group?.id else { return }

            group?.participants.removeAll { $0 == name }
            messages.send(L10n.syncPlayUserLeft(name))
        }
    }

    private func receive(_ update: PlayQueueUpdate) {
        if let current = playQueue?.lastUpdate, let lastUpdate = update.lastUpdate, lastUpdate < current {
            return
        }

        let previousPlaylistItemID = currentQueueItem?.playlistItemID
        playQueue = update
        playQueueReceivedAt = .now

        queue?.update(
            playlist: update.playlist ?? [],
            currentPlaylistItemID: currentQueueItem?.playlistItemID,
            repeatsAll: update.repeatMode == .repeatAll
        )

        guard let current = currentQueueItem else { return }

        switch update.reason {
        case .newPlaylist:
            let isRequested = queueRequestTask != nil
            wantsPlaying = true
            queueRequestTask = nil

            // Rejoining after losing the connection sends the same queue again, maybe at another item.
            let isSameQueue = previousPlaylistItemID.map { previous in
                update.playlist?.contains { $0.playlistItemID == previous } == true
            } ?? false

            // An interruption lasts until this device plays again.
            if isRequested || (hold != .interrupted && !isSameQueue) {
                setHold(nil)
            }

        case .setCurrentItem, .nextItem, .previousItem:
            wantsPlaying = true

        case .removeItems:
            guard current.playlistItemID != loadedPlaylistItemID else { return }

        case .moveItem, .queue, .queueNext, .repeatMode, .shuffleMode, .none:
            return
        }

        guard hold == nil else { return }

        followCurrentItem()
    }
}

// MARK: - Playback

extension SyncPlayManager {

    private func setHold(_ hold: Hold?) {
        guard self.hold != hold else { return }

        self.hold = hold
        needsReady = false
        stallTask = nil
        setIgnoresWait(hold != nil)

        if hold != nil {
            mediaSession?.isAwaitingCoordinator = false
        }
    }

    private func follow() {
        setHold(nil)

        guard currentQueueItem != nil else { return }

        followCurrentItem()
    }

    /// Loads the current item of the group, or reports ready if it is already loaded.
    private func followCurrentItem() {
        guard let current = currentQueueItem else { return }

        hasEnded = false

        if let mediaSession, loadedPlaylistItemID == current.playlistItemID, mediaSession.hasActivePlayback {
            needsReady = true
            evaluateReadiness()
        } else {
            load(current)
        }
    }

    private func load(_ queueItem: SyncPlayQueueItem) {
        guard let userSession, let queue else { return }

        cancelCommand()
        needsReady = false

        loadTask = Task { [weak self] in
            do {
                let entry = try await userSession.getFullItem(id: queueItem.itemID, occurrence: queueItem.playlistItemID)
                try Task.checkCancellation()
                guard let self, currentQueueItem == queueItem, hold == nil else { return }

                let requested = requestedConfiguration
                requestedConfiguration = nil

                var configuration = MediaPlaybackConfiguration()
                if let requested, requested.itemID == queueItem.itemID {
                    configuration = requested.configuration
                } else if let mediaSession {
                    configuration.requestedBitrate = mediaSession.playbackBitrate
                }
                configuration.startSeconds = expectedPosition(at: .now) ?? .zero

                start(
                    PlaybackIntent(item: entry.snapshot, configuration: configuration, queue: queue),
                    queueItem: queueItem,
                    isRequested: requested?.itemID == queueItem.itemID
                )
            } catch {
                guard !Task.isCancelled, let self else { return }

                logger.error("Unable to load the SyncPlay item", metadata: ["error": .string(error.localizedDescription)])
                messages.send(L10n.syncPlayUnableToPlay)
                // The previous item would keep playing without the group.
                stopForGroup()
                setHold(.failed)
            }
        }
        .asAnyCancellable()
    }

    private func start(_ intent: PlaybackIntent, queueItem: SyncPlayQueueItem, isRequested: Bool) {
        guard let userSession, let queue else { return }

        if let current = mediaPlayerManager.currentSession, current.state != .stopped {
            let sourceID = intent.configuration.mediaSourceID
            let isLoaded = current.item.id == queueItem.itemID
                && current.canControlPlayback
                && !current.isRemotePlayback
                && (!isRequested || sourceID == nil || sourceID == current.playbackItem?.mediaSource.id)

            attach(current)
            current.isAwaitingCoordinator = wantsPlaying

            if isLoaded {
                current.replaceQueue(queue)
                current.applyPlaybackRequestStatus(.paused)
                current.applySeek(to: intent.configuration.startSeconds ?? .zero)
            } else {
                current.loadCoordinatedItem(intent, queue: queue)
            }
        } else {
            let session = mediaPlayerManager.play(intent: intent, userSession: userSession)
            attach(session)
            session.isAwaitingCoordinator = wantsPlaying
            session.loadCoordinatedItem(intent, queue: queue)
            Container.shared.userSessionManager().routePublisher.send(.videoPlayer(session: session))
        }

        loadedPlaylistItemID = queueItem.playlistItemID
        needsReady = true
        evaluateReadiness()
    }

    private func attach(_ session: MediaSession) {
        guard mediaSession !== session else { return }

        detach()
        mediaSession = session
        session.coordinator = self
        isFollowing = true

        session.core
            .statePublisher
            .sink { [weak self, weak session] state in
                guard let self, let session, mediaSession === session else { return }

                switch state {
                case .stopped:
                    detach()
                    if !isStoppingForGroup {
                        setHold(.closed)
                    }

                case .error:
                    setHold(.failed)

                default:
                    break
                }
            }
            .store(in: &sessionObservations)

        session.playbackEvents
            .sink { [weak self, weak session] event in
                guard let self, let session, mediaSession === session else { return }

                switch event {
                case .positionChanged:
                    positionDate = .now
                    correct(session)

                case .seekCompleted:
                    positionDate = .now
                    evaluateReadiness()

                case .seekRequested:
                    break
                }
            }
            .store(in: &sessionObservations)

        Task { [weak self, weak session] in
            let values = ObservableValues { [weak session] in
                session.map(Self.isReady) ?? false
            }

            for await _ in values {
                guard !Task.isCancelled else { return }

                self?.evaluateReadiness()
            }
        }
        .store(in: &sessionObservations)
    }

    private func detach() {
        cancelCommand()
        needsReady = false
        isRecovering = false
        stallTask = nil
        cancelSeekRequest()
        sessionObservations.removeAll()
        loadedPlaylistItemID = nil
        mediaSession?.cancelRequestedSeek()
        mediaSession?.coordinator = nil
        mediaSession = nil
        isFollowing = false
    }

    private func stopForGroup() {
        guard let mediaSession else { return }

        isStoppingForGroup = true
        mediaSession.stop()
        isStoppingForGroup = false
        detach()
    }

    private static func isReady(_ session: MediaSession) -> Bool {
        session.canControlPlayback
            && !session.isSeeking
            && !session.playbackState.isSeeking
            && !session.playbackState.isBuffering
            && !session.playbackState.isWaitingForDisplay
    }

    private func evaluateReadiness() {
        guard let mediaSession, group != nil else { return }

        if Self.isReady(mediaSession) {
            stallTask = nil

            if hold == .failed, loadedPlaylistItemID == currentQueueItem?.playlistItemID {
                follow()
            } else if hold == nil, needsReady, clock.isReady {
                needsReady = false
                send(Paths.syncPlayReady(queueState(of: mediaSession)))
            }
            return
        }

        guard hold == nil, !needsReady, !hasEnded, stallTask == nil, lastCommand?.command == .unpause else { return }

        stallTask = Task { [weak self] in
            do {
                try await Task.sleep(for: Self.stallThreshold)
            } catch {
                return
            }

            guard let self, let mediaSession = self.mediaSession, hold == nil, !Self.isReady(mediaSession) else { return }

            needsReady = true
            isRecovering = true
            stopCorrecting()
            send(Paths.syncPlayBuffering(queueState(of: mediaSession)))
        }
        .asAnyCancellable()
    }

    private func queueState(of session: MediaSession) -> PlaybackQueueStateInfo {
        var position = session.observedSeconds

        if session.playbackState.isPlaying, Self.isReady(session) {
            // Some players only report their position every second.
            position += .seconds(max(0, min(1, -positionDate.timeIntervalSinceNow)))
        }

        // The player cannot get closer to the position. Accept it, or the server would ask to seek forever.
        if repeatedSeeks >= 2, lastCommand?.command == .seek, let ticks = lastCommand?.positionTicks {
            position = .ticks(ticks)
        }

        return PlaybackQueueStateInfo(
            isPlaying: session.playbackRequestStatus == .playing,
            playlistItemID: loadedPlaylistItemID,
            positionTicks: position.ticks,
            when: clock.serverDate(from: .now)
        )
    }
}

// MARK: - Commands

extension SyncPlayManager {

    private func receive(_ command: SendCommand) {
        guard let group, command.groupID == group.id, command.emittedAt ?? .distantFuture >= joinedAt else { return }

        if command.command == .seek, lastCommand?.command == .seek, lastCommand?.positionTicks == command.positionTicks {
            repeatedSeeks += 1
        } else {
            repeatedSeeks = 0
        }

        lastCommand = command
        isRecovering = false
        corrector = .init()

        switch command.command {
        case .unpause:
            wantsPlaying = true

        case .stop:
            loadTask = nil
            // The server does not send the new state after stopping.
            wantsPlaying = false
            self.group?.state = .idle

        case .pause, .seek, .none:
            break
        }

        apply(command)
    }

    private func apply(_ command: SendCommand) {
        guard let mediaSession, hold == nil else { return }

        if command.command == .stop {
            stopForGroup()
            return
        }

        guard clock.isReady,
              let when = command.when,
              command.playlistItemID == loadedPlaylistItemID else { return }

        // The server answers the ready report with the state of the group, once the item is loaded.
        guard mediaSession.canControlPlayback else {
            needsReady = true
            return
        }

        cancelCommand()
        cancelSeekRequest()

        let position = Duration.ticks(command.positionTicks ?? 0)
        let start = clock.localDate(from: when)

        guard start > .now else {
            run(command, at: position, startedAt: start)
            return
        }

        // A member that already plays reaches the position by itself.
        if command.command == .unpause, mediaSession.playbackRequestStatus == .paused {
            align(mediaSession, to: position)
        }

        commandTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(start.timeIntervalSinceNow), tolerance: .zero)
            } catch {
                return
            }

            self?.run(command, at: position, startedAt: start)
        }
        .asAnyCancellable()
    }

    private func run(_ command: SendCommand, at position: Duration, startedAt start: Date) {
        guard let mediaSession else { return }

        switch command.command {
        case .unpause:
            align(mediaSession, to: SyncPlayTiming.position(from: position, startingAt: start, now: .now))
            mediaSession.applyPlaybackRequestStatus(.playing)
            isCorrecting = true
            correctedAt = .now

        case .pause:
            mediaSession.applyPlaybackRequestStatus(.paused)
            align(mediaSession, to: position)

        case .seek:
            mediaSession.applyPlaybackRequestStatus(.paused)
            hasEnded = false
            needsReady = true

            if !mediaSession.applySeek(to: position) {
                evaluateReadiness()
            }

        case .stop, .none:
            break
        }
    }

    /// Seeks unless the player is close enough, since a seek may have to load the stream again.
    private func align(_ session: MediaSession, to position: Duration) {
        if session.isSeeking || abs((position - session.observedSeconds) / .seconds(1)) > Self.positionTolerance {
            session.applySeek(to: position)
        }
    }

    private func cancelCommand() {
        commandTask = nil
        stopCorrecting()
    }

    private func expectedPosition(at date: Date) -> Duration? {
        if let lastCommand,
           let when = lastCommand.when,
           let ticks = lastCommand.positionTicks,
           lastCommand.playlistItemID == currentQueueItem?.playlistItemID,
           lastCommand.emittedAt ?? .distantPast >= playQueue?.lastUpdate ?? .distantPast {
            guard lastCommand.command == .unpause else { return .ticks(ticks) }

            return SyncPlayTiming.position(from: .ticks(ticks), startingAt: clock.localDate(from: when), now: date)
        }

        guard let ticks = playQueue?.startPositionTicks else { return nil }

        return playQueue?.isPlaying == true
            ? SyncPlayTiming.position(from: .ticks(ticks), startingAt: playQueueReceivedAt, now: date)
            : .ticks(ticks)
    }
}

// MARK: - Correction

extension SyncPlayManager {

    private func correct(_ session: MediaSession) {
        guard isCorrecting,
              rateTask == nil,
              hold == nil,
              lastCommand?.command == .unpause,
              session.playbackRequestStatus == .playing,
              session.playbackState.isPlaying,
              Self.isReady(session),
              -correctedAt.timeIntervalSinceNow >= corrector.interval,
              let expected = expectedPosition(at: .now) else { return }

        correctedAt = .now
        let drift = (expected - session.observedSeconds) / .seconds(1)

        switch corrector.correction(for: drift) {
        case .none:
            break

        case .seek:
            logger.debug("SyncPlay is \(drift) seconds behind, seeking")
            session.applySeek(to: expected)

        case let .rate(rate, duration):
            logger.debug("SyncPlay is \(drift) seconds behind, playing at \(rate)x")
            session.groupRate = rate

            rateTask = Task { [weak self, weak session] in
                do {
                    try await Task.sleep(for: .seconds(duration))
                } catch {
                    return
                }

                session?.groupRate = 1
                self?.rateTask = nil
                self?.correctedAt = .now
            }
            .asAnyCancellable()
        }
    }

    private func stopCorrecting() {
        isCorrecting = false

        if rateTask != nil {
            rateTask = nil
            mediaSession?.groupRate = 1
        }
    }
}
