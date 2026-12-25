// SPDX-License-Identifier: AGPL-3.0
import AppKit

@MainActor func transferFixture() {
    // All fixtures are synthetic and local; no server or input connection.
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("TailRemoteTransferFixture-" + UUID().uuidString)
    do {
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:folder) }
        let source = folder.appendingPathComponent("Example folder")
        try fm.createDirectory(at:source,withIntermediateDirectories:false)
        let empty = source.appendingPathComponent("Empty")
        try fm.createDirectory(at:empty,withIntermediateDirectories:false)
        let data = Data("Synthetic upload fixture\n".utf8)
        let file = source.appendingPathComponent("Test ü.txt")
        try data.write(to:file)
        try Data("excluded".utf8).write(to:source.appendingPathComponent(".hidden"))
        try fm.createSymbolicLink(at:source.appendingPathComponent("external-link"),withDestinationURL:folder)
        let plan = try TransferPlan.build([source])
        print("Fixture: manifest built")
        precondition(plan.fileCount == 1 && plan.folderCount == 2 && plan.skipped == 2 && plan.bytes == Int64(data.count))
        precondition(plan.group?.hasPrefix("TailRemote-") == true)
        precondition(plan.entries.contains { $0.parts.suffix(2) == ["Example folder","Empty"] && $0.directory })
        let entry = plan.entries.first { !$0.directory }!
        precondition(entry.parts.suffix(2) == ["Example folder","Test ü.txt"])
        let snap = try snapshot(entry,to:folder)
        print("Fixture: file snapshotted")
        precondition(try! Data(contentsOf:snap) == data)
        try Data("changed".utf8).write(to:file)
        precondition((try? snapshot(entry,to:folder)) == nil)
        for bad in ["../secret","a/b","a\\b","%2f","foo\nbar","abc\u{202E}"," AUX","LPT1.txt","file.",".",".."] {
            precondition(!TransferPlan.safeName(bad))
        }
        print("Fixture: names validated")
        let device = Device(origin:"test.example.ts.net")
        let req = try TransferClient.request(device:device,entry:entry,destination:.downloads,grouped:true)
        precondition(req.url?.absoluteString == "https://test.example.ts.net:7443/api/files/upload")
        precondition(req.httpMethod == "POST")
        precondition(req.value(forHTTPHeaderField:"Origin") == "https://test.example.ts.net:7443")
        precondition(req.value(forHTTPHeaderField:"X-Filename")?.removingPercentEncoding == entry.name)
        precondition(req.value(forHTTPHeaderField:"X-Filename")?.contains("%20") == true)
        precondition(req.value(forHTTPHeaderField:"X-Relative-Path")?.removingPercentEncoding == entry.relativePath)
        precondition(req.value(forHTTPHeaderField:"X-Destination") == "downloads")
        precondition(req.value(forHTTPHeaderField:"X-Destination-Path") == nil)
        let directory = plan.entries.first!
        let dirReq = try TransferClient.request(device:device,entry:directory,destination:.desktop,grouped:true)
        precondition(dirReq.value(forHTTPHeaderField:"X-Entry-Type") == "directory" && dirReq.value(forHTTPHeaderField:"Content-Length") == "0")
        precondition(dirReq.value(forHTTPHeaderField:"X-Destination") == "desktop")
        print("Fixture: upload headers validated")
        let receipt = try JSONSerialization.data(withJSONObject:["name":entry.name,"destination":"downloads","size":entry.bytes])
        let ok = HTTPURLResponse(url:req.url!,statusCode:200,httpVersion:"HTTP/1.1",headerFields:nil)!
        let fail = HTTPURLResponse(url:req.url!,statusCode:403,httpVersion:"HTTP/1.1",headerFields:nil)!
        precondition((try? TransferClient.receipt(receipt,ok,entry:entry,destination:.downloads)) == entry.name)
        precondition((try? TransferClient.receipt(receipt,fail,entry:entry,destination:.downloads)) == nil)
        precondition((try? TransferClient.receipt(receipt,ok,entry:entry,destination:.desktop)) == nil)
        precondition((try? TransferClient.receipt(Data("{}".utf8),ok,entry:entry,destination:.downloads)) == nil)
        print("Fixture: host receipts validated")
        let standalone = try TransferPlan.build([file])
        precondition(standalone.group == nil && standalone.entries.count == 1)
        let one = try TransferClient.request(device:device,entry:standalone.entries[0],destination:.desktop,grouped:false)
        precondition(one.value(forHTTPHeaderField:"X-Relative-Path") == nil)
        print("PASS file transfer synthetic manifest, nested and empty folders, hidden/symlink exclusion, private snapshots, changed-file rejection, name restrictions, exact TailRemote upload headers, receipt validation")
    } catch { preconditionFailure("Transfer fixture failed: " + error.localizedDescription) }
}

