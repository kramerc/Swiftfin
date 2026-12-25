//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI

extension GroupStateType: Displayable {

    var displayTitle: String {
        switch self {
        case .idle:
            L10n.idle
        case .waiting:
            L10n.syncPlayWaiting
        case .paused:
            L10n.syncPlayPaused
        case .playing:
            L10n.syncPlayPlaying
        }
    }
}
