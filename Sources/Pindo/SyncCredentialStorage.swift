import Foundation
import PindoCore

protocol V3SecretStorage {
    func load() throws -> Data?
    func save(_ data: Data) throws
}

struct V3FileStorage: V3SecretStorage {
    let url: URL
    private let storage = FileStorage()

    init(directory: URL) {
        url = directory.appendingPathComponent("cloud-sync.json")
    }

    func load() throws -> Data? { try storage.read(url) }
    func save(_ data: Data) throws { try storage.write(data, to: url) }
}
