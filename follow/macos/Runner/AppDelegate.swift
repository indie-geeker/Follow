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
        Bundle.main.bundleIdentifier ?? "com.follow.follow",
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

    let resolvedExpectedRoot: URL
    if requestedRoot == expectedOfflineRoot {
      resolvedExpectedRoot = lexicalAppSupport.resolvingSymlinksInPath()
        .appendingPathComponent("offline", isDirectory: true)
        .standardizedFileURL
    } else if requestedRoot == expectedMusicRoot {
      resolvedExpectedRoot = lexicalDocs.resolvingSymlinksInPath()
        .appendingPathComponent("music", isDirectory: true)
        .standardizedFileURL
    } else {
      throw OfflineStorageBackupError.invalidOfflineRoot
    }
    try fileManager.createDirectory(
      at: requestedRoot,
      withIntermediateDirectories: true
    )

    guard requestedRoot.resolvingSymlinksInPath() == resolvedExpectedRoot else {
      throw OfflineStorageBackupError.invalidOfflineRoot
    }

    var mutableRoot = requestedRoot
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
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
      name: "com.follow.follow/offline_storage",
      binaryMessenger: registrar.messenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "excludeFromBackup" else {
        result(FlutterMethodNotImplemented)
        return
      }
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
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
