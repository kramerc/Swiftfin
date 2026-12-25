//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

extension VideoPlayer.PlaybackControls.Toolbar.ActionButtons {

    struct SyncPlay: View {

        @Environment(MediaSession.self)
        private var mediaSession

        @ContentBuilder
        var body: some View {
            let manager = mediaSession.userSession.syncPlayManager

            if let group = manager.group {
                Menu(L10n.syncPlay, systemImage: VideoPlayerActionButton.syncPlay.systemImage) {
                    Section(group.name) {
                        Text(group.state.displayTitle)
                    }

                    Section(L10n.syncPlayMembers) {
                        ForEach(group.participants, id: \.self) { name in
                            Label(name, systemImage: "person.fill")
                        }
                    }

                    Button(L10n.syncPlayLeaveGroup, systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        manager.leaveGroup()
                    }
                }
                .menuOrder(.fixed)
            }
        }
    }
}
