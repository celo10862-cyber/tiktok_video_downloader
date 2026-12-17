import SwiftUI
import UIKit
import AVKit
import Photos

struct DownloadOption: Identifiable {
    let id = UUID()
    let title: String
    let url: URL
}

struct SavedFile: Identifiable {
    let id = UUID()
    let url: URL
    var name: String { url.lastPathComponent }
}

final class DownloaderModel: ObservableObject {
    @Published var link = ""
    @Published var options: [DownloadOption] = []
    @Published var previewPlayer: AVPlayer?
    @Published var files: [SavedFile] = []
    @Published var status = "Paste a public TikTok video link."
    @Published var loading = false
    @Published var downloading: UUID?
    @Published var savingToPhotos: URL?

    // Existing provider retained until an authorized, documented replacement is available.
    private let api = "https://download-tktk-video.drummerduck.com/api/extract"

    init() { refreshFiles() }

    func lookup() {
        guard !loading else { return }
        let value = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: value),
              let host = parsed.host?.lowercased(),
              host == "tiktok.com" || host.hasSuffix(".tiktok.com") else {
            status = "Enter a valid TikTok video URL."
            return
        }
        guard var components = URLComponents(string: api) else {
            status = "Invalid API URL."
            return
        }
        components.queryItems = [URLQueryItem(name: "url", value: value)]
        guard let requestURL = components.url else {
            status = "Invalid TikTok URL."
            return
        }

        loading = true
        options = []
        previewPlayer?.pause()
        previewPlayer = nil
        status = "Looking up available files…"

        var request = URLRequest(url: requestURL)
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.loading = false
                if let error = error {
                    self.status = "Lookup failed: \(error.localizedDescription)"
                    return
                }
                guard let http = response as? HTTPURLResponse else {
                    self.status = "Invalid server response."
                    return
                }
                guard (200...299).contains(http.statusCode), let data = data else {
                    self.status = "Lookup HTTP error: \(http.statusCode)"
                    return
                }
                do {
                    let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
                    guard (root["ok"] as? Bool) == true,
                          let payload = root["data"] as? [String: Any] else {
                        self.status = root["error"] as? String ?? root["message"] as? String ?? "Video extraction failed."
                        return
                    }
                    var found: [DownloadOption] = []
                    let mediaItems = payload["media"] as? [[String: Any]] ?? []
                    for item in mediaItems where (item["type"] as? String)?.lowercased() == "video" {
                        let variants = item["variants"] as? [[String: Any]] ?? []
        for variant in variants {
            guard let quality = variant["quality"] as? String else { continue }

            var downloadComponents = URLComponents(
                string: "https://download-tktk-video.drummerduck.com/api/download"
            )
            downloadComponents?.queryItems = [
                URLQueryItem(name: "url", value: value),
                URLQueryItem(name: "quality", value: quality),
                URLQueryItem(name: "n", value: "0")
             ]

    	    guard let downloadURL = downloadComponents?.url else { continue }

            let dimensions: String
            if let width = variant["width"] as? Int,
                let height = variant["height"] as? Int {
                dimensions = " (\(width)x\(height))"
            } else {
                dimensions = ""
            }

           if !found.contains(where: { $0.url == downloadURL }) {
               found.append(
                   DownloadOption(title: quality + dimensions, url: downloadURL)
               )
            }
         }
      }
                    self.options = found
                    self.status = found.isEmpty ? "No downloadable video variants found." : "Video ready. Choose a quality to download."
                } catch {
                    self.status = "JSON parsing failed: \(error.localizedDescription)"
                }
            }
        }.resume()
    }

    func download(_ option: DownloadOption) {
        guard downloading == nil else { return }
        downloading = option.id
        status = "Downloading \(option.title)â€¦"

        var request = URLRequest(url: option.url)
        request.timeoutInterval = 120
        request.setValue("video/*,application/octet-stream;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")

        URLSession.shared.downloadTask(with: request) { [weak self] tempURL, response, error in
            guard let self = self else { return }

            let result: Result<URL, Error>

            do {
                if let error = error { throw error }
                guard let tempURL = tempURL,
                      let http = response as? HTTPURLResponse else {
                    throw NSError(domain: "TikTokDownloader", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "No valid download response."])
                }

                guard (200...299).contains(http.statusCode) else {
                    throw NSError(domain: "TikTokDownloader", code: http.statusCode,
                        userInfo: [NSLocalizedDescriptionKey: "Server returned HTTP \(http.statusCode)."])
                }

                let values = try tempURL.resourceValues(forKeys: [.fileSizeKey])
                guard (values.fileSize ?? 0) > 1024 else {
                    throw NSError(domain: "TikTokDownloader", code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Downloaded file is empty or too small."])
                }

                let handle = try FileHandle(forReadingFrom: tempURL)
                let header = try handle.read(upToCount: 12) ?? Data()
                try? handle.close()

                guard header.count >= 8,
                      String(data: header[4..<8], encoding: .ascii) == "ftyp" else {
                    throw NSError(domain: "TikTokDownloader", code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "Server did not return a valid MP4 video."])
                }

                let folder = try self.downloadFolder()
                let filename = "TikTok-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6)).mp4"
                let destination = folder.appendingPathComponent(filename)

                // Move the temporary download before the callback returns.
                try FileManager.default.moveItem(at: tempURL, to: destination)
                result = .success(destination)

            } catch {
                result = .failure(error)
            }

            DispatchQueue.main.async {
                self.downloading = nil

                switch result {
                case .success(let url):
                    self.refreshFiles()
                    let player = AVPlayer(url: url)
                    self.previewPlayer?.pause()
                    self.previewPlayer = player
                    self.status = "Downloaded: \(url.lastPathComponent)"
                    player.play()

                case .failure(let error):
                    self.status = "Download failed: \(error.localizedDescription)"
                }
            }
        }.resume()
    }

    func saveToPhotos(_ file: SavedFile) {
        guard savingToPhotos == nil else { return }
        savingToPhotos = file.url
        status = "Checking Photos permission…"
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] authorization in
            guard let self = self else { return }
            guard authorization == .authorized else {
                DispatchQueue.main.async {
                    self.savingToPhotos = nil
                    self.status = authorization == .denied || authorization == .restricted
                        ? "Photos access is denied. Enable Add Photos Only in iPhone Settings."
                        : "Photos permission was not granted."
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: file.url)
            }) { success, error in
                DispatchQueue.main.async {
                    self.savingToPhotos = nil
                    if success {
                        self.status = "Saved \(file.name) to Photos."
                    } else {
                        self.status = "Could not save to Photos: \(error?.localizedDescription ?? "Unknown error")"
                    }
                }
            }
        }
    }

    func play(_ file: SavedFile) {
        previewPlayer?.pause()
        let player = AVPlayer(url: file.url)
        previewPlayer = player
        status = "Playing \(file.name)."
        player.play()
    }

    func refreshFiles() {
        do {
            let folder = try downloadFolder()
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            files = urls.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
                .map { SavedFile(url: $0) }
        } catch { files = [] }
    }

    private func downloadFolder() throws -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
        return folder
    }
}

