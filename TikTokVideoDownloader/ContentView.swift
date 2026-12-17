import SwiftUI
import UIKit
import AVKit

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
        status = "Looking up available files..."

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

                guard (200...299).contains(http.statusCode),
                      let data = data else {
                    self.status = "HTTP error: \(http.statusCode)"
                    return
                }

                do {
                    let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]

                    guard (root["ok"] as? Bool) == true,
                          let payload = root["data"] as? [String: Any] else {
                        self.status = root["error"] as? String
                            ?? root["message"] as? String
                            ?? "Video extraction failed."
                        return
                    }

                    var found: [DownloadOption] = []
                    let mediaItems = payload["media"] as? [[String: Any]] ?? []

                    for item in mediaItems {
                        let type = (item["type"] as? String ?? "").lowercased()
                        guard type == "video" else { continue }

                        let variants = item["variants"] as? [[String: Any]] ?? []

                        for variant in variants {
                            guard let rawURL = variant["url"] as? String,
                                  let url = URL(string: rawURL),
                                  url.scheme?.lowercased() == "https" else {
                                continue
                            }

                            let quality = variant["quality"] as? String ?? "Video"
                            let width = variant["width"] as? Int
                            let height = variant["height"] as? Int

                            var title = quality
                            if let width = width, let height = height {
                                title += " (\(width)x\(height))"
                            }

                            if !found.contains(where: { $0.url == url }) {
                                found.append(DownloadOption(title: title, url: url))
                            }
                        }
                    }

                    self.options = found

                    if let first = found.first {
                        self.previewPlayer = AVPlayer(url: first.url)
                    } else {
                        self.previewPlayer = nil
                    }

                    self.status = found.isEmpty
                        ? "No downloadable video variants found."
                        : "Video ready. Choose a quality to download."

                } catch {
                    self.status = "JSON parsing failed: \(error.localizedDescription)"
                }
            }
        }.resume()
    }
    func download(_ option: DownloadOption) {
        downloading = option.id
        status = "Downloading \(option.title)…"
        URLSession.shared.downloadTask(with: option.url) { [weak self] temp, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.downloading = nil
                if let error = error { self.status = "Download failed: \(error.localizedDescription)"; return }
                guard let temp = temp else { self.status = "No file was returned."; return }
                do {
                    let folder = try self.downloadFolder()
                    let ext = option.title.contains("MP3") ? "mp3" : "mp4"
                    let proposed = response?.suggestedFilename ?? ""
                    let name = proposed.isEmpty ? "TikTok-\(Int(Date().timeIntervalSince1970)).\(ext)" : proposed
                    let safe = name.replacingOccurrences(of: "/", with: "_")
                    var target = folder.appendingPathComponent(safe)
                    if FileManager.default.fileExists(atPath: target.path) {
                        target = folder.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(safe)")
                    }
                    try FileManager.default.moveItem(at: temp, to: target)
                    self.refreshFiles()
                    self.status = "Saved \(target.lastPathComponent) to Files → On My iPhone → TikTok Video Downloader → Downloads."
                } catch { self.status = "Could not save file: \(error.localizedDescription)" }
            }
        }.resume()
    }

    func refreshFiles() {
        do {
            let folder = try downloadFolder()
            let urls = try FileManager.default.contentsOfDirectory(at: folder,
                includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            files = urls.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }.map { SavedFile(url: $0) }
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

    var body: some View {
        NavigationView {
            ZStack {
                Color(red: 0.035, green: 0.045, blue: 0.065).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: "arrow.down.circle.fill").font(.system(size: 34, weight: .bold)).foregroundColor(Color(red: 0.0, green: 0.82, blue: 0.86))
                                Spacer()
                                Text("NATIVE iOS").font(.caption.bold()).foregroundColor(Color(red: 0.0, green: 0.82, blue: 0.86))
                                    .padding(9).background(Color.white.opacity(0.08)).cornerRadius(12)
                            }
                            Text("TikTok Downloader").font(.system(size: 30, weight: .bold, design: .rounded)).foregroundColor(.white)
                            Text("Download and manage saved files in one place.").font(.subheadline).foregroundColor(.white.opacity(0.65))
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            Text("TIKTOK VIDEO LINK").font(.caption.bold()).foregroundColor(.white.opacity(0.65))
                            HStack {
                                Image(systemName: "link").foregroundColor(Color(red: 0.0, green: 0.82, blue: 0.86))
                                TextField("Paste TikTok video URL", text: $model.link)
                                    .keyboardType(.URL).autocapitalization(.none).disableAutocorrection(true)
                                    .foregroundColor(.white)
                                Button {
                                    if let text = UIPasteboard.general.string { model.link = text }
                                } label: { Image(systemName: "doc.on.clipboard").foregroundColor(Color(red: 0.0, green: 0.82, blue: 0.86)) }
                            }
                            .padding(14).background(Color.white.opacity(0.07)).cornerRadius(12)
                            Button(action: model.lookup) {
                                HStack {
                                    if model.loading { ProgressView().accentColor(.black) }
                                    else { Image(systemName: "magnifyingglass") }
                                    Text(model.loading ? "Checking…" : "Find downloadable files").fontWeight(.semibold)
                                }
                                .frame(maxWidth: .infinity).padding(.vertical, 15)
                                .background(Color(red: 0.0, green: 0.82, blue: 0.86)).foregroundColor(.black).cornerRadius(12)
                            }
                            .disabled(model.loading || model.link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(16).background(Color.white.opacity(0.05)).cornerRadius(18)

                        VStack(alignment: .leading, spacing: 8) {
                            Label("STATUS", systemImage: "info.circle").font(.caption.bold()).foregroundColor(Color(red: 0.0, green: 0.82, blue: 0.86))
                            Text(model.status).font(.subheadline).foregroundColor(.white.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.05)).cornerRadius(15)

                        if let player = model.previewPlayer {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("VIDEO PREVIEW").font(.caption.bold()).foregroundColor(.white.opacity(0.65))
                                VideoPlayer(player: player)
                                    .frame(height: 240)
                                    .cornerRadius(14)
                                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.12), lineWidth: 1))
                            }
                        }

                        if !model.options.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("AVAILABLE DOWNLOADS").font(.caption.bold()).foregroundColor(.white.opacity(0.65))
                                ForEach(model.options) { option in
                                    Button { model.download(option) } label: {
                                        HStack {
                                            Image(systemName: option.title.contains("MP3") ? "waveform" : "video.fill")
                                            Text(option.title).fontWeight(.medium)
                                            Spacer()
                                            if model.downloading == option.id { ProgressView().accentColor(.black) }
                                            else { Image(systemName: "arrow.down.to.line") }
                                        }
                                        .foregroundColor(.black).padding(14).background(Color(red: 0.0, green: 0.82, blue: 0.86)).cornerRadius(12)
                                    }
                                    .disabled(model.downloading != nil)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("SAVED FILES", systemImage: "folder.fill").font(.caption.bold()).foregroundColor(.white.opacity(0.7))
                                Spacer()
                                Button("Refresh") { model.refreshFiles() }.font(.caption).foregroundColor(Color(red: 0.0, green: 0.82, blue: 0.86))
                            }
                            if model.files.isEmpty {
                                Text("Downloaded videos and audio files will appear here.")
                                    .font(.subheadline).foregroundColor(.white.opacity(0.55))
                            } else {
                                ForEach(model.files) { file in
                                    HStack {
                                        Image(systemName: file.name.lowercased().hasSuffix(".mp3") ? "waveform" : "film").foregroundColor(Color(red: 0.0, green: 0.82, blue: 0.86))
                                        Text(file.name).font(.subheadline).foregroundColor(.white).lineLimit(1)
                                        Spacer()
                                        Button {
                                            shareURL = file.url
                                            showShare = true
                                        } label: { Image(systemName: "square.and.arrow.up").foregroundColor(Color(red: 0.0, green: 0.82, blue: 0.86)) }
                                    }
                                    .padding(11).background(Color.white.opacity(0.055)).cornerRadius(10)
                                }
                            }
                            Text("Files → On My iPhone → TikTok Video Downloader → Downloads")
                                .font(.caption).foregroundColor(.white.opacity(0.5))
                        }
                        .padding(16).background(Color.white.opacity(0.05)).cornerRadius(18)

                        Text("Use only public content you own or have permission to save. The download API is an independent third-party service.")
                            .font(.caption2).foregroundColor(.white.opacity(0.45))
                    }
                    .padding(18)
                }
            }
            .navigationBarHidden(true)
            .sheet(isPresented: $showShare, onDismiss: { shareURL = nil }) {
                if let url = shareURL { ShareSheet(items: [url]) }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
