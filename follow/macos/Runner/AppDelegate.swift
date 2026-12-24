import Cocoa
import FlutterMacOS

enum OfflineStorageBackupError: Error {
  case invalidOfflineRoot
  case verificationFailed
}

enum OfflineStorageBackupExcluder {
  static func excludeFromBackup(
    path: String,
    applicationSupportDirectory: URL? = nil,
    documentDirectory: URL? = nil,
    fileManager: FileManager = .default
  ) throws -> Bool {
    let baseAppSupport = try fileManager.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    )
    let appSupport = applicationSupportDirectory ?? baseAppSupport
      .appendingPathComponent(
        Bundle.main.bundleIdentifier ?? "com.indiegeeker.follow",
        isDirectory: true
      )
    let docsDir = try documentDirectory ?? fileManager.url(
      for: .documentDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    )
    let lexicalAppSupport = appSupport.standardizedFileURL
    let lexicalDocs = docsDir.standardizedFileURL
    let expectedOfflineRoot = lexicalAppSupport
      .appendingPathComponent("offline", isDirectory: true)
      .standardizedFileURL
    let expectedMusicRoot = lexicalDocs
      .appendingPathComponent("music", isDirectory: true)
      .standardizedFileURL
    let requestedRoot = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL

    let resolvedExpectedOfflineRoot = lexicalAppSupport.resolvingSymlinksInPath()
      .appendingPathComponent("offline", isDirectory: true)
      .standardizedFileURL
    let resolvedExpectedMusicRoot = lexicalDocs.resolvingSymlinksInPath()
      .appendingPathComponent("music", isDirectory: true)
      .standardizedFileURL

    let isExactOfflineRoot = requestedRoot == expectedOfflineRoot
    let isExactMusicRoot = requestedRoot == expectedMusicRoot
    let isNestedMusicRoot = requestedRoot.path.hasPrefix(expectedMusicRoot.path + "/")
    guard isExactOfflineRoot || isExactMusicRoot || isNestedMusicRoot else {
      throw OfflineStorageBackupError.invalidOfflineRoot
    }

    try fileManager.createDirectory(
      at: requestedRoot,
      withIntermediateDirectories: true
    )

    let resolvedRequested = requestedRoot.resolvingSymlinksInPath().standardizedFileURL
    let validResolved: Bool
    if isExactOfflineRoot {
      validResolved = resolvedRequested == resolvedExpectedOfflineRoot
    } else if isExactMusicRoot {
      validResolved = resolvedRequested == resolvedExpectedMusicRoot
    } else {
      validResolved = resolvedRequested.path.hasPrefix(resolvedExpectedMusicRoot.path + "/")
    }
    guard validResolved else {
      throw OfflineStorageBackupError.invalidOfflineRoot
    }

    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    if isNestedMusicRoot {
      var musicBaseRoot = expectedMusicRoot
      try musicBaseRoot.setResourceValues(values)
    }
    var mutableRoot = requestedRoot
    try mutableRoot.setResourceValues(values)
    let verified = try mutableRoot.resourceValues(
      forKeys: [.isExcludedFromBackupKey]
    ).isExcludedFromBackup == true
    guard verified else {
      throw OfflineStorageBackupError.verificationFailed
    }
    return true
  }
}

@main
class AppDelegate: FlutterAppDelegate {
  private var activeSecurityScopedURL: URL?

  private func stopActiveSecurityScopedAccess() {
    if let url = activeSecurityScopedURL {
      url.stopAccessingSecurityScopedResource()
      activeSecurityScopedURL = nil
    }
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    guard
      let flutterViewController = mainFlutterWindow?.contentViewController
        as? FlutterViewController
    else {
      return
    }
    let registrar = flutterViewController.registrar(
      forPlugin: "OfflineStorageBackupExcluder"
    )
    let channel = FlutterMethodChannel(
      name: "com.indiegeeker.follow/offline_storage",
      binaryMessenger: registrar.messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "excludeFromBackup":
        guard
          let arguments = call.arguments as? [String: Any],
          arguments.count == 1,
          let path = arguments["path"] as? String
        else {
          result(FlutterError(
            code: "invalid_offline_root",
            message: "A single offline root path is required.",
            details: nil
          ))
          return
        }
        do {
          result(try OfflineStorageBackupExcluder.excludeFromBackup(path: path))
        } catch OfflineStorageBackupError.invalidOfflineRoot {
          result(FlutterError(
            code: "invalid_offline_root",
            message: "The path is not the app-owned offline root.",
            details: nil
          ))
        } catch {
          result(FlutterError(
            code: "backup_exclusion_failed",
            message: "The offline root could not be excluded from backup.",
            details: nil
          ))
        }

      case "createDirectoryBookmark":
        guard
          let arguments = call.arguments as? [String: Any],
          let path = arguments["path"] as? String,
          !path.isEmpty
        else {
          result(FlutterError(
            code: "invalid_bookmark_path",
            message: "A directory path is required.",
            details: nil
          ))
          return
        }
        let targetURL = URL(fileURLWithPath: path, isDirectory: true)
        do {
          let bookmark = try targetURL.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
          )
          result(bookmark.base64EncodedString())
        } catch {
          result(FlutterError(
            code: "bookmark_creation_failed",
            message: "Failed to create security-scoped bookmark.",
            details: nil
          ))
        }

      case "resolveDirectoryBookmark":
        guard
          let arguments = call.arguments as? [String: Any],
          let encoded = arguments["bookmark"] as? String,
          let data = Data(base64Encoded: encoded)
        else {
          result(FlutterError(
            code: "invalid_bookmark",
            message: "A valid base64 bookmark is required.",
            details: nil
          ))
          return
        }
        do {
          var isStale = false
          let resolvedURL = try URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
          )
          self?.stopActiveSecurityScopedAccess()
          guard resolvedURL.startAccessingSecurityScopedResource() else {
            result(FlutterError(
              code: "bookmark_access_denied",
              message: "Could not start accessing security-scoped folder.",
              details: nil
            ))
            return
          }
          self?.activeSecurityScopedURL = resolvedURL
          var refreshedBookmark: String? = nil
          if isStale,
             let renewed = try? resolvedURL.bookmarkData(
               options: [.withSecurityScope],
               includingResourceValuesForKeys: nil,
               relativeTo: nil
             ) {
            refreshedBookmark = renewed.base64EncodedString()
          }
          var payload: [String: Any] = ["path": resolvedURL.path]
          if let refreshedBookmark = refreshedBookmark {
            payload["bookmark"] = refreshedBookmark
          }
          result(payload)
        } catch {
          result(FlutterError(
            code: "bookmark_resolution_failed",
            message: "Failed to resolve security-scoped bookmark.",
            details: nil
          ))
        }

      case "releaseDirectoryBookmark":
        self?.stopActiveSecurityScopedAccess()
        result(true)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  override func applicationWillTerminate(_ notification: Notification) {
    stopActiveSecurityScopedAccess()
    super.applicationWillTerminate(notification)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
