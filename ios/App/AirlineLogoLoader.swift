import UIKit

enum AirlineLogoLoader {
    private static let side: CGFloat = 120

    static func loadMissing(_ codes: Set<String>) async -> Bool {
        var loaded = false
        for code in codes {
            if await load(code) { loaded = true }
        }
        return loaded
    }

    private static func load(_ code: String) async -> Bool {
        guard code.count == 2,
              let destination = AirlineLogos.fileURL(for: code),
              !FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)),
              let source = URL(string: "https://pics.avs.io/al_square/120/120/\(code).png"),
              let result = try? await URLSession.shared.data(from: source),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let image = UIImage(data: result.0)
        else { return false }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: destination, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