// Exercise URLSession upload through a registered, memory-only HTTP fixture.
// Every URL is intercepted. No local or remote network listener is needed.
private final class FakeUploadProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        let req = request
        guard req.url?.host == "fixture.example.ts.net", req.url?.path == "/api/files/upload",
              req.httpMethod == "POST", req.value(forHTTPHeaderField:"X-Destination") == "downloads",
              let filename = req.value(forHTTPHeaderField:"X-Filename")?.removingPercentEncoding,
              let count = req.value(forHTTPHeaderField:"Content-Length").flatMap(Int.init),
              let url = req.url else {
            client?.urlProtocol(self,didFailWithError:ViewerError("Unexpected synthetic request"))
            return
        }
        let status = filename == "fail.txt" ? 403 : 200
        if let body = req.httpBody {
            precondition(body.count == count)
        } else if let stream = req.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating:0,count:256), body = Data()
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer,maxLength:buffer.count)
                if read <= 0 { break }
                body.append(contentsOf:buffer.prefix(read))
            }
            if !body.isEmpty { precondition(body.count == count) }
        }
        let response = HTTPURLResponse(url:url,statusCode:status,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!
        let json = try! JSONSerialization.data(withJSONObject:["name":filename,"destination":"downloads","size":count])
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:json)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor func transferHTTPFixture() async {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("TailRemoteHTTPFixture-" + UUID().uuidString)
    do {
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:folder) }
        let file = folder.appendingPathComponent("synthetic.txt")
        let empty = folder.appendingPathComponent("empty")
        let failed = folder.appendingPathComponent("fail.txt")
        try Data("Synthetic HTTP request".utf8).write(to:file)
        try Data("Synthetic rejection".utf8).write(to:failed)
        try fm.createDirectory(at:empty,withIntermediateDirectories:false)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeUploadProtocol.self]
        let client = TransferClient(Device(origin:"fixture.example.ts.net"),configuration:config)
        defer { client.close() }
        let entry = try TransferPlan.build([file]).entries[0]
        let response = try await client.upload(entry,file:file,destination:.downloads,grouped:false) { _ in }
        precondition(response == "synthetic.txt")
        let dir = try TransferPlan.build([empty]).entries[0]
        let dirResponse = try await client.upload(dir,file:nil,destination:.downloads,grouped:true) { _ in }
        precondition(dirResponse == "empty")
        let fail = try TransferPlan.build([failed]).entries[0]
        let rejected = try? await client.upload(fail,file:failed,destination:.downloads,grouped:false) { _ in }
        precondition(rejected == nil)
        print("PASS URLSession mock transport: file upload, empty folder upload, HTTP error")
    } catch { preconditionFailure("HTTP transfer fixture failed: " + error.localizedDescription) }
}

// Explicit, opt-in live fixture against a named idle host. No video, input,
// clipboard or real files. Caller removes exactly the synthetic group afterward.
@MainActor func transferLiveFixture(_ origin:String) async {
    let fm = FileManager.default
    let scratch = fm.temporaryDirectory.appendingPathComponent("TailRemoteLiveFixture-" + UUID().uuidString)
    do {
        let device = try Device(origin:origin).normalized()
        let (status,_) = try await Host.inspect(device)
        guard !status.busy else { throw ViewerError("The live host is busy. No upload attempted.") }
        try fm.createDirectory(at:scratch,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:scratch) }
        let source = scratch.appendingPathComponent("SyntheticFixture")
        try fm.createDirectory(at:source,withIntermediateDirectories:false)
        let file = source.appendingPathComponent("Synthetic.txt")
        try Data("TailRemote transfer fixture 0.6.0\n".utf8).write(to:file)
        try fm.createDirectory(at:source.appendingPathComponent("Empty"),withIntermediateDirectories:false)
        let plan = try TransferPlan.build([source])
        print("Synthetic remote group:",plan.group!)
        let client = TransferClient(device)
        defer { client.close() }
        for item in plan.entries {
            let local = item.directory ? nil : try snapshot(item,to:scratch)
            let received = try await client.upload(item,file:local,destination:.downloads,grouped:true) { _ in }
            print("Host acknowledged:",received,item.bytes,"bytes")
            precondition(received == item.name)
        }
        print("PASS live upload to idle host: synthetic nested file and empty folder")
    } catch { print("FAIL live transfer fixture:",error.localizedDescription) }
}
