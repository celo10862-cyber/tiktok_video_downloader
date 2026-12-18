
import SwiftUI
import UIKit
import AVKit
import Photos
import WebKit
import MediaPlayer

// MARK: - Models

struct DownloadOption: Identifiable {
    let id = UUID()
    let title: String
    let url: URL
}

struct SavedFile: Identifiable {
    let id = UUID()
    let url: URL

    var name: String {
        url.lastPathComponent
    }
}

// MARK: - Downloader

final class DownloaderModel: ObservableObject {

    @Published var link = ""
    @Published var options: [DownloadOption] = []
    @Published var previewPlayer: AVPlayer?
    @Published var files: [SavedFile] = []
    @Published var status = "Paste a public TikTok video link."
    @Published var loading = false
    @Published var downloading: UUID?
    @Published var savingToPhotos: URL?
    @Published var currentTitle = "VOLT Media"

    // Public HTTPS extraction provider.
    private let api = URL(string: "https://www.tikwm.com/api/")!

    init() {
        refreshFiles()
    }

    // MARK: Lookup

    func lookup() {
        guard !loading else { return }

        let value = link.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let parsed = URL(string: value),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = parsed.host?.lowercased(),
              host == "tiktok.com" || host.hasSuffix(".tiktok.com") else {
            status = "Enter a valid TikTok video URL."
            return
        }

        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "url", value: value),
            URLQueryItem(name: "hd", value: "1")
        ]

        guard let body = components.percentEncodedQuery?.data(using: .utf8) else {
            status = "Could not prepare lookup request."
            return
        }

        loading = true
        options = []

        // Keep current media playing while a new TikTok lookup runs.
        status = "Looking up TikTok video..."

        var request = URLRequest(url: api)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 45

        request.setValue(
            "application/x-www-form-urlencoded; charset=UTF-8",
            forHTTPHeaderField: "Content-Type"
        )

        request.setValue(
            "application/json",
            forHTTPHeaderField: "Accept"
        )

        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Version/17.0 Mobile Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in

            DispatchQueue.main.async {
                guard let self = self else { return }

                self.loading = false

                if let error = error {
                    self.status = "Lookup failed: \(error.localizedDescription)"
                    return
                }

                guard let http = response as? HTTPURLResponse else {
                    self.status = "Invalid provider response."
                    return
                }

                guard (200...299).contains(http.statusCode),
                      let data = data else {
                    self.status = "Provider HTTP error: \(http.statusCode)"
                    return
                }

                do {
                    guard let root = try JSONSerialization.jsonObject(with: data)
                            as? [String: Any] else {
                        self.status = "Invalid JSON response."
                        return
                    }

                    let code = root["code"] as? Int ?? -1

                    guard code == 0,
                          let payload = root["data"] as? [String: Any] else {

                        self.status = root["msg"] as? String
                            ?? "TikTok extraction failed."

                        return
                    }

                    var found: [DownloadOption] = []

                    // HD, standard and watermarked alternatives.
                    let candidates: [(String?, String)] = [
                        (
                            payload["hdplay"] as? String,
                            "HD · No watermark"
                        ),
                        (
                            payload["play"] as? String,
                            "Standard · No watermark"
                        ),
                        (
                            payload["wmplay"] as? String,
                            "Standard · Watermarked"
                        )
                    ]

                    for (rawURL, title) in candidates {

                        guard let rawURL = rawURL,
                              let url = URL(string: rawURL),
                              let scheme = url.scheme?.lowercased(),
                              scheme == "https" || scheme == "http" else {
                            continue
                        }

                        if !found.contains(where: { $0.url == url }) {
                            found.append(
                                DownloadOption(
                                    title: title,
                                    url: url
                                )
                            )
                        }
                    }

                    self.options = found

                    if found.isEmpty {
                        self.status = "No downloadable video links returned."
                    } else {
                        let title = payload["title"] as? String ?? ""

                        self.status = title.isEmpty
                            ? "Video ready. Choose a download option."
                            : "Video ready: \(title)"
                    }

                } catch {
                    self.status = "JSON parsing failed: \(error.localizedDescription)"
                }
            }

        }.resume()
    }

    // MARK: Download

    func download(_ option: DownloadOption) {

        guard downloading == nil else { return }

        downloading = option.id
        status = "Downloading \(option.title)..."

        var request = URLRequest(url: option.url)
        request.timeoutInterval = 180

        request.setValue(
            "video/*,application/octet-stream;q=0.9,*/*;q=0.5",
            forHTTPHeaderField: "Accept"
        )

        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Version/17.0 Mobile Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )

        request.setValue(
            "https://www.tikwm.com/",
            forHTTPHeaderField: "Referer"
        )

        URLSession.shared.downloadTask(with: request) { [weak self] tempURL, response, error in

            guard let self = self else { return }

            let result: Result<URL, Error>

            do {
                if let error = error {
                    throw error
                }

                guard let tempURL = tempURL,
                      let http = response as? HTTPURLResponse else {

                    throw NSError(
                        domain: "TikTokDownloader",
                        code: 1,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "No valid download response."
                        ]
                    )
                }

                guard (200...299).contains(http.statusCode) else {
                    throw NSError(
                        domain: "TikTokDownloader",
                        code: http.statusCode,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "Download server returned HTTP \(http.statusCode)."
                        ]
                    )
                }

                let values = try tempURL.resourceValues(
                    forKeys: [.fileSizeKey]
                )

                guard (values.fileSize ?? 0) > 1024 else {
                    throw NSError(
                        domain: "TikTokDownloader",
                        code: 2,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "Downloaded file is empty or too small."
                        ]
                    )
                }

                // Check MP4 file signature.
                let handle = try FileHandle(forReadingFrom: tempURL)
                let header = try handle.read(upToCount: 12) ?? Data()
                try? handle.close()

                guard header.count >= 8,
                      String(
                        data: header[4..<8],
                        encoding: .ascii
                      ) == "ftyp" else {

                    throw NSError(
                        domain: "TikTokDownloader",
                        code: 3,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "The provider did not return a valid MP4 video."
                        ]
                    )
                }

                let folder = try self.downloadFolder()

                let filename =
                    "TikTok-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6)).mp4"

                let destination = folder.appendingPathComponent(filename)

                // Move temporary file before the callback returns.
                try FileManager.default.moveItem(
                    at: tempURL,
                    to: destination
                )

                result = .success(destination)

            } catch {
                result = .failure(error)
            }

            DispatchQueue.main.async {

                self.downloading = nil

                switch result {

                case .success(let url):

                    self.refreshFiles()

                    self.currentTitle = url.deletingPathExtension().lastPathComponent
                    self.previewPlayer = VOLTPlaybackManager.shared.play(
                        url: url,
                        title: self.currentTitle
                    )
                    self.status = "Downloaded: \(url.lastPathComponent)"

                case .failure(let error):

                    self.status = "Download failed: \(error.localizedDescription)"
                }
            }

        }.resume()
    }

    // MARK: Photos

    func saveToPhotos(_ file: SavedFile) {

        guard savingToPhotos == nil else { return }

        savingToPhotos = file.url
        status = "Checking Photos permission..."

        PHPhotoLibrary.requestAuthorization(for: .addOnly) {
            [weak self] authorization in

            guard let self = self else { return }

            guard authorization == .authorized ||
                  authorization == .limited else {

                DispatchQueue.main.async {

                    self.savingToPhotos = nil

                    self.status =
                        "Photos access denied. Enable Add Photos Only in iPhone Settings."
                }

                return
            }

            PHPhotoLibrary.shared().performChanges({

                PHAssetChangeRequest.creationRequestForAssetFromVideo(
                    atFileURL: file.url
                )

            }) { success, error in

                DispatchQueue.main.async {

                    self.savingToPhotos = nil

                    if success {
                        self.status = "Saved \(file.name) to Photos."
                    } else {
                        self.status =
                            "Could not save to Photos: \(error?.localizedDescription ?? "Unknown error")"
                    }
                }
            }
        }
    }

    // MARK: Playback

    func play(_ file: SavedFile) {
        currentTitle = file.url.deletingPathExtension().lastPathComponent
        previewPlayer = VOLTPlaybackManager.shared.play(
            url: file.url,
            title: currentTitle
        )
        status = "Playing \(file.name)."
    }

    func updateNowPlaying(rate: Double = 1.0) {
        VOLTPlaybackManager.shared.updateNowPlaying(rate: rate)
    }

    // MARK: Saved Files

    func refreshFiles() {

        do {
            let folder = try downloadFolder()

            let urls = try FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )

            files = urls
                .filter {
                    (try? $0.resourceValues(
                        forKeys: [.isRegularFileKey]
                    ).isRegularFile) == true
                }
                .sorted {
                    $0.lastPathComponent > $1.lastPathComponent
                }
                .map {
                    SavedFile(url: $0)
                }

        } catch {
            files = []
        }
    }

    private func downloadFolder() throws -> URL {

        let documents = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        )[0]

        let folder = documents.appendingPathComponent(
            "Downloads",
            isDirectory: true
        )

        try FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true,
            attributes: nil
        )

        return folder
    }
}

