import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let providers = (extensionContext?.inputItems as? [NSExtensionItem])?.flatMap { $0.attachments ?? [] } ?? []
        findLink(in: providers)
    }

    private func findLink(in providers: [NSItemProvider]) {
        guard let provider = providers.first else { return show(saved: false) }
        let rest = Array(providers.dropFirst())
        let type = [UTType.url, UTType.plainText].first { provider.hasItemConformingToTypeIdentifier($0.identifier) }
        guard let type else { return findLink(in: rest) }
        Self.loadText(from: provider, type: type.identifier) { text in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let link = text.flatMap(Self.firstURL(in:)), link.scheme?.hasPrefix("http") == true else { return self.findLink(in: rest) }
                UserDefaults(suiteName: SharedStayLink.appGroup)?.set(link.absoluteString, forKey: SharedStayLink.key)
                self.show(saved: true)
            }
        }
    }

    private nonisolated static func loadText(from provider: NSItemProvider, type: String, completion: @escaping @Sendable (String?) -> Void) {
        provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
            completion((item as? URL)?.absoluteString ?? (item as? String))
        }
    }

    private nonisolated static func firstURL(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        return detector?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.url
    }

    private func show(saved: Bool) {
        let host = UIHostingController(rootView: ShareConfirmation(saved: saved) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

private struct ShareConfirmation: View {
    let saved: Bool
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: saved ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 44))
                .foregroundStyle(saved ? .green : .orange)
            Text(saved ? "share.saved.title" : "share.failed.title").font(.title3.weight(.semibold))
            Text(saved ? "share.saved.message" : "share.failed.message")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("action.done", action: onDone)
                .buttonStyle(.borderedProminent)
                .padding(.top, 6)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}
