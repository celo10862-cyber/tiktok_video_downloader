import SwiftUI
import WebKit

struct ContentView: View {
    @State private var link = ""
    @State private var showBrowser = false
    @State private var showInfo = false

    private var validTikTokURL: URL? {
        let value = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value),
              let host = url.host?.lowercased(),
              host == "tiktok.com" || host.hasSuffix(".tiktok.com") else { return nil }
        return url
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color(red: 0.035, green: 0.045, blue: 0.065).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Image(systemName: "arrow.down.to.line.compact")
                                    .font(.system(size: 28, weight: .bold))
                                    .foregroundColor(Color(red: 0.0, green: 0.85, blue: 0.95))
                                    .frame(width: 56, height: 56)
                                    .background(Color(red: 0.0, green: 0.85, blue: 0.95).opacity(0.15))
                                    .cornerRadius(16)
                                Spacer()
                                Text("iOS 14+")
                                    .font(.caption.weight(.semibold))
                                    .padding(9)
                                    .background(Color.white.opacity(0.08))
                                    .cornerRadius(18)
                            }
                            Text("TikTok Video\\nDownloader")
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                            Text("Save videos you have permission to keep.")
                                .foregroundColor(.white.opacity(0.65))
                        }

                        VStack(alignment: .leading, spacing: 13) {
                            Text("TikTok video link").font(.headline).foregroundColor(.white)
                            HStack {
                                Image(systemName: "link").foregroundColor(Color(red: 0.0, green: 0.85, blue: 0.95))
                                TextField("Paste TikTok video URL", text: $link)
                                    .keyboardType(.URL)
                                    .autocapitalization(.none)
                                    .autocorrectionDisabled()
                                    .foregroundColor(.white)
                                    .accessibilityLabel("TikTok video link")
                                Button {
                                    if let value = UIPasteboard.general.string { link = value }
                                } label: {
                                    Image(systemName: "doc.on.clipboard").foregroundColor(Color(red: 0.0, green: 0.85, blue: 0.95))
                                }
                                .accessibilityLabel("Paste from clipboard")
                            }
                            .padding(15)
                            .background(Color.white.opacity(0.07))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.1)))
                            .cornerRadius(14)

                            Button { showBrowser = true } label: {
                                Label("Continue to downloader", systemImage: "arrow.down.circle.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 16)
                                    .background(Color(red: 0.0, green: 0.85, blue: 0.95))
                                    .foregroundColor(.black)
                                    .cornerRadius(14)
                            }
                            .disabled(validTikTokURL == nil)
                            .opacity(validTikTokURL == nil ? 0.45 : 1)
                        }
                        .padding(18)
                        .background(Color.white.opacity(0.045))
                        .cornerRadius(20)

                        infoCard(title: "How it works", symbol: "sparkles",
                                 body: "1. Copy a TikTok link using Share → Copy link.\\n2. Paste it above and continue.\\n3. Use the available download options on the provider page.\\n4. Files downloaded by the in-app browser are saved in the app's Downloads folder.")
                        infoCard(title: "Content availability", symbol: "checkmark.shield",
                                 body: "Public posts and content you are authorized to access may work. Private, deleted, restricted or unavailable posts cannot be guaranteed. This app does not bypass TikTok privacy controls.")
                        Button("Privacy, permissions & limitations") { showInfo = true }
                            .font(.footnote).foregroundColor(Color(red: 0.0, green: 0.85, blue: 0.95))
                            .frame(maxWidth: .infinity)
                    }
                    .padding(18)
                }
            }
            .navigationBarHidden(true)
            .sheet(isPresented: $showBrowser) {
                if let url = validTikTokURL {
                    DownloaderBrowserView(videoURL: url).ignoresSafeArea(edges: .bottom)
                }
            }
            .alert(isPresented: $showInfo) {
                Alert(title: Text("Important information"),
                      message: Text("The downloader website is an independent third-party service. Its availability, supported formats and privacy practices may change. Only save content you own or have permission to download. Never enter your TikTok password into a downloader."),
                      dismissButton: .default(Text("OK")))
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func infoCard(title: String, symbol: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.headline).foregroundColor(.white)
            Text(body).font(.subheadline).foregroundColor(.white.opacity(0.7))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.045))
        .cornerRadius(20)
    }
}

private struct DownloaderBrowserView: View {
    let videoURL: URL
    @Environment(\.presentationMode) private var presentationMode
    @State private var status = ""

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                    Text("Third-party service. Only download content you may save.")
                }
                .font(.caption)
                .foregroundColor(.white.opacity(0.75))
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(Color(red: 0.08, green: 0.1, blue: 0.14))
                DownloaderWebView(videoURL: videoURL, status: $status)
                if !status.isEmpty {
                    Text(status).font(.footnote).foregroundColor(Color(red: 0.0, green: 0.85, blue: 0.95)).padding(8)
                }
            }
            .background(Color.black)
            .navigationBarTitle("Downloader", displayMode: .inline)
            .navigationBarItems(leading: Button("Close") { presentationMode.wrappedValue.dismiss() })
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

private struct DownloaderWebView: UIViewRepresentable {
    let videoURL: URL
    @Binding var status: String

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.load(URLRequest(url: URL(string: "https://www.tiktokdownload.io/")!))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        var parent: DownloaderWebView
        init(parent: DownloaderWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let escaped = parent.videoURL.absoluteString
                .replacingOccurrences(of: "\\\\", with: "\\\\\\\\")
                .replacingOccurrences(of: "'", with: "\\\\'")
            let script = """
            (function() {
              const fields = Array.from(document.querySelectorAll('input, textarea'));
              const field = fields.find(e => e.type !== 'hidden' && e.type !== 'submit');
              if (!field) return 'no-input';
              const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value')?.set;
              if (setter && field.tagName === 'INPUT') setter.call(field, '\(escaped)');
              else field.value = '\(escaped)';
              field.dispatchEvent(new Event('input', { bubbles: true }));
              field.dispatchEvent(new Event('change', { bubbles: true }));
              return 'filled';
            })();
            """
            webView.evaluateJavaScript(script) { result, _ in
                if let value = result as? String, value == "filled" {
                    self.parent.status = "Link inserted. Tap the website's Download button."
                } else {
                    self.parent.status = "Paste your TikTok link into the website's link field."
                }
            }
        }



        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if #available(iOS 14.5, *), navigationAction.shouldPerformDownload {
                decisionHandler(.download)
            } else {
                decisionHandler(.allow)
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if #available(iOS 14.5, *), !navigationResponse.canShowMIMEType {
                decisionHandler(.download)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}


@available(iOS 14.5, *)
extension DownloaderWebView.Coordinator: WKDownloadDelegate {
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction,
                 didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse,
                 didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = documents.appendingPathComponent("Downloads", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let filename = suggestedFilename.isEmpty
                ? "TikTok-download-\(Int(Date().timeIntervalSince1970))"
                : suggestedFilename
            completionHandler(folder.appendingPathComponent(filename))
            DispatchQueue.main.async {
                self.parent.status = "Saving to Files → On My iPhone → TikTok Video Downloader → Downloads."
            }
        } catch {
            completionHandler(nil)
            DispatchQueue.main.async { self.parent.status = "Could not create the Downloads folder." }
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        DispatchQueue.main.async { self.parent.status = "Download finished." }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        DispatchQueue.main.async { self.parent.status = "Download failed: \(error.localizedDescription)" }
    }
}
