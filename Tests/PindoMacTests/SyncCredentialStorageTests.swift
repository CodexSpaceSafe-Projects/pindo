import Foundation
import XCTest
import PindoCore
@testable import Pindo

final class SyncCredentialStorageTests: XCTestCase {
    @MainActor func testMigrationPreservesPausedConnectionInLocalConfiguration() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try AppModel(directory: directory)
        let controller = model.cloudSync
        let config = directory.appendingPathComponent("cloud-sync.json")
        let connection = SyncV3Connection(
            endpoint: "https://example.com",
            serviceID: UUID().uuidString.lowercased(),
            vaultID: UUID().uuidString.lowercased(),
            epoch: UUID().uuidString.lowercased(),
            deviceID: UUID().uuidString.lowercased(),
            token: "test-token",
            recoveryKey: String(repeating: "01", count: 32)
        )
        struct PausedJournal: Encodable {
            let version = 3
            let enabled = false
            let archived: [String: SyncV3Connection] = [:]
            let active: SyncV3Connection
        }
        let data = try DocumentCodec.encode(PausedJournal(active: connection))

        controller.start()
        XCTAssertTrue(controller.canMigrateKeychainConnection)
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path))
        controller.migrateKeychainConnection { data }
        XCTAssertNil(controller.errorMessage)
        XCTAssertFalse(controller.canMigrateKeychainConnection)
        XCTAssertEqual(try Data(contentsOf: config), data)
        let attributes = try FileManager.default.attributesOfItem(atPath: config.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        let restartedModel = try AppModel(directory: directory)
        let restarted = restartedModel.cloudSync
        restarted.start()
        XCTAssertEqual(restarted.currentDeviceID, connection.deviceID)
        XCTAssertEqual(restarted.endpoint, connection.endpoint)
        XCTAssertFalse(restarted.isConfigured)
        XCTAssertFalse(restarted.canMigrateKeychainConnection)
        restarted.migrateKeychainConnection {
            XCTFail("A saved configuration must take precedence over Keychain")
            return nil
        }
    }

    @MainActor func testUnsuccessfulMigrationCanBeRetriedWithoutCreatingLocalConfiguration() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try AppModel(directory: directory)
        let controller = model.cloudSync
        let storage = V3FileStorage(directory: directory)

        controller.start()
        controller.migrateKeychainConnection { nil }
        XCTAssertNotNil(controller.errorMessage)
        XCTAssertTrue(controller.canMigrateKeychainConnection)
        XCTAssertNil(try storage.load())

        controller.migrateKeychainConnection { Data("{}".utf8) }
        XCTAssertNotNil(controller.errorMessage)
        XCTAssertTrue(controller.canMigrateKeychainConnection)
        XCTAssertNil(try storage.load())

        let data = Data(#"{"version":3,"enabled":false,"archived":{}}"#.utf8)
        controller.migrateKeychainConnection { data }
        XCTAssertNil(controller.errorMessage)
        XCTAssertFalse(controller.canMigrateKeychainConnection)
        XCTAssertEqual(try storage.load(), data)
    }
}
