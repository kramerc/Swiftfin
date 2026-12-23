//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import SwiftUI

struct EPGChannelButton: View {

    @AdaptiveLayout
    private var viewLayout

    @Environment(\.isSelected)
    private var isSelected

    @FocusState
    private var isFocused: Bool

    @SharedBaseItem
    var channel: BaseItemDto
    let action: () -> Void

    private var borderWidth: CGFloat {
        if isFocused {
            5
        } else if isSelected {
            2
        } else {
            0
        }
    }

    private var hasPrimaryImage: Bool {
        channel.imageTags?[ImageType.primary.rawValue] != nil
    }

    @ContentBuilder
    private var channelContent: some View {
        if hasPrimaryImage {
            PosterImage(
                item: channel,
                type: .square,
                contentMode: .fill
            )
        } else {
            ZStack {
                Color.secondarySystemFill

                Text(channel.displayTitle)
                    .font(.caption2)
                    .fontWeight(.medium)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.primary)
                    .padding(6)
            }
        }
    }

    @ContentBuilder
    private func channelImage(maxSize: CGFloat) -> some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                channelContent
            }
            .clipped()
            .overlay {
                Rectangle()
                    .strokeBorder(.tint, lineWidth: borderWidth)
            }
            .frame(maxWidth: maxSize, maxHeight: maxSize)
    }

    @ContentBuilder
    private func channelNumber(_ number: String) -> some View {
        Text(number)
            .fontWeight(.semibold)
            .monospacedDigit()
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    @ContentBuilder
    var body: some View {
        let layout = EPGLayout(viewLayout: viewLayout)
        let imageSize = min(
            viewLayout.isLarge && !isFocused ? layout.rowHeight - 8 : layout.rowHeight,
            layout.channelColumnWidth - (layout.channelNumberWidth ?? 0)
        )

        Button(action: action) {
            Group {
                if let channelNumberWidth = layout.channelNumberWidth {
                    HStack(spacing: 0) {
                        // Channels without a number keep the space, so that the images stay aligned.
                        channelNumber(channel.liveTVChannelNumber ?? "")
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .frame(width: channelNumberWidth)

                        channelImage(maxSize: imageSize)
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(spacing: 0) {
                        channelImage(maxSize: imageSize)

                        if let number = channel.liveTVChannelNumber {
                            channelNumber(number)
                                .font(.caption2)
                                .padding(.horizontal, 4)
                        }
                    }
                }
            }
            .frame(width: layout.channelColumnWidth, height: layout.rowHeight)
            .animation(.easeOut(duration: 0.1), value: isFocused)
        }
        .buttonStyle(EPGButtonStyle())
        .focused($isFocused)
        .accessibilityLabel(channel.numberedDisplayTitle)
    }
}
