import Cocoa
import FlutterMacOS
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {

  func testOfflineRootIsExcludedFromBackup() throws {
    let applicationSupport = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: applicationSupport) }
    let offlineRoot = applicationSupport.appendingPathComponent("offline", isDirectory: true)

    XCTAssertTrue(
      try OfflineStorageBackupExcluder.excludeFromBackup(
        path: offlineRoot.path,
        applicationSupportDirectory: applicationSupport
      )
    )
    let values = try offlineRoot.resourceValues(forKeys: [.isExcludedFromBackupKey])
    XCTAssertEqual(values.isExcludedFromBackup, true)
  }

  func testPathOutsideApplicationSupportIsRejected() throws {
    let applicationSupport = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let outside = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer {
      try? FileManager.default.removeItem(at: applicationSupport)
      try? FileManager.default.removeItem(at: outside)
    }

    XCTAssertThrowsError(
      try OfflineStorageBackupExcluder.excludeFromBackup(
        path: outside.path,
        applicationSupportDirectory: applicationSupport
      )
    )
  }

}
