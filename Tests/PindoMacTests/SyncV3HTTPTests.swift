import Foundation
import XCTest
import PindoCore
@testable import Pindo

final class SyncV3HTTPTests: XCTestCase {
    let service="00000000-0000-4000-8000-000000000001"
    let vault="00000000-0000-4000-8000-000000000002"
    let epoch="00000000-0000-4000-8000-000000000003"
    let device="00000000-0000-4000-8000-000000000004"
    let taskID=UUID(uuidString:"00000000-0000-4000-8000-000000000020")!
    let key=String(repeating:"01",count:32)
    func token(_ byte:UInt8)->String { Data(repeating:byte,count:32).base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"") }
    @MainActor func testRealHTTPEncryptedSyncAndAndroidInteroperability() async throws {
        guard let endpoint=ProcessInfo.processInfo.environment["PINDO_SYNC_TEST_ENDPOINT"] else {throw XCTSkip("Loopback Worker test server is not running")}
        let http=try SyncV3HTTP(endpoint:endpoint,allowLoopbackHTTP:true), cipher=try SyncEncryption(recoveryKey:key)
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:dir)}
        let repo=try PindoRepository(directory:dir), store=repo.sqlite
        let c=SyncV3Connection(endpoint:endpoint,serviceID:service,vaultID:vault,epoch:epoch,deviceID:device,token:token(7),recoveryKey:key)
        let engine=SyncV3Engine(store:store,transport:LostPushACK(base:http),cipher:cipher)
        if ProcessInfo.processInfo.environment["PINDO_INTEROP_PHASE"] == "verify" {
            try store.bind(c.binding,importingLocal:false)
            for _ in 0..<10 {if try await !engine.synchronize(c).hasMore {break}}
            try repo.reloadCurrentDocument()
            XCTAssertTrue(repo.document.tasks.contains{$0.title=="Android → Swift"})
            XCTAssertTrue(repo.document.tasks.contains{$0.title=="Swift → Android" && $0.note.utf8.count==210_000})
            let data = try await http.request(method:"GET",path:"/v3/vaults/\(vault)/devices",body:nil,token:c.token)
            let listed = try DocumentCodec.decode(DeviceNamesResponse.self,from:data).devices
            XCTAssertEqual(listed.first{$0.id==device}?.name,"Swift 测试电脑")
            XCTAssertEqual(listed.first{$0.id=="00000000-0000-4000-8000-000000000006"}?.name,"我的安卓测试手机")
            return
        }
        let probeID="00000000-0000-4000-8000-000000000010"
        let probe=try cipher.sealV3(Data("PindoSync/v3/key-check".utf8),context:.init(identity:try .init(serviceID:service,vaultID:vault),epoch:epoch,kind:.checkpoint,objectID:probeID))
        let bootstrap:JSONValue = .object(["version":.number(3),"vaultID":.string(vault),"epoch":.string(epoch),"deviceID":.string(device),"deviceToken":.string(token(7)),"deviceName":.string("Swift 测试电脑"),"keyCheck":.object(["id":.string(probeID),"epoch":.string(epoch),"ciphertext":.string(probe.base64EncodedString())])])
        _ = try await http.request(method:"POST",path:"/v3/bootstrap",body:DocumentCodec.encode(bootstrap),token:"integration-bootstrap")
        try repo.update{$0.tasks=[TodoItem(id:taskID,title:"Swift → Android",note:String(repeating:"长",count:70_000))]}
        try store.bind(c.binding,importingLocal:true)
        for _ in 0..<10 {if try await !engine.synchronize(c).hasMore {break}}
        XCTAssertTrue(try store.queue(c.binding).isEmpty)
        XCTAssertGreaterThan(try store.cursors(c.binding).applied,0)
        let pair:JSONValue = .object(["id":.string("00000000-0000-4000-8000-000000000011"),"code":.string(token(9)),"epoch":.string(epoch)])
        _ = try await http.request(method:"POST",path:"/v3/vaults/\(vault)/pairings",body:DocumentCodec.encode(pair),token:c.token)
        // A second independent SQLite installation reads the encrypted chunks.
        let other=try PindoRepository(directory:dir.appendingPathComponent("other")), otherStore=other.sqlite
        let c2=SyncV3Connection(endpoint:endpoint,serviceID:service,vaultID:vault,epoch:epoch,deviceID:"00000000-0000-4000-8000-000000000005",token:token(8),recoveryKey:key)
        let consume:JSONValue = .object(["epoch":.string(epoch),"deviceID":.string(c2.deviceID),"deviceToken":.string(c2.token),"deviceName":.string("另一台 Mac"),"code":.string(token(9))])
        _ = try await http.request(method:"POST",path:"/v3/vaults/\(vault)/pairings/00000000-0000-4000-8000-000000000011/consume",body:DocumentCodec.encode(consume),token:nil)
        let devicesData=try await http.request(method:"GET",path:"/v3/vaults/\(vault)/devices",body:nil,token:c2.token)
        let namedDevices=try DocumentCodec.decode(DeviceNamesResponse.self,from:devicesData).devices
        XCTAssertEqual(namedDevices.first{$0.id==device}?.name,"Swift 测试电脑")
        XCTAssertEqual(namedDevices.first{$0.id==c2.deviceID}?.name,"另一台 Mac")
        try otherStore.bind(c2.binding,importingLocal:false)
        let e2=SyncV3Engine(store:otherStore,transport:http,cipher:cipher)
        _ = try await e2.synchronize(c2);try other.reloadCurrentDocument()
        XCTAssertEqual(other.document.tasks.first?.note,repo.document.tasks.first?.note)
        try repo.reloadCurrentDocument();try repo.update{$0.tasks[0].title="Swift → Android"}
        // Two offline edits to the same note must remain concurrent versions.
        try repo.update{$0.tasks[0].note="Swift offline"}
        try other.update{$0.tasks[0].note="Other offline"}
        _ = try await engine.synchronize(c);_ = try await e2.synchronize(c2);_ = try await engine.synchronize(c)
        let raw=try store.state(c.binding,layer:"confirmed")
        XCTAssertEqual(raw.records["task:\(taskID.uuidString.lowercased())"]?.notes.count,2)
        // Resolve intentionally before handing the common encrypted fixture to Kotlin.
        try repo.reloadCurrentDocument();try repo.update{$0.tasks[0].note=String(repeating:"长",count:70_000)}
        _ = try await engine.synchronize(c)
        // The actual settings controller commits SQL before credential promotion.
        // Losing that last credential write must be recoverable on next startup.
        let model=try AppModel(directory:dir.appendingPathComponent("controller"))
        let pendingSecrets=FailPromotionSecrets()
        let pairID=UUID().uuidString.lowercased(), pairCode=token(15)
        let controllerPair:JSONValue = .object(["id":.string(pairID),"code":.string(pairCode),"epoch":.string(epoch)])
        _ = try await http.request(method:"POST",path:"/v3/vaults/\(vault)/pairings",body:DocumentCodec.encode(controllerPair),token:c.token)
        let invitation=V3Invitation(endpoint:endpoint,serviceID:service,vaultID:vault,epoch:epoch,pairingID:pairID,code:pairCode,recoveryKey:key)
        let controller=CloudSyncController(model:model,secrets:pendingSecrets,transport:{try SyncV3HTTP(endpoint:$0,allowLoopbackHTTP:true)})
        controller.join(invitation:String(decoding:try DocumentCodec.encode(invitation),as:UTF8.self))
        for _ in 0..<500 {if !controller.isSyncing {break};try await Task.sleep(nanoseconds:10_000_000)}
        XCTAssertNotNil(try model.repository.sqlite.binding)
        XCTAssertNotNil(controller.errorMessage)
        let recovered=CloudSyncController(model:model,secrets:pendingSecrets,transport:{try SyncV3HTTP(endpoint:$0,allowLoopbackHTTP:true)})
        recovered.start()
        XCTAssertTrue(recovered.isConfigured)
        XCTAssertFalse(recovered.hasPendingConnection)
        recovered.disconnect()
        let androidPair:JSONValue = .object(["id":.string("00000000-0000-4000-8000-000000000012"),"code":.string(token(10)),"epoch":.string(epoch)])
        _ = try await http.request(method:"POST",path:"/v3/vaults/\(vault)/pairings",body:DocumentCodec.encode(androidPair),token:c.token)
    }
}

private actor LostPushACK: SyncV3Transport {
    let base: any SyncV3Transport
    var lose=true
    init(base:any SyncV3Transport){self.base=base}
    func request(method:String,path:String,body:Data?,token:String?) async throws -> Data {
        let response=try await base.request(method:method,path:path,body:body,token:token)
        if path.hasSuffix("/push") && lose {lose=false;throw SyncV3Error.storageUnavailable}
        return response
    }
}

private final class FailPromotionSecrets: V3SecretStorage {
    var bytes:Data?;var saves=0
    func load() throws -> Data? {bytes}
    func save(_ data:Data)throws {saves+=1;if saves==2 {throw SyncV3Error.storageUnavailable};bytes=data}
}

private struct DeviceNamesResponse: Decodable {
    struct Device: Decodable { var id:String; var name:String }
    var devices:[Device]
}