struct ContentView: View {
    @StateObject private var model = DownloaderModel()
    @State private var shareURL: URL?
    @State private var showShare = false

    private let accent = Color(red: 0.0, green: 0.82, blue: 0.86)
    private let backgroundColor = Color(red: 0.035, green: 0.045, blue: 0.065)

    var body: some View {
        NavigationView {
            pageContent
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private var pageContent: some View {
        ZStack {
            backgroundColor.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    headerSection
                    linkSection
                    statusSection
                    previewSection
                    downloadSection
                    savedFilesSection
                    footerSection
                }
                .padding(18)
            }
        }
        .navigationBarHidden(true)
        .sheet(isPresented: $showShare, onDismiss: clearShareURL) {
            shareSheetContent
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(accent)
                Spacer()
                Text("NATIVE iOS")
                    .font(.caption.bold())
                    .foregroundColor(accent)
                    .padding(9)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(12)
            }

            Text("TikTok Downloader")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundColor(.white)

            Text("Download and manage saved files in one place.")
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.65))
        }
    }

    private var linkSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("TIKTOK VIDEO LINK")
                .font(.caption.bold())
                .foregroundColor(.white.opacity(0.65))

            HStack {
                Image(systemName: "link").foregroundColor(accent)

                TextField("Paste TikTok video URL", text: $model.link)
                    .keyboardType(.URL)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .foregroundColor(.white)

                Button(action: pasteLink) {
                    Image(systemName: "doc.on.clipboard")
                        .foregroundColor(accent)
                }
            }
            .padding(14)
            .background(Color.white.opacity(0.07))
            .cornerRadius(12)

            Button(action: model.lookup) {
                HStack {
                    if model.loading {
                        ProgressView().accentColor(.black)
                    } else {
                        Image(systemName: "magnifyingglass")
                    }

                    Text(model.loading ? "Checking..." : "Find downloadable files")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(accent)
                .foregroundColor(.black)
                .cornerRadius(12)
            }
            .disabled(model.loading || model.link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(16)
        .background(Color.white.opacity(0.05))
        .cornerRadius(18)
    }

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("STATUS", systemImage: "info.circle")
                .font(.caption.bold())
                .foregroundColor(accent)

            Text(model.status)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05))
        .cornerRadius(15)
    }

    @ViewBuilder
    private var previewSection: some View {
        if let player = model.previewPlayer {
            VStack(alignment: .leading, spacing: 10) {
                Text("VIDEO PREVIEW")
                    .font(.caption.bold())
                    .foregroundColor(.white.opacity(0.65))

                VideoPlayer(player: player)
                    .frame(height: 240)
                    .cornerRadius(14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )
            }
        }
    }

    @ViewBuilder
    private var downloadSection: some View {
        if !model.options.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("AVAILABLE DOWNLOADS")
                    .font(.caption.bold())
                    .foregroundColor(.white.opacity(0.65))

                ForEach(model.options) { option in
                    downloadButton(for: option)
                }
            }
        }
    }

    private func downloadButton(for option: DownloadOption) -> some View {
        Button(action: { model.download(option) }) {
            HStack {
                Image(systemName: "video.fill")
                Text(option.title).fontWeight(.medium)
                Spacer()

                if model.downloading == option.id {
                    ProgressView().accentColor(.black)
                } else {
                    Image(systemName: "arrow.down.to.line")
                }
            }
            .foregroundColor(.black)
            .padding(14)
            .background(accent)
            .cornerRadius(12)
        }
        .disabled(model.downloading != nil)
    }

    private var savedFilesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("SAVED FILES", systemImage: "folder.fill")
                    .font(.caption.bold())
                    .foregroundColor(.white.opacity(0.7))

                Spacer()

                Button("Refresh", action: model.refreshFiles)
                    .font(.caption)
                    .foregroundColor(accent)
            }

            if model.files.isEmpty {
                Text("Downloaded videos will appear here.")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.55))
            } else {
                ForEach(model.files) { file in
                    savedFileRow(file)
                }
            }

            Text("Files â†’ On My iPhone â†’ TikTok Video Downloader â†’ Downloads")
                .font(.caption)
                .foregroundColor(.white.opacity(0.5))
        }
        .padding(16)
        .background(Color.white.opacity(0.05))
        .cornerRadius(18)
    }

    private func savedFileRow(_ file: SavedFile) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Image(systemName: "film").foregroundColor(accent)

                Text(file.name)
                    .font(.subheadline)
                    .foregroundColor(.white)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button(action: { model.play(file) }) {
                    Image(systemName: "play.circle.fill")
                        .foregroundColor(accent)
                }
                .accessibilityLabel("Play \(file.name)")

                Button(action: { share(file.url) }) {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundColor(accent)
                }
                .accessibilityLabel("Share \(file.name)")
            }

            Button(action: { model.saveToPhotos(file) }) {
                HStack(spacing: 7) {
                    if model.savingToPhotos == file.url {
                        ProgressView().accentColor(accent)
                    } else {
                        Image(systemName: "photo.on.rectangle.angled")
                    }

                    Text(model.savingToPhotos == file.url ? "Saving to Photos..." : "Save to Photos")
                    Spacer()
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(accent)
            }
            .disabled(model.savingToPhotos != nil)
        }
        .padding(11)
        .background(Color.white.opacity(0.055))
        .cornerRadius(10)
    }

    private var footerSection: some View {
        Text("Use only public content you own or have permission to save. Downloads use an independent third-party service.")
            .font(.caption2)
            .foregroundColor(.white.opacity(0.45))
    }

    @ViewBuilder
    private var shareSheetContent: some View {
        if let url = shareURL {
            ShareSheet(items: [url])
        }
    }

    private func pasteLink() {
        if let text = UIPasteboard.general.string {
            model.link = text
        }
    }

    private func share(_ url: URL) {
        shareURL = url
        showShare = true
    }

    private func clearShareURL() {
        shareURL = nil
    }
}
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
