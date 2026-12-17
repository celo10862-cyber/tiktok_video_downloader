# TikTok Video Downloader (iOS)

Native SwiftUI iPhone/iPad app targeting iOS 14.0 and later.

## Included

- TikTok URL validation, including TikTok subdomains and share links.
- In-app TikTokDownload.io page.
- Best-effort automatic URL-field prefill.
- WebKit download handling and app-local Downloads folder (native WebKit download APIs are available on iOS 14.5+; the app UI targets iOS 14.0).
- Files app access through document sharing settings.
- Dark interface and privacy/permission notices.

## Provider limitations

This app uses TikTokDownload.io as an independent third-party provider. The supplied reference page says it works on public posts and explicitly says private posts are not supported. MP4, HD, MP3, photo and story options depend on what the provider can retrieve for each post.

A URL alone does not grant access to a private post. This app does not bypass account permissions, deleted posts, geographic restrictions or TikTok access controls. Do not enter your TikTok password into third-party downloader pages. Website markup and availability can change, so URL prefill is best-effort.

Only download content you own or have permission to save and reuse. Downloading does not transfer copyright or music rights.

## Build locally

On macOS with Xcode:

```bash
brew install xcodegen
xcodegen generate
open TikTokVideoDownloader.xcodeproj
```

## Automatic GitHub Actions releases

Push to the `main` branch. `.github/workflows/ios-release.yml` automatically:

1. Builds the iOS app on a macOS runner.
2. Packages an unsigned `.ipa`.
3. Creates a unique tag such as `v1.0.12`.
4. Creates a GitHub Release and attaches the IPA and SHA-256 checksum.
5. Uploads the IPA as a workflow artifact.

No manual tagging or release creation is required. Enable **Settings → Actions → General → Workflow permissions → Read and write permissions** for the repository's built-in `GITHUB_TOKEN`.

### Signing note

The workflow creates an **unsigned IPA**. This is a build artifact, not a directly installable iPhone package. Install it only after signing it with a valid certificate/provisioning profile or re-signing it with a supported sideloading tool. Directly installable signed releases require Apple signing credentials stored as protected GitHub Actions secrets and a distribution-specific signing workflow. Never commit signing certificates or private keys.

## App identity

- Display name: TikTok Video Downloader
- Bundle ID: `com.celo10862.tiktokvideodownloader`
- Minimum iOS: 14.0
- SwiftUI
