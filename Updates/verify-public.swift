// SPDX-License-Identifier: AGPL-3.0
// Independently validate the exact full ZIP & appcast using ONLY the pinned
// public key. No Keychain account, private seed, network, or installer.
import Foundation
import CryptoKit
func require(_ v:Bool,_ message:String) {if !v{FileHandle.standardError.write(Data((message+"\n").utf8));exit(1)}}
func captures(_ pattern:String,_ input:String)->[String]? {guard let regex=try? NSRegularExpression(pattern:pattern),let match=regex.firstMatch(in:input,range:NSRange(input.startIndex...,in:input)) else{return nil};return (1..<match.numberOfRanges).map{Range(match.range(at:$0),in:input).map{String(input[$0])} ?? ""}}
let args=CommandLine.arguments
require(args.count==4,"Usage: swift Updates/verify-public.swift Updates/public-key.txt appcast.xml release.zip")
let publicText=try String(contentsOfFile:args[1],encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)
guard let publicData=Data(base64Encoded:publicText),publicData.count==32 else{fatalError("Invalid public key")}
let key=try Curve25519.Signing.PublicKey(rawRepresentation:publicData)
let feed=try Data(contentsOf:URL(fileURLWithPath:args[2]));let zipURL=URL(fileURLWithPath:args[3]);let zip=try Data(contentsOf:zipURL)
let marker=Data("<!-- sparkle-signatures:\n".utf8)
guard let split=feed.range(of:marker),let suffix=String(data:feed[split.lowerBound...],encoding:.utf8),let fields=captures(#"\A<!-- sparkle-signatures:\nedSignature: ([A-Za-z0-9+/=]+)\nlength: ([0-9]+)\n-->\s*\z"#,suffix),let signature=Data(base64Encoded:fields[0]),let length=Int(fields[1]) else{fatalError("Missing or invalid signed feed trailer")}
let prefix=Data(feed[..<split.lowerBound]);require(prefix.count==length,"Signed feed length mismatch");require(key.isValidSignature(signature,for:prefix),"Invalid appcast signature")
guard let xml=String(data:prefix,encoding:.utf8),let version=captures(#"<sparkle:shortVersionString>([0-9]+\.[0-9]+\.[0-9]+)</sparkle:shortVersionString>"#,xml)?.first,let build=captures(#"<sparkle:version>([1-9][0-9]*)</sparkle:version>"#,xml)?.first,let fields=captures(#"<enclosure url="([^"]+)" sparkle:edSignature="([A-Za-z0-9+/=]+)" length="([0-9]+)" type="application/octet-stream" sparkle:installationType="application">"#,xml),let archiveSignature=Data(base64Encoded:fields[1]),let archiveLength=Int(fields[2]) else{fatalError("Invalid signed update metadata")}
require(xml.contains("<sparkle:bundleIdentifier>local.tailremote.NativeViewer</sparkle:bundleIdentifier>"),"Unexpected bundle identifier")
require(xml.contains("<sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>"),"Unexpected architecture requirement")
require(xml.contains("<sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>"),"Unexpected minimum OS")
let expectedName="TailRemote-Viewer-\(version)-macOS-arm64.zip"
require(zipURL.lastPathComponent==expectedName,"Unexpected archive name")
require(fields[0]=="https://github.com/kaansey/tailremote-viewer/releases/download/v\(version)/\(expectedName)","Unexpected archive URL")
require(zip.count==archiveLength,"Archive length mismatch");require(key.isValidSignature(archiveSignature,for:zip),"Invalid ZIP signature")
print("PASS public-key-only Ed25519 verification of signed exact appcast and full arm64 ZIP v\(version) build \(build), matching bundle ID, URL, architecture metadata and byte lengths.")
