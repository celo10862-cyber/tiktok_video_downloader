# VOLT Media — native iOS rebuild

A native SwiftUI app with separate TikTok and YouTube areas, neon styling, a local Downloads library, and a GitHub Actions iOS build.

## Included
- TikTok lookup through TikWM, standard/HD/watermarked options, MP4 downloads, local preview, Photos saving, sharing, and local file library.
- YouTube URL validation and official YouTube embedded playback using `youtube-nocookie.com`. No PC, Termux, Python, or self-hosted server is required.
- AVPlayer-based local/TikTok playback, iOS playback audio session, lock-screen remote play/pause commands, and AVPlayerViewController PiP support where the media/player supports it.
- Background audio capability declared in the app Info.plist.

## Important YouTube limitation
This no-server build uses YouTube's official embedded player. It does **not** bundle yt-dlp or extract YouTube media URLs. A fully native AVPlayer stream with guaranteed background playback, PiP, and downloadable formats cannot be promised for arbitrary YouTube URLs without a compatible extraction implementation; YouTube may restrict background/PiP behavior in its embedded player. DRM, private, paid, region-restricted, or otherwise protected media is not bypassed.

## iOS background/PiP
The project enables the `audio` background mode and configures the playback audio session. Native AVPlayer content can use the PiP-capable AVPlayerViewController. iOS, source format, and app lifecycle rules still govern actual PiP/background availability. Force-quitting the app stops playback.

## Build with GitHub Actions
Push to `main` or run **Actions → iOS Build and Release → Run workflow**. The workflow uses macOS/Xcode and XcodeGen to produce an **unsigned IPA** artifact. It must be signed for normal device installation.

## Local generation (macOS only)
```bash
brew install xcodegen
xcodegen generate
xcodebuild -project TikTokVideoDownloader.xcodeproj -scheme TikTokVideoDownloader -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

Only download content you own or have permission to save, and follow the applicable platform terms.