import SwiftUI
import AVKit
import AVFoundation

final class YouTubeModel: ObservableObject {
    @Published var link = ""
    @Published var title = "Ready when you are"
    @Published var status = "Paste a YouTube video or music URL."
    @Published var embedURL: URL?
    @Published var browseURL: URL? = URL(string: "https://www.youtube.com/feed/trending")
    @Published var loading = false

    func search(_ query: String) {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var components = URLComponents(string: "https://www.youtube.com/results")!
        components.queryItems = [URLQueryItem(name: "search_query", value: clean)]
        browseURL = components.url
        status = "Showing YouTube search results for \(clean). Select a video in the official YouTube page."
    }

    func openCategory(_ category: String) { search(category) }

    func resolve() {
        let raw = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw),
              let host = url.host?.lowercased(),
              ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be", "music.youtube.com"].contains(host) else {
            status = "Enter a valid YouTube URL."
            return
        }
        let id: String?
        if host == "youtu.be" {
            id = url.pathComponents.dropFirst().first
        } else {
            let parts = url.pathComponents
            let markerIndex = parts.firstIndex(where: { $0 == "shorts" || $0 == "live" })
            let pathID = markerIndex.flatMap { i in parts.indices.contains(i + 1) ? parts[i + 1] : nil }
            id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value ?? pathID
        }
        guard let videoID = id, !videoID.isEmpty,
              videoID.range(of: "^[A-Za-z0-9_-]{6,}$", options: .regularExpression) != nil,
              let embed = URL(string: "https://www.youtube-nocookie.com/embed/\(videoID)?playsinline=1&controls=1&rel=0") else {
            status = "Could not identify a playable YouTube video from this URL."
            return
        }
        embedURL = embed
        title = "YouTube video"
        status = "Opened in YouTube's official embedded player. Playback and PiP depend on YouTube and iOS support."
    }
}

