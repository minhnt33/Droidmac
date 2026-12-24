import AppKit
import SwiftUI

/// One crash artifact in the logs directory: a HotSpot `hs_err_pid<N>.log`
/// or an `ANR_<yyyyMMdd-HHmmss>_pid<N>.txt` written by AnrWatchdog.
struct CrashReport: Identifiable, Equatable {
    enum Kind: String { case crash, anr }

    let url: URL
    let kind: Kind
    let date: Date
    let size: Int64

    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var badge: String { kind == .crash ? "hs_err" : "ANR" }
    /// What Reveal selects in Finder: the file itself, never its folder.
    var revealURLs: [URL] { [url] }
}

enum CrashReportScanner {
    /// Classifies a file name. Strict on purpose: the logs dir also holds run
    /// logs and install.log, which must never show up as crashes.
    static func kind(forFileName n: String) -> CrashReport.Kind? {
        if n.hasPrefix("hs_err_pid"), n.hasSuffix(".log"),
           isDigits(n.dropFirst("hs_err_pid".count).dropLast(".log".count)) {
            return .crash
        }
        if n.hasPrefix("ANR_"), n.hasSuffix(".txt") { return .anr }
        return nil
    }

    private static func isDigits(_ s: Substring) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Lists reports from every directory (duplicates by resolved path
    /// collapsed), newest first. Unreadable or missing directories are skipped.
    static func scan(dirs: [URL]) -> [CrashReport] {
        let fm = FileManager.default
        var seen = Set<String>()
        var out: [CrashReport] = []
        for dir in dirs {
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for n in names {
                guard let kind = kind(forFileName: n) else { continue }
                let url = dir.appendingPathComponent(n)
                guard seen.insert(url.resolvingSymlinksInPath().path).inserted else { continue }
                let attrs = try? fm.attributesOfItem(atPath: url.path)
                guard (attrs?[.type] as? FileAttributeType) == .typeRegular else { continue }
                out.append(CrashReport(
                    url: url, kind: kind,
                    date: (attrs?[.modificationDate] as? Date) ?? .distantPast,
                    size: (attrs?[.size] as? NSNumber)?.int64Value ?? 0))
            }
        }
        return out.sorted {
            $0.date != $1.date ? $0.date > $1.date : $0.name < $1.name
        }
    }

    /// The directories to look in: the resolved logs dir, plus the macOS
    /// fallback the runtime's -XX:ErrorFile uses when it finds no repo `logs/`.
    static func defaultDirs() -> [URL] {
        let fallback = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs").appendingPathComponent("macapk")
        return [MacApkLogDir.url(), fallback]
    }

    static func reveal(_ report: CrashReport,
                       using open: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }) {
        open(report.revealURLs)
    }
}

struct CrashReportView: View {
    enum Filter: String, CaseIterable { case all = "All", crash = "Crash", anr = "ANR" }

    var onClose: () -> Void
    @State private var reports: [CrashReport] = []
    @State private var filter: Filter = .all
    @State private var selection: CrashReport.ID?

    private var shown: [CrashReport] {
        switch filter {
        case .all: return reports
        case .crash: return reports.filter { $0.kind == .crash }
        case .anr: return reports.filter { $0.kind == .anr }
        }
    }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Crash Reports").font(.headline)
                Spacer()
                Button("Reveal in Finder") {
                    if let r = shown.first(where: { $0.id == selection }) {
                        CrashReportScanner.reveal(r)
                    }
                }
                .disabled(selection == nil || !shown.contains { $0.id == selection })
                Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh")
                Button("Done", action: onClose).keyboardShortcut(.defaultAction)
            }
            .padding(12)
            Divider()
            if shown.isEmpty {
                Text("No crash reports. hs_err and ANR dumps appear here.")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(shown, selection: $selection) { r in
                    HStack {
                        Text(r.badge)
                            .font(.caption.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background((r.kind == .crash ? Color.purple : Color.orange).opacity(0.25))
                            .clipShape(Capsule())
                            .frame(width: 64, alignment: .leading)
                        Text(r.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Self.dateFormat.string(from: r.date)).foregroundColor(.secondary)
                        Text(ByteCountFormatter.string(fromByteCount: r.size, countStyle: .file))
                            .foregroundColor(.secondary)
                            .frame(width: 70, alignment: .trailing)
                    }
                    .contextMenu { Button("Reveal in Finder") { CrashReportScanner.reveal(r) } }
                }
            }
            Divider()
            HStack {
                Text("\(shown.count) report\(shown.count == 1 ? "" : "s")")
                    .foregroundColor(.secondary)
                Spacer()
                Picker("", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
            }
            .padding(10)
        }
        .frame(minWidth: 620, minHeight: 360)
        .onAppear { refresh() }
    }

    private func refresh() {
        reports = CrashReportScanner.scan(dirs: CrashReportScanner.defaultDirs())
    }
}
