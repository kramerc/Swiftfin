//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import JellyfinAPI

/// Broadcast captions (CEA-608) are part of the video, so the server does not list them as a subtitle stream.
/// This local stream lets them be selected like any other. The server must never receive its index.
extension MediaStream {

    private static let closedCaptionsIndex = 1_000_608

    /// Players only decode the first caption channel, which carries the primary language.
    static let closedCaptions = MediaStream(
        codec: SubtitleFormat.cc_dec.rawValue,
        displayTitle: L10n.closedCaptions,
        index: closedCaptionsIndex,
        isExternal: false,
        isHearingImpaired: true,
        isTextSubtitleStream: true,
        language: "eng",
        type: .subtitle
    )

    static func isClosedCaptions(index: Int?) -> Bool {
        index == closedCaptionsIndex
    }

    /// Replaces the local captions index with one the server understands.
    static func serverSubtitleIndex(_ index: Int?) -> Int? {
        isClosedCaptions(index: index) ? -1 : index
    }
}

extension MediaSourceInfo {

    private var canCarryClosedCaptions: Bool {
        videoStreams?.contains { ["h264", "mpeg2video"].contains($0.codec?.lowercased()) } == true
    }

    /// Offers the captions of a live stream, and selects them when the user always wants subtitles in their language.
    func offeringClosedCaptions(for configuration: UserConfiguration?) -> MediaSourceInfo {
        guard canCarryClosedCaptions else { return self }

        var source = self
        source.mediaStreams = (mediaStreams ?? []) + [.closedCaptions]

        if (defaultSubtitleStreamIndex ?? -1) < 0,
           configuration?.subtitleMode == .always,
           Self.isCaptionLanguage(preferredIn: configuration?.subtitleLanguagePreference) {
            source.defaultSubtitleStreamIndex = MediaStream.closedCaptions.index
        }

        return source
    }

    /// The preference is a comma-separated list, where an empty one accepts any language.
    private static func isCaptionLanguage(preferredIn preference: String?) -> Bool {
        let languages = (preference ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter(\.isNotEmpty)

        return languages.isEmpty || languages.contains {
            Locale.Language(identifier: $0).languageCode?.identifier(.alpha2) == "en"
        }
    }
}
