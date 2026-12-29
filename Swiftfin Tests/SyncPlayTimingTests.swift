//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import Testing

struct SyncPlayTimingTests {

    private let origin = Date(timeIntervalSince1970: 1_800_000_000)

    /// The server is ahead by `offset`, and takes a tenth of a second to answer.
    private func measurement(offset: TimeInterval, up: TimeInterval, down: TimeInterval) -> SyncPlayClock.Measurement {
        .init(
            requestSent: origin,
            requestReceived: origin.addingTimeInterval(up + offset),
            responseSent: origin.addingTimeInterval(up + 0.1 + offset),
            responseReceived: origin.addingTimeInterval(up + 0.1 + down)
        )
    }

    @Test
    func `clock is not ready without measurements`() {
        let clock = SyncPlayClock()

        #expect(!clock.isReady)
        #expect(clock.offset == 0)
        #expect(clock.ping == 0)
    }

    @Test(arguments: [-30.0, 0, 12.5])
    func `clock finds the offset without the time of the server`(offset: TimeInterval) {
        var clock = SyncPlayClock()
        clock.add(measurement(offset: offset, up: 0.02, down: 0.02))

        #expect(abs(clock.offset - offset) < 0.0001)
        #expect(clock.ping == 20)
        #expect(abs(clock.localDate(from: clock.serverDate(from: origin)).timeIntervalSince(origin)) < 0.0001)
    }

    @Test
    func `clock prefers the measurement with the least delay`() {
        var clock = SyncPlayClock()
        clock.add(measurement(offset: 5, up: 0.5, down: 0.01))
        clock.add(measurement(offset: 5, up: 0.01, down: 0.01))
        clock.add(measurement(offset: 5, up: 0.01, down: 0.9))

        #expect(abs(clock.offset - 5) < 0.0001)
    }

    @Test
    func `clock forgets old measurements`() {
        var clock = SyncPlayClock()
        clock.add(measurement(offset: 5, up: 0, down: 0))

        for _ in 0 ..< 8 {
            clock.add(measurement(offset: 1, up: 0.05, down: 0.05))
        }

        #expect(abs(clock.offset - 1) < 0.0001)
    }

    @Test
    func `position advances only after the start`() {
        let start = Duration.seconds(60)

        #expect(SyncPlayTiming.position(from: start, startingAt: origin, now: origin.addingTimeInterval(-2)) == start)
        #expect(SyncPlayTiming.position(from: start, startingAt: origin, now: origin.addingTimeInterval(4)) == .seconds(64))
    }

    @Test(arguments: [0, 0.05, -0.05, TimeInterval.nan, .infinity])
    func `imperceptible or invalid drift is not corrected`(drift: TimeInterval) {
        #expect(SyncPlayCorrection(drift: drift) == .none)
    }

    @Test(arguments: [0.25, 0.5, 1.9, -0.25, -0.5, -1.9])
    func `small drift changes the rate toward the group without overshooting`(drift: TimeInterval) {
        guard case let .rate(rate, duration) = SyncPlayCorrection(drift: drift) else {
            Issue.record("Expected a rate correction")
            return
        }

        #expect((rate > 1) == (drift > 0))
        #expect(abs(rate - 1) <= 0.1 + 0.0001)
        #expect(duration <= 5)
        #expect(abs((rate - 1) * duration) <= abs(drift) + 0.0001)
    }

    @Test
    func `large drift seeks unless seeking did not help`() {
        #expect(SyncPlayCorrection(drift: 3) == .seek)
        #expect(SyncPlayCorrection(drift: -3) == .seek)
        #expect(SyncPlayCorrection(drift: 3, canSeek: false) == .rate(1.1, duration: 5))
    }

    @Test
    func `corrections that do not help become rare`() {
        var corrector = SyncPlayCorrector()

        #expect(corrector.correction(for: 0.3) != .none)
        let interval = corrector.interval

        #expect(corrector.correction(for: 0.3) != .none)
        #expect(corrector.interval > interval)

        for _ in 0 ..< 20 {
            _ = corrector.correction(for: 3)
        }
        #expect(corrector.interval == 60)
        #expect(corrector.correction(for: 3) != .seek)

        #expect(corrector.correction(for: 0) == .none)
        #expect(corrector.interval == interval)
        #expect(corrector.correction(for: 3) == .seek)
    }

    @Test
    func `corrections that help continue at the same pace`() {
        var corrector = SyncPlayCorrector()

        for drift in [1.9, 1.4, 0.9, 0.4] {
            #expect(corrector.correction(for: drift) != .none)
            #expect(corrector.interval == 1.5)
        }
    }
}
