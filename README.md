<div align="center">

# 🎬 Reelbox

**Your sources. Your library. One beautiful player.**

A dark, cinematic movie and series player for iPhone, iPad and Android TV.

![iOS 26+](https://img.shields.io/badge/iOS-26%2B-000000?style=for-the-badge&logo=apple&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-F0A04B?style=for-the-badge&logo=swift&logoColor=white)
![Android TV](https://img.shields.io/badge/Android%20TV-3DDC84?style=for-the-badge&logo=android&logoColor=white)

[![Build IPA](https://github.com/BalintoDaB/reelbox/actions/workflows/build.yml/badge.svg)](https://github.com/BalintoDaB/reelbox/actions/workflows/build.yml)
[![Build Android TV APK](https://github.com/BalintoDaB/reelbox/actions/workflows/tv.yml/badge.svg)](https://github.com/BalintoDaB/reelbox/actions/workflows/tv.yml)

[**Download for iOS**](https://github.com/BalintoDaB/reelbox/releases/latest) · [**Download for Android TV**](https://github.com/BalintoDaB/reelbox/releases/download/tv/ReelboxTV.apk)

<br>

<img src="docs/screenshots/IMG_3944.png" width="30%" alt="Home screen with floating cover carousel">&nbsp;
<img src="docs/screenshots/IMG_3945.png" width="30%" alt="Movie details page">&nbsp;
<img src="docs/screenshots/IMG_3946.png" width="30%" alt="Discover tab">

<img src="docs/screenshots/IMG_3947.png" width="30%" alt="Offline downloads">&nbsp;
<img src="docs/screenshots/IMG_3948.png" width="30%" alt="Profile with watch stats and cloud sync">

</div>

> [!NOTE]
> Reelbox is only a player. **No content or sources are included.** Search and artwork come from TMDB; playback uses only the sources you add. Use it with sources you have the right to stream and download.

## ✨ Features

| | |
|---|---|
| 🏠 **Home** | Floating cover carousel, artwork-lit backgrounds, zoom transitions and Continue watching |
| 🧭 **Discover** | Genres, streaming services, decades, world cinema, hidden gems, top rated, coming soon and Surprise me |
| 🔖 **Your picks** | My List, More like this and Because you watched |
| ⬇️ **Offline** | MP4, MOV and HLS downloads, with series grouped together |
| ⏯️ **Progress** | Resume where you left off and track your watch time |
| 📡 **AirPlay** | Works with streams found inside web players too |
| ☁️ **Sync** | Optional account for sources, My List, watch time and resume positions |

## 📲 Install

### iPhone and iPad (iOS 26+)

1. Download `Reelbox.ipa` from the [latest release](https://github.com/BalintoDaB/reelbox/releases/latest).
2. Sign and install it with Feather.

### Android TV

In AFTVnews Downloader, enter the code **`2685715`**, or this URL:

```
https://github.com/BalintoDaB/reelbox/releases/download/tv/ReelboxTV.apk
```

To pair it, sign in on the iPhone app, then scan the TV's QR code with your camera (or open **Profile → Connect a TV** and type the code). Sources, My List, progress, watch time and the TMDB key sync over. The TV app has no downloads.

## ⚙️ Setup

1. In Settings, paste your TMDB API key.
2. Add a source with a movie URL and a series URL. Place `{id}`, `{season}` and `{episode}` anywhere in them.

A URL may return MP4/MOV, HLS (m3u8), a plain URL, JSON containing one, or a web player page. MKV is not supported.

<details>
<summary><b>📡 AirPlay notes</b></summary>

<br>

Web-player streams often require `Referer` and `Cookie` headers that an Apple TV doesn't receive. Reelbox relays those streams through your phone and adds the headers.

- Keep the phone and the TV on the same Wi-Fi, and allow Local Network access if asked.
- Keep Reelbox running while you watch. If iOS suspends it, the stream stops.
- Some hosts block relayed or AirPlay playback. DRM video is not supported.

</details>

<details>
<summary><b>🛠️ Build from source</b></summary>

<br>

```bash
brew install xcodegen
xcodegen
open Reelbox.xcodeproj
```

The Android TV app lives in `android/` and builds with `gradle assembleRelease` (JDK 17, Gradle 8.11.1).

</details>

---

<div align="center">
<sub>This product uses the TMDB API but is not endorsed or certified by TMDB.<br>Streaming availability data is provided by JustWatch via TMDB.</sub>
</div>
