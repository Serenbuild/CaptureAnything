import AppKit
import CryptoKit

struct Release {
    let version: String
    let notes: String
    let asset: URL
    let sha256: String?
    let page: URL
}

enum UpdateError: LocalizedError {
    case unavailable, digest, package, location
    var errorDescription: String? {
        switch self {
        case .unavailable: return L("读取不到发布信息。发布页未公开，或还没有发布过版本。", "Couldn't read the release information. The releases page is private or empty.")
        case .digest: return L("下载的安装包校验不通过，已丢弃。", "The download failed verification and was discarded.")
        case .package: return L("安装包内容不符合预期，没有替换现有版本。", "The installer contents were unexpected, so nothing was replaced.")
        case .location: return L("当前位置无法自动替换。请先把应用放进「应用程序」，或手动下载安装。", "The app can't be replaced here. Move it to Applications, or download it yourself.")
        }
    }
}

/// 应用里唯一的联网功能：读 GitHub 的发布信息，下载新版安装包。请求里不带任何使用数据。
enum Updater {
    static let feed = URL(string: "https://api.github.com/repos/Serenbuild/CaptureAnything/releases/latest")!
    static let identifier = "com.serenbuild.CaptureAnything"
    static let availableNotice = Notification.Name("com.serenbuild.CaptureAnything.update")
    /// 每个发布版本带两个安装包，按文件名后缀区分芯片。
#if arch(arm64)
    static let suffix = "-apple-silicon.dmg"
    static let architecture = NSBundleExecutableArchitectureARM64
#else
    static let suffix = "-intel.dmg"
    static let architecture = NSBundleExecutableArchitectureX86_64
#endif

    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
    static var automatic: Bool {
        get { UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoUpdate") }
    }

    static func newer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

    static func parse(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)),
              let assets = json["assets"] as? [[String: Any]],
              let dmg = assets.first(where: { ($0["name"] as? String)?.hasSuffix(suffix) == true }),
              let url = (dmg["browser_download_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        let digest = (dmg["digest"] as? String).flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)) : nil }
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag,
                       notes: json["body"] as? String ?? "", asset: url, sha256: digest, page: page)
    }

    private static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral   // 不留缓存和 cookie
        config.timeoutIntervalForRequest = 15
        config.httpAdditionalHeaders = ["User-Agent": "CaptureAnything", "Accept": "application/vnd.github+json"]
        return URLSession(configuration: config)
    }

    /// 有更新返回版本信息，已是最新返回 nil。
    static func check(from url: URL = feed, installed: String = current) async throws -> Release? {
        let session = session()
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw UpdateError.unavailable }
        guard let release = parse(data) else { throw UpdateError.unavailable }
        return newer(release.version, than: installed) ? release : nil
    }

    /// 下载并按 GitHub 给出的 SHA-256 校验；没有校验值就拒绝自动安装。
    static func download(_ release: Release) async throws -> URL {
        guard let expected = release.sha256 else { throw UpdateError.digest }
        let session = session()
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: release.asset)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw UpdateError.unavailable }
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actual == expected.lowercased() else { throw UpdateError.digest }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureAnything-\(UUID().uuidString).dmg")
        try data.write(to: file)
        return file
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.package }
    }

    static func replaceable(_ target: URL) -> Bool {
        target.pathExtension == "app" && !target.path.hasPrefix("/Volumes/") &&
        !target.path.contains("/AppTranslocation/") &&
        FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path)
    }

    static func trash(_ url: URL) throws -> URL? {
        var trashed: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
        return trashed as URL?
    }

    /// 核对安装包里的应用后替换 target，旧版本默认进废纸篓。
    static func install(_ dmg: URL, over target: URL, version: String, installed: String = current,
                        retire: (URL) throws -> URL? = Updater.trash) throws {
        guard replaceable(target) else { throw UpdateError.location }
        let files = FileManager.default
        let mount = files.temporaryDirectory.appendingPathComponent("capture-mount-\(UUID().uuidString)")
        try files.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: mount) }
        try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen",
                                     "-mountpoint", mount.path])
        defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }

        let app = mount.appendingPathComponent("CaptureAnything.app")
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == identifier,
              info?["CFBundleShortVersionString"] as? String == version,
              newer(version, than: installed) else { throw UpdateError.package }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        guard Bundle(url: app)?.executableArchitectures?.contains(NSNumber(value: architecture)) == true
        else { throw UpdateError.package }

        let staging = target.deletingLastPathComponent()
            .appendingPathComponent(".CaptureAnything-update-\(UUID().uuidString).app")
        defer { try? files.removeItem(at: staging) }
        try run("/usr/bin/ditto", [app.path, staging.path])
        let old = try retire(target)
        do { try files.moveItem(at: staging, to: target) }
        catch {
            if let old { try? files.moveItem(at: old, to: target) }
            throw error
        }
    }

    /// 等本进程退出后重新打开应用。
    static func relaunch(_ target: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1.5; /usr/bin/open \"$0\"", target.path]
        try? process.run()
    }
}
