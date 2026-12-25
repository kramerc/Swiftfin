//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import FactoryKit
import JellyfinAPI
import SwiftUI

struct SyncPlayView: View {

    @Injected(\.currentUserSession)
    private var userSession

    @State
    private var error: Error?
    @State
    private var groups: [GroupInfoDto] = []
    @State
    private var isUpdating = false

    let manager: SyncPlayManager

    private func perform(_ action: @escaping () async throws -> Void) {
        guard !isUpdating else { return }

        isUpdating = true

        Task {
            do {
                try await action()
            } catch {
                self.error = error
            }

            isUpdating = false
        }
    }

    private func refresh() async {
        while !Task.isCancelled {
            if manager.group == nil {
                do {
                    groups = try await manager.groups()
                } catch {
                    // Keep the last groups. Joining reports why the server is unavailable.
                    groups = []
                }
            }

            try? await Task.sleep(for: .seconds(5))
        }
    }

    @ContentBuilder
    private func groupSections(_ group: SyncPlayManager.Group) -> some View {
        Section(group.name) {
            Text(group.state.displayTitle)
                .foregroundStyle(.secondary)
                #if os(tvOS)
                .focusable()
                #endif

            if manager.canResume {
                Button(L10n.syncPlayResume) {
                    manager.resume()
                }
            }

            Button(L10n.syncPlayLeaveGroup, role: .destructive) {
                manager.leaveGroup()
            }
        }

        Section(L10n.syncPlayMembers) {
            ForEach(group.participants, id: \.self) { name in
                Text(name)
                    #if os(tvOS)
                        .focusable()
                    #endif
            }
        }
    }

    @ContentBuilder
    private var joinSections: some View {
        if manager.canCreateGroups {
            Section {
                Button(L10n.syncPlayCreateGroup) {
                    perform {
                        let name = L10n.syncPlayDefaultGroupName(userSession?.user.username ?? L10n.unknown)
                        try await manager.createGroup(name: name)
                    }
                }
            } footer: {
                Text(L10n.syncPlayDescription)
            }
        }

        Section(L10n.syncPlayGroups) {
            if groups.isEmpty {
                Text(L10n.syncPlayNoGroups)
                    .foregroundStyle(.secondary)
            }

            ForEach(groups, id: \.groupID) { group in
                Button {
                    guard let id = group.groupID else { return }

                    perform {
                        try await manager.joinGroup(id: id)
                    }
                } label: {
                    VStack(alignment: .leading) {
                        Text(group.groupName ?? L10n.unknown)

                        Text(group.participants ?? [], format: .list(type: .and))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ContentBuilder
    var body: some View {
        Form(systemImage: "person.2.fill") {
            if let group = manager.group {
                groupSections(group)
            } else {
                joinSections
            }
        }
        .disabled(isUpdating)
        .navigationTitle(L10n.syncPlay)
        .task {
            await refresh()
        }
        .errorMessage($error)
    }
}
