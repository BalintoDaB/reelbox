# Reelbox

A dark SwiftUI player for iOS 26+. Search uses TMDB; playback uses only the source links you add. No content or sources are included.

## Install
Download `Reelbox.ipa` from the latest Release, then sign and install it with Feather.

## Setup
1. Settings: paste your TMDB API key.
2. Add source links. `https://host/api` becomes `.../{tmdbId}` (series: `.../{tmdbId}/{season}/{episode}`). Placeholders `{id}`, `{season}`, `{episode}` also work.

A link may return video (MP4/MOV), HLS (m3u8), a plain URL, or JSON containing one. Web player pages and MKV are not supported.
