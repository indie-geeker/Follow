import Flutter
import UIKit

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
    let appSupport = try applicationSupportDirectory ?? fileManager.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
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
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "OfflineStorageBackupExcluder"
    ) else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "com.indiegeeker.follow/offline_storage",
      binaryMessenger: registrar.messenger()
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
}
