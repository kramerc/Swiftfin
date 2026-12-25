<div align="center">
  <img alt="Swiftfin" src="./Resources/primary-wide.svg">

  <h1>Swiftfin</h1>
  <img src="https://img.shields.io/badge/iOS-18+-red"/>
  <img src="https://img.shields.io/badge/tvOS-26+-red"/>
  <img src="https://img.shields.io/badge/Jellyfin-12.0-9962be"/>
  
  <a href="https://translate.jellyfin.org/engage/swiftfin/">
    <img src="https://translate.jellyfin.org/widgets/swiftfin/-/svg-badge.svg"/>
  </a>
  <a href="https://matrix.to/#/#jellyfin:matrix.org">
    <img src="https://img.shields.io/matrix/jellyfin:matrix.org">
  </a>
  <a href="https://discord.gg/zHBxVSXdBV">
    <img src="https://img.shields.io/badge/Talk%20on-Discord-brightgreen">
  </a>
</div>

<p align="center">
  <b>Swiftfin</b> is a modern video client for the <a href="https://github.com/jellyfin/jellyfin">Jellyfin</a> media server.
</p>

## 🍴 About this fork

This is an unofficial fork of [jellyfin/Swiftfin](https://github.com/jellyfin/Swiftfin). It adds closed captions to live TV, makes channels easier to find, and can watch together with other users through SyncPlay. It is based on Swiftfin 1.7.2, and the changes are on the `kekra/1.7.2` branch. The App Store and TestFlight versions linked below do not include them.

Please do not report problems with this fork to the Jellyfin project.

### Changes

- **Captions in the subtitle menu:** a "CC" option is added for live TV with H.264 or MPEG-2 video. It turns on the CEA-608 captions embedded in the broadcast, which the server does not list as subtitles. The option is shown even if a channel has no captions, and only the first caption channel (CC1) is available. It is not offered when casting to a Chromecast.
- **Subtitle preferences:** captions turn on automatically when the subtitle mode is "Always" and the preferred subtitle language is English or not set, and stay off in every other mode. Changed preferences apply the next time a channel is opened.
- **Channel numbers:** the number of a channel is shown before its name in the channels library and in other places that list channels, such as search results. The guide shows it next to the logo on Apple TV, and below the logo on iPhone and iPad.
- **Live TV in the menu:** the Apple TV menu has a Live TV item between Home and TV Shows. It is shown even if the server has no live TV or the user has no access to it.
- **SyncPlay:** watch movies and episodes in time with other users of the server. Create or join a group under Settings > SyncPlay, then play something to start it for everyone. Playing, pausing, seeking and skipping apply to the whole group.
  - Closing the player does not leave the group. The group continues without waiting, and "Watch with group" on the same screen returns to it.
  - Live TV, music and Chromecast are not supported. Playback speed cannot be changed in a group, and media segments ask before they are skipped.
  - The queue of a group can be played, but not reordered, shuffled or repeated from this app.

### Players

- **mpv (the default):** tested on an Apple TV.
- **AVPlayer:** not tested. It needs a server that declares the captions in its live streams, such as [kramerc/jellyfin](https://github.com/kramerc/jellyfin). With other servers, "CC" may do nothing.

The iOS app builds, but captions have not been tested there.

SyncPlay was tested with both players in the iPhone and Apple TV simulators and Jellyfin 12.4, but not on real devices or with other Jellyfin apps.

### Installing

This fork is not published anywhere, so it has to be built and signed with your own Apple account:

1. Create `XcodeConfig/DevelopmentTeam.xcconfig`, which Git ignores, with your team and an app ID of your own:

   ```
   DEVELOPMENT_TEAM = <your team ID>
   PRODUCT_BUNDLE_IDENTIFIER = <your app ID>
   ```

2. Open `Swiftfin.xcodeproj` in Xcode, select the `Swiftfin tvOS` scheme and your Apple TV, and run it.

With a free Apple account, the app has to be installed again every 7 days. With a paid Apple Developer Program membership, it lasts up to a year, or until the signing certificate expires if that is sooner.

## ⚡️ Download

<a href="https://apps.apple.com/us/app/swiftfin/id1604098728">
  <img height=75 alt="Download on the Apple App Store" src="./Resources/Download_on_the_App_Store_Badge_US-UK_RGB_blk_092917.svg"/>
</a>

## 🛠️ TestFlight

Use the TestFlight version to test new features and bug fixes before being published to the App Store. We are grateful for your time and resources for reporting new bugs.

<a href="https://testflight.apple.com/join/SqNPfdxq">
  <img height=75 alt="Get the beta on TestFlight" src="./Resources/testflight.svg"/>
</a>

## 📖 Documentation

Swiftfin provides detailed documentation to help you understand key aspects of the app and its development approach:

- [🎞️ Library Support](https://github.com/jellyfin/Swiftfin/blob/main/Documentation/libraries.md) — Information on library compatibility and supported media types in Swiftin.
- [🎬 Media Playback](https://github.com/jellyfin/Swiftfin/blob/main/Documentation/players.md) — Learn about Swiftfin's playback.
- [🧩 OS Version Support](https://github.com/jellyfin/Swiftfin/blob/main/Documentation/version.md) — Read about how we determine the minimum supported OS and which versions of iOS & tvOS are supported.
- [🐞 Common Issues](https://github.com/jellyfin/Swiftfin/blob/main/Documentation/common_issues.md) — If you are experiencing an issue with Swiftfin, this is the best place to start.
- [💜 Supporting Development](https://jellyfin.org/docs/general/contributing/direct-donations) — Learn how you can support project development.

## ⚙️ Development

Thank you for your interest in Swiftfin! Please check out the [Contribution Guidelines](https://github.com/jellyfin/Swiftfin/blob/main/Documentation/contributing.md) to get started.

## 📚 Translations

**Don't see Swiftfin in your language?**

Check out our [Weblate instance](https://translate.jellyfin.org/projects/swiftfin/) to help translate Swiftfin and other Jellyfin projects.

<a href="https://translate.jellyfin.org/engage/swiftfin/">
<img src="https://translate.jellyfin.org/widgets/swiftfin/-/multi-auto.svg"/>
</a>