struct YouTubeEmbedView: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.load(URLRequest(url: url))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        if view.url != url { view.load(URLRequest(url: url)) }
    }
}

struct YouTubeBrowseView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.backgroundColor = .black
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        if view.url != url { view.load(URLRequest(url: url)) }
    }
}

struct VOLTPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        if #available(iOS 14.2, *) {
            controller.canStartPictureInPictureAutomaticallyFromInline = true
        }
        controller.videoGravity = .resizeAspect
        return controller
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}

private enum VOLTTab: String, CaseIterable {
    case tiktok = "TikTok"
    case youtube = "YouTube"
    case player = "Player"
    case library = "Library"

    var icon: String {
        switch self {
        case .tiktok: return "arrow.down.to.line"
        case .youtube: return "play.rectangle.fill"
        case .player: return "waveform"
        case .library: return "square.stack.fill"
        }
    }
}

struct ContentView: View {
    @StateObject private var model = DownloaderModel()
    @StateObject private var youtube = YouTubeModel()
    @StateObject private var playback = VOLTPlaybackManager.shared
    @State private var tab: VOLTTab = .youtube
    @State private var shareURL: URL?
    @State private var showShare = false
    @State private var discoveryQuery = ""
    @State private var playbackSpeed: Double = 1.0

    private let cyan = Color(red: 0.10, green: 0.92, blue: 0.98)
    private let violet = Color(red: 0.62, green: 0.30, blue: 1.0)
    private let pink = Color(red: 1.0, green: 0.20, blue: 0.66)
    private let ink = Color(red: 0.025, green: 0.035, blue: 0.075)

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                topBar
                Group {
                    switch tab {
                    case .tiktok: tiktokPage
                    case .youtube: youtubePage
                    case .player: playerPage
                    case .library: libraryPage
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if playback.player != nil {
                    miniPlayerBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                bottomBar
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showShare, onDismiss: { shareURL = nil }) {
            if let url = shareURL { ShareSheet(items: [url]) }
        }
        .onAppear {
            configureAudioSession()
        }
    }

    private var background: some View {
        ZStack {
            ink.ignoresSafeArea()
            Circle().fill(cyan.opacity(0.13)).frame(width: 280, height: 280).blur(radius: 90).offset(x: -150, y: -330)
            Circle().fill(violet.opacity(0.16)).frame(width: 320, height: 320).blur(radius: 100).offset(x: 170, y: 120)
            Circle().fill(pink.opacity(0.08)).frame(width: 240, height: 240).blur(radius: 90).offset(x: -140, y: 500)
        }
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(LinearGradient(colors: [cyan, violet], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "bolt.fill").font(.system(size: 20, weight: .black)).foregroundColor(.black)
            }
            .frame(width: 42, height: 42)
            .shadow(color: cyan.opacity(0.45), radius: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text("V O L T").font(.system(size: 18, weight: .black, design: .rounded)).foregroundColor(.white)
                Text("MEDIA // NEON PLAYER").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(cyan)
            }
            Spacer()
            Image(systemName: "waveform")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(cyan)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var miniPlayerBar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 25))
                    .foregroundColor(cyan)
                    .shadow(color: cyan.opacity(0.55), radius: 8)
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { tab = .player }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(playback.title)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(playback.isPlaying ? "NOW PLAYING · BACKGROUND READY" : "PAUSED · VOLT PLAYER")
                            .font(.system(size: 7, weight: .black, design: .monospaced))
                            .foregroundColor(cyan.opacity(0.8))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(PlainButtonStyle())
                Spacer(minLength: 2)
                Button { playback.seek(by: -15) } label: {
                    Image(systemName: "gobackward.15").font(.system(size: 16, weight: .semibold)).foregroundColor(.white.opacity(0.75))
                }
                Button { playback.togglePlayback() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .black))
                        .foregroundColor(.black)
                        .frame(width: 34, height: 34)
                        .background(cyan)
                        .clipShape(Circle())
                        .shadow(color: cyan.opacity(0.35), radius: 8)
                }
                Button { playback.seek(by: 15) } label: {
                    Image(systemName: "goforward.15").font(.system(size: 16, weight: .semibold)).foregroundColor(.white.opacity(0.75))
                }
                Button {
                    playback.stop()
                    model.previewPlayer = nil
                    model.status = "Playback stopped."
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .black)).foregroundColor(.white.opacity(0.5))
                        .padding(.leading, 3)
                }
            }
            ProgressView(value: playback.progress)
                .progressViewStyle(LinearProgressViewStyle(tint: cyan))
                .frame(height: 2)
            if let error = playback.playbackError {
                Text(error).font(.system(size: 8)).foregroundColor(pink).lineLimit(2)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
        .background(Color(red: 0.035, green: 0.045, blue: 0.085))
        .overlay(Rectangle().fill(cyan.opacity(0.22)).frame(height: 1), alignment: .top)
    }

    private var bottomBar: some View {
        HStack(spacing: 4) {
            ForEach(VOLTTab.allCases, id: \.self) { item in
                Button { withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { tab = item } } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.icon).font(.system(size: 17, weight: .semibold))
                        Text(item.rawValue.uppercased()).font(.system(size: 8, weight: .heavy, design: .rounded))
                    }
                    .foregroundColor(tab == item ? cyan : .white.opacity(0.43))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(tab == item ? cyan.opacity(0.10) : .clear)
                    .overlay(
                        ZStack(alignment: .top) {
                            if tab == item {
                                Capsule()
                                    .fill(cyan)
                                    .frame(width: 26, height: 2)
                                    .shadow(color: cyan, radius: 7)
                            }
                        },
                        alignment: .top
                    )
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 5)
        .background(ink.opacity(0.96))
        .overlay(Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1), alignment: .top)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("NEXT-GEN MEDIA HUB").font(.system(size: 9, weight: .black, design: .monospaced)).foregroundColor(cyan)
                Spacer()
                HStack(spacing: 5) { Circle().fill(Color.green).frame(width: 6, height: 6); Text("SYSTEM ONLINE").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(.white.opacity(0.6)) }
            }
            Text("YOUR MEDIA.\nYOUR UNIVERSE.")
                .font(.system(size: 31, weight: .black, design: .rounded))
                
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
            Text("Stream it. Save it. Take it anywhere.")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.58))
            HStack(spacing: 7) {
                featurePill("ONLINE DISCOVERY", icon: "safari", tint: cyan)
                featurePill("LOCAL BACKGROUND", icon: "headphones", tint: violet)
                featurePill("YOUR LIBRARY", icon: "square.stack", tint: pink)
            }
            .padding(.top, 4)
        }
        .padding(18)
        .background(
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 24).fill(LinearGradient(colors: [Color(red: 0.07, green: 0.14, blue: 0.24), Color(red: 0.12, green: 0.07, blue: 0.24), Color(red: 0.06, green: 0.07, blue: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Circle().stroke(cyan.opacity(0.18), lineWidth: 1).frame(width: 170).offset(x: 45, y: -58)
                Circle().stroke(violet.opacity(0.18), lineWidth: 1).frame(width: 125).offset(x: 23, y: -35)
                Image(systemName: "waveform.path").font(.system(size: 80, weight: .ultraLight)).foregroundColor(cyan.opacity(0.13)).rotationEffect(.degrees(-12)).offset(x: -12, y: 15)
            }
        )
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(LinearGradient(colors: [cyan.opacity(0.45), violet.opacity(0.35), .white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
        .shadow(color: violet.opacity(0.16), radius: 22, y: 10)
    }

    private func featurePill(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 8, weight: .bold))
            Text(title).font(.system(size: 7, weight: .heavy, design: .monospaced))
        }
        .foregroundColor(tint)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(tint.opacity(0.10))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.25), lineWidth: 0.7))
    }

    private var youtubePage: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 17) {
                hero
                VStack(alignment: .leading, spacing: 11) {
                    sectionTitle("DISCOVER & SEARCH", subtitle: "LIVE RESULTS FROM YOUTUBE")
                    HStack(spacing: 9) {
                        Image(systemName: "magnifyingglass").foregroundColor(cyan)
                        TextField("Search videos, music, creators...", text: $discoveryQuery)
                            .font(.system(size: 12, weight: .medium)).foregroundColor(.white)
                            .autocapitalization(.none).disableAutocorrection(true)
            
                        Button { youtube.search(discoveryQuery) } label: {
                            Image(systemName: "arrow.right.circle.fill").font(.system(size: 22)).foregroundColor(cyan)
                        }
                        .disabled(discoveryQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(13).background(Color.white.opacity(0.055))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(cyan.opacity(0.28), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["Trending", "Music", "Gaming", "Technology", "News", "Sports", "Comedy"], id: \.self) { item in
                                Button { youtube.openCategory(item == "Trending" ? "trending videos" : item) } label: {
                                    Text(item.uppercased()).font(.system(size: 8, weight: .black, design: .monospaced))
                                        .foregroundColor(item == "Trending" ? .black : cyan)
                                        .padding(.horizontal, 12).padding(.vertical, 9)
                                        .background(item == "Trending" ? cyan : cyan.opacity(0.09))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                    }
                    if let browseURL = youtube.browseURL {
                        YouTubeBrowseView(url: browseURL)
                            .frame(height: 330)
                            .clipShape(RoundedRectangle(cornerRadius: 17))
                            .overlay(RoundedRectangle(cornerRadius: 17).stroke(violet.opacity(0.35), lineWidth: 1))
                    }
                    Text("Search and browse are provided by YouTube. Select videos in the official YouTube results page; playback restrictions are controlled by YouTube and iOS.")
                        .font(.system(size: 9)).foregroundColor(.white.opacity(0.40))
                }
                HStack {
                    sectionTitle("OPEN BY LINK", subtitle: "OFFICIAL YOUTUBE EMBEDDED PLAYER")
                    Spacer()
                    Text("ON-DEVICE PLAYER").font(.system(size: 8, weight: .black, design: .monospaced)).foregroundColor(violet)
                }
                neonInput(text: $youtube.link, placeholder: "Paste YouTube video / music URL", icon: "link")
                Button { youtube.resolve() } label: {
                    HStack(spacing: 9) {
                        if youtube.loading { ProgressView().accentColor(.black) } else { Image(systemName: "sparkles") }
                        Text(youtube.loading ? "OPENING PLAYER" : "OPEN VIDEO")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }
                    .font(.system(size: 12, weight: .black, design: .rounded))
                    .foregroundColor(.black).padding(16)
                    .background(LinearGradient(colors: [cyan, Color(red: 0.30, green: 0.76, blue: 1)], startPoint: .leading, endPoint: .trailing))
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                    .shadow(color: cyan.opacity(0.28), radius: 15, y: 5)
                }
                .disabled(youtube.loading || youtube.link.isEmpty)
                statusCard(youtube.status, tint: cyan)
                if let embed = youtube.embedURL {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionTitle("NOW STREAMING", subtitle: "OFFICIAL YOUTUBE PLAYER")
                        YouTubeEmbedView(url: embed)
                            .frame(height: 245)
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                            .overlay(RoundedRectangle(cornerRadius: 18).stroke(cyan.opacity(0.35), lineWidth: 1))
                    }
                }
                HStack(spacing: 12) {
                    featureTile("LOCAL BACKGROUND", detail: "Supported AVPlayer media", icon: "headphones", color: violet)
                    featureTile("PICTURE-IN-PICTURE", detail: "Compatible native video", icon: "pip", color: pink)
                }
                Text("YouTube opens through its official embedded player. This no-server build does not extract or download YouTube streams. Background playback and PiP are controlled by YouTube, the media source, and iOS.")
                    .font(.system(size: 9)).foregroundColor(.white.opacity(0.38)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18).padding(.top, 5).padding(.bottom, 22)
        }
    }

    private var tiktokPage: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("TIKTOK // DOWNLOADER").font(.system(size: 9, weight: .black, design: .monospaced)).foregroundColor(pink)
                        Text("Capture the moment.").font(.system(size: 27, weight: .black, design: .rounded)).foregroundColor(.white)
                        Text("Your existing TikTok workflow, upgraded.").font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                    }
                    Spacer()
                    Image(systemName: "music.note").font(.system(size: 34, weight: .bold)).foregroundColor(cyan).shadow(color: pink.opacity(0.5), radius: 14)
                }
                neonInput(text: $model.link, placeholder: "Paste TikTok video URL", icon: "link", paste: {
                    if let value = UIPasteboard.general.string { model.link = value }
                })
                Button { model.lookup() } label: {
                    HStack {
                        if model.loading { ProgressView().accentColor(.black) } else { Image(systemName: "bolt.fill") }
                        Text(model.loading ? "SCANNING TIKTOK" : "FIND VIDEO")
                        Spacer()
                        Image(systemName: "arrow.down.circle.fill").font(.system(size: 18))
                    }
                    .font(.system(size: 12, weight: .black, design: .rounded))
                    .foregroundColor(.black).padding(16)
                    .background(LinearGradient(colors: [pink, violet], startPoint: .leading, endPoint: .trailing))
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                    .shadow(color: pink.opacity(0.27), radius: 14, y: 5)
                }
                .disabled(model.loading || model.link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                statusCard(model.status, tint: pink)
                if let player = model.previewPlayer {
                    VStack(alignment: .leading, spacing: 9) {
                        sectionTitle("VIDEO PREVIEW", subtitle: "LOCAL PLAYBACK")
                        VideoPlayer(player: player).frame(height: 215).clipShape(RoundedRectangle(cornerRadius: 18))
                    }
                }
                if !model.options.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionTitle("DOWNLOAD QUALITY", subtitle: "SELECT YOUR VERSION")
                        ForEach(model.options) { option in
                            Button { model.download(option) } label: {
                                HStack {
                                    Image(systemName: "video.fill").foregroundColor(pink)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(option.title).font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                                        Text("MP4 • Save to device").font(.system(size: 9)).foregroundColor(.white.opacity(0.42))
                                    }
                                    Spacer()
                                    if model.downloading == option.id { ProgressView().accentColor(pink) } else { Image(systemName: "arrow.down.to.line").foregroundColor(cyan) }
                                }
                                .padding(14).voltCard()
                            }
                            .disabled(model.downloading != nil)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("YOUR TIKTOK FILES", subtitle: "\(model.files.count) SAVED ITEMS")
                    if model.files.isEmpty { emptyState("Your downloaded TikTok videos appear here.", icon: "film") }
                    else {
                        ForEach(model.files.prefix(5)) { file in
                            fileRow(file)
                        }
                    }
                }
                Text("Only save content you own or have permission to use. TikWM is an independent third-party provider.")
                    .font(.system(size: 9)).foregroundColor(.white.opacity(0.38))
            }
            .padding(.horizontal, 18).padding(.top, 5).padding(.bottom, 22)
        }
    }

    private var playerPage: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("VOLT // PLAYER DECK")
                            .font(.system(size: 9, weight: .black, design: .monospaced))
                            .foregroundColor(cyan)
                        Text("Now playing")
                            .font(.system(size: 27, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                    }
                    Spacer()
                    Image(systemName: "waveform.path")
                        .font(.system(size: 25, weight: .bold))
                        .foregroundColor(violet)
                        .shadow(color: violet.opacity(0.7), radius: 12)
                }

                if let player = playback.player {
                    VStack(alignment: .leading, spacing: 14) {
                        ZStack(alignment: .topTrailing) {
                            VOLTPlayerView(player: player)
                                .frame(height: 235)
                                .clipShape(RoundedRectangle(cornerRadius: 20))
                                .overlay(RoundedRectangle(cornerRadius: 20).stroke(cyan.opacity(0.45), lineWidth: 1))
                                .shadow(color: cyan.opacity(0.12), radius: 18)
                            HStack(spacing: 5) {
                                Circle().fill(pink).frame(width: 6, height: 6)
                                Text("VOLT LIVE DECK")
                                    .font(.system(size: 8, weight: .black, design: .monospaced))
                            }
                            .padding(.horizontal, 9).padding(.vertical, 7)
                            .background(Color.black.opacity(0.72))
                            .clipShape(Capsule())
                            .padding(10)
                            .allowsHitTesting(false)
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text(playback.title)
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .lineLimit(2)
                            Text(playback.isPlaying ? "PLAYING · BACKGROUND AUDIO READY" : "READY · VOLT MEDIA PLAYER")
                                .font(.system(size: 8, weight: .black, design: .monospaced))
                                .foregroundColor(cyan.opacity(0.85))
                        }

                        VStack(spacing: 5) {
                            Slider(value: Binding(
                                get: { playback.progress },
                                set: { playback.seek(to: $0 * max(playback.duration, 0)) }
                            ), in: 0...1)
                            .accentColor(cyan)
                            HStack {
                                Text(playerTime(playback.elapsed))
                                Spacer()
                                Text(playerTime(playback.duration))
                            }
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.48))
                        }

                        HStack(spacing: 0) {
                            Spacer()
                            Button { playback.seek(by: -15) } label: {
                                Image(systemName: "gobackward.15")
                                    .font(.system(size: 25, weight: .medium))
                                    .foregroundColor(.white.opacity(0.85))
                            }
                            Spacer()
                            Button { playback.togglePlayback() } label: {
                                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 23, weight: .black))
                                    .foregroundColor(.black)
                                    .frame(width: 62, height: 62)
                                    .background(LinearGradient(colors: [cyan, Color(red: 0.30, green: 0.76, blue: 1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .clipShape(Circle())
                                    .shadow(color: cyan.opacity(0.45), radius: 15)
                            }
                            Spacer()
                            Button { playback.seek(by: 15) } label: {
                                Image(systemName: "goforward.15")
                                    .font(.system(size: 25, weight: .medium))
                                    .foregroundColor(.white.opacity(0.85))
                            }
                            Spacer()
                        }
                        .padding(.vertical, 3)

                        HStack(spacing: 10) {
                            Image(systemName: "speaker.fill").foregroundColor(cyan).font(.system(size: 11))
                            Slider(value: Binding(
                                get: { Double(player.volume) },
                                set: { player.volume = Float($0) }
                            ), in: 0...1)
                            .accentColor(violet)
                            Image(systemName: "speaker.wave.3.fill").foregroundColor(violet).font(.system(size: 11))
                            Menu {
                                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { speed in
                                    Button {
                                        playbackSpeed = speed
                                        if playback.isPlaying { player.playImmediately(atRate: Float(speed)) }
                                        playback.updateNowPlaying(rate: speed)
                                    } label: {
                                        if playbackSpeed == speed {
                                            Label("\(speed, specifier: "%.2g")×", systemImage: "checkmark")
                                        } else {
                                            Text("\(speed, specifier: "%.2g")×")
                                        }
                                    }
                                }
                            } label: {
                                Text("\(playbackSpeed, specifier: "%.2g")×")
                                    .font(.system(size: 10, weight: .black, design: .monospaced))
                                    .foregroundColor(cyan)
                                    .padding(.horizontal, 10).padding(.vertical, 8)
                                    .background(cyan.opacity(0.10))
                                    .clipShape(Capsule())
                            }
                        }

                        if let error = playback.playbackError {
                            Text(error)
                                .font(.system(size: 10))
                                .foregroundColor(pink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(15)
                    .background(Color.white.opacity(0.045))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(LinearGradient(colors: [cyan.opacity(0.35), violet.opacity(0.22), pink.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "waveform.badge.plus")
                            .font(.system(size: 42, weight: .light))
                            .foregroundColor(cyan)
                            .shadow(color: cyan.opacity(0.45), radius: 14)
                        Text("YOUR DECK IS READY")
                            .font(.system(size: 13, weight: .black, design: .monospaced))
                            .foregroundColor(.white)
                        Text("Play a downloaded video or an authorized media URL to unlock the VOLT controls.")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.48))
                            .multilineTextAlignment(.center)
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { tab = .tiktok }
                        } label: {
                            Label("OPEN DOWNLOADS", systemImage: "arrow.down.circle.fill")
                                .font(.system(size: 10, weight: .black, design: .monospaced))
                                .foregroundColor(.black)
                                .padding(.horizontal, 16).padding(.vertical, 12)
                                .background(cyan).clipShape(Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 42).padding(.horizontal, 22)
                    .background(Color.white.opacity(0.045))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(cyan.opacity(0.25), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                }

                HStack(spacing: 10) {
                    featureTile("BACKGROUND AUDIO", detail: "Supported media", icon: "headphones", color: cyan)
                    featureTile("PICTURE-IN-PICTURE", detail: "Native AVPlayer", icon: "pip", color: violet)
                }
                Text("VOLT controls work with local files and authorized direct media. YouTube remains in its official embedded player and controls its own background and PiP support.")
                    .font(.system(size: 9)).foregroundColor(.white.opacity(0.38))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
        }
    }

    private func playerTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private var libraryPage: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("MEDIA LIBRARY", subtitle: "ALL LOCAL DOWNLOADS")
                HStack(spacing: 10) {
                    statCard("\(model.files.count)", label: "TIKTOK FILES", tint: pink)
                    statCard(youtube.embedURL == nil ? "0" : "1", label: "YT PLAYER", tint: cyan)
                }
                if model.files.isEmpty { emptyState("Your local media library is empty. Download something to get started.", icon: "square.stack") }
                else {
                    ForEach(model.files) { file in fileRow(file) }
                }
                Text("Files are stored in the app's Documents/Downloads folder and are visible in the iOS Files app.")
                    .font(.system(size: 10)).foregroundColor(.white.opacity(0.42))
            }
            .padding(18)
        }
        .onAppear { model.refreshFiles() }
    }


    private func neonInput(text: Binding<String>, placeholder: String, icon: String, paste: (() -> Void)? = nil) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundColor(cyan)
            TextField(placeholder, text: text)
                .keyboardType(.URL).autocapitalization(.none).disableAutocorrection(true)
                .font(.system(size: 12, weight: .medium)).foregroundColor(.white)
            if let paste = paste {
                Button(action: paste) { Text("PASTE").font(.system(size: 9, weight: .black)).foregroundColor(cyan) }
            }
        }
        .padding(15)
        .background(Color.white.opacity(0.055))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(cyan.opacity(0.28), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func statusCard(_ message: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "waveform.path.ecg").foregroundColor(tint).padding(.top, 1)
            Text(message).font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.72)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(13).voltCard()
    }

    private func sectionTitle(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.system(size: 13, weight: .black, design: .rounded)).foregroundColor(.white).lineLimit(2)
            Text(subtitle).font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(cyan.opacity(0.75))
        }
    }

    private func featureTile(_ title: String, detail: String, icon: String, color: Color) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundColor(color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 8, weight: .black, design: .monospaced)).foregroundColor(.white)
                Text(detail).font(.system(size: 8)).foregroundColor(.white.opacity(0.48))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12).voltCard()
    }

    private func statCard(_ value: String, label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value).font(.system(size: 25, weight: .black, design: .rounded)).foregroundColor(tint)
            Text(label).font(.system(size: 8, weight: .black, design: .monospaced)).foregroundColor(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14).voltCard()
    }

    private func fileRow(_ file: SavedFile) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(LinearGradient(colors: [violet.opacity(0.25), cyan.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "film").foregroundColor(cyan)
            }.frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.name).font(.system(size: 10, weight: .bold)).foregroundColor(.white).lineLimit(1)
                Text("LOCAL MEDIA FILE").font(.system(size: 7, weight: .bold, design: .monospaced)).foregroundColor(.white.opacity(0.4))
            }
            Spacer(minLength: 3)
            Button { model.play(file); tab = .player } label: { Image(systemName: "play.circle.fill").font(.system(size: 21)).foregroundColor(cyan) }
            Button { shareURL = file.url; showShare = true } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 16)).foregroundColor(violet) }
            if ["mp4", "mov", "m4v"].contains(file.url.pathExtension.lowercased()) {
                Button { model.saveToPhotos(file) } label: { Image(systemName: "photo.badge.plus").font(.system(size: 16)).foregroundColor(pink) }
            }
        }
        .padding(10).voltCard()
    }

    private func emptyState(_ text: String, icon: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 30, weight: .light)).foregroundColor(cyan.opacity(0.7))
            Text(text).font(.system(size: 11)).foregroundColor(.white.opacity(0.48)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(26).voltCard()
    }

    private func playerAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 10, weight: .black)).foregroundColor(cyan).frame(maxWidth: .infinity).padding(13).background(cyan.opacity(0.10)).clipShape(RoundedRectangle(cornerRadius: 11))
        }
    }

    private func configureAudioSession() {
        playback.configure()
    }
}

private extension View {
    func voltCard() -> some View {
        self.background(Color.white.opacity(0.055))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 15))
    }
}


struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(
            activityItems: items,
            applicationActivities: nil
        )
    }

    func updateUIViewController(
        _ controller: UIActivityViewController,
        context: Context
    ) {}
}
