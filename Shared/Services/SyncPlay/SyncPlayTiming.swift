//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation

/// Estimates the clock of the server, which group commands are scheduled with.
struct SyncPlayClock {

    struct Measurement {

        let requestSent: Date
        let requestReceived: Date
        let responseSent: Date
        let responseReceived: Date

        /// How far the server is ahead of this device.
        var offset: TimeInterval {
            (requestReceived.timeIntervalSince(requestSent) + responseSent.timeIntervalSince(responseReceived)) / 2
        }

        /// Time spent on the network, without the time spent by the server.
        var delay: TimeInterval {
            max(0, responseReceived.timeIntervalSince(requestSent) - responseSent.timeIntervalSince(requestReceived))
        }
    }

    private static let maximumMeasurements = 8

    private var measurements: [Measurement] = []

    /// The measurement with the least delay has the smallest possible error.
    private var best: Measurement? {
        measurements.min { $0.delay < $1.delay }
    }

    var isReady: Bool {
        measurements.isEmpty == false
    }

    var offset: TimeInterval {
        best?.offset ?? 0
    }

    /// One way latency, in milliseconds.
    var ping: Int {
        Int(((best?.delay ?? 0) / 2 * 1000).rounded())
    }

    mutating func add(_ measurement: Measurement) {
        measurements.append(measurement)

        if measurements.count > Self.maximumMeasurements {
            measurements.removeFirst()
        }
    }

    func serverDate(from local: Date) -> Date {
        local.addingTimeInterval(offset)
    }

    func localDate(from server: Date) -> Date {
        server.addingTimeInterval(-offset)
    }
}

enum SyncPlayCorrection: Equatable {

    case none
    case rate(Double, duration: TimeInterval)
    case seek

    private static let maximumRateChange = 0.1
    private static let maximumRateDuration: TimeInterval = 5
    private static let rateThreshold: TimeInterval = 0.2
    private static let seekThreshold: TimeInterval = 2

    /// - Parameter drift: Seconds this device is behind the group. Negative if it is ahead.
    init(drift: TimeInterval, canSeek: Bool = true) {
        let distance = abs(drift)

        if !drift.isFinite || distance < Self.rateThreshold {
            self = .none
        } else if distance >= Self.seekThreshold, canSeek {
            self = .seek
        } else {
            let change = min(Self.maximumRateChange, distance / 2)
            self = .rate(
                drift > 0 ? 1 + change : 1 - change,
                duration: min(distance / change, Self.maximumRateDuration)
            )
        }
    }
}

/// Corrects less often when it does not bring the device closer to the group. A player can shift by a
/// constant amount whenever its rate changes, and would otherwise be corrected all the time.
struct SyncPlayCorrector {

    private static let baseInterval: TimeInterval = 1.5
    private static let maximumInterval: TimeInterval = 60
    private static let maximumFailedSeeks = 3

    private var failures = 0
    private var previousDrift: TimeInterval?

    /// Seconds to wait before looking at the drift again.
    var interval: TimeInterval {
        min(Self.maximumInterval, Self.baseInterval * pow(2, Double(failures)))
    }

    mutating func correction(for drift: TimeInterval) -> SyncPlayCorrection {
        if let previousDrift {
            failures = abs(drift) > abs(previousDrift) * 0.75 ? min(failures + 1, 10) : 0
        }

        let correction = SyncPlayCorrection(drift: drift, canSeek: failures < Self.maximumFailedSeeks)

        if correction == .none {
            self = .init()
        } else {
            previousDrift = drift
        }

        return correction
    }
}

enum SyncPlayTiming {

    /// Position of a group that started playing from `position` at `start`.
    /// The start may be in the future, when playback has yet to begin.
    static func position(from position: Duration, startingAt start: Date, now: Date) -> Duration {
        position + .seconds(max(0, now.timeIntervalSince(start)))
    }
}
