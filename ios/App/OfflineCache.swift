import SwiftUI

nonisolated enum OfflineCache {
    private static var directory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "offline", directoryHint: .isDirectory)
    }

    static func read(_ name: String) -> Data? {
        directory.flatMap { try? Data(contentsOf: $0.appending(path: name)) }
    }

    static func write(_ data: Data, _ name: String) {
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appending(path: name), options: .atomic)
    }

    static func remove(_ name: String) {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory.appending(path: name))
    }

    static func modified(_ name: String) -> Date? {
        guard let path = directory?.appending(path: name).path(percentEncoded: false) else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    static func clear() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
    }
}

struct OfflineNotice: View {
    let since: Date?

    var body: some View {
        Label {
            if let since {
                Text("offline.since \(Self.format(since))")
            } else {
                Text("offline.title")
            }
        } icon: {
            Image(systemName: "wifi.slash")
        }
        .foregroundStyle(Palette.inkSecondary)
    }

    private static func format(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }
}
