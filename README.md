# Reelbox

A dark SwiftUI player for iOS 26+. Search uses TMDB; playback uses only the sources you add. No content or sources are included. Use it with sources you have the right to stream and download.

## Features
- Floating cover carousel with artwork-lit backgrounds and zoom transitions
- Discover tab: genres, streaming services, decades, world cinema, hidden gems, top rated, coming soon and Surprise me
- My List, More like this and Because you watched
- Continue watching, resume and watch time
- Offline downloads (MP4/MOV and HLS)
- AirPlay, including streams found inside web players
- Optional account that syncs sources, My List, watch time and resume positions

Streaming availability data is provided by JustWatch via TMDB.

## Android TV
In AFTVnews Downloader, enter the code **2685715**, or the URL `https://github.com/BalintoDaB/reelbox/releases/download/tv/ReelboxTV.apk`.

Sign in on the iPhone app, then scan the TV's QR code with the camera, or open Profile, Connect a TV, and type the code. Sources, My List, progress, watch time and the TMDB key sync. There are no downloads on TV.

## AirPlay
Web-player streams often require Referer and Cookie headers that an Apple TV doesn't receive. Reelbox relays those streams through your phone and adds the headers.

- Keep the phone and the TV on the same Wi-Fi, and allow Local Network access if asked.
- Keep Reelbox running while you watch. If iOS suspends it, the stream stops.
- Some hosts block relayed or AirPlay playback; DRM video is not supported.

## Install
Download `Reelbox.ipa` from the latest Release, then sign and install it with Feather.

## Setup
1. Settings: paste your TMDB API key.
2. Add a source with a movie URL and a series URL, using `{id}`, `{season}` and `{episode}` anywhere.

A URL may return MP4/MOV, HLS (m3u8), a plain URL, JSON containing one, or a web player page. MKV is not supported.
