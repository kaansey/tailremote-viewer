// SPDX-License-Identifier: AGPL-3.0
import Foundation

enum UpdatePolicy {
    static let bundleID = "local.tailremote.NativeViewer"
    static let repo = "https://github.com/kaansey/tailremote-viewer"
    static let feed = repo + "/releases/latest/download/appcast.xml"
    static func releaseURL(version:String)->String? {
        guard version.range(of:#"^[0-9]+\.[0-9]+\.[0-9]+$"#,options:.regularExpression) != nil else{return nil}
        return repo + "/releases/download/v\(version)/TailRemote-Viewer-\(version)-macOS-arm64.zip"
    }
    static func validKey(_ value:String?)->Bool {
        guard let value,let data=Data(base64Encoded:value),data.count==32 else{return false}
        return data.base64EncodedString()==value
    }
    static func allowUpdate(signed:Bool,build:String,installedBuild:String,version:String,url:URL?,length:UInt64,regularApplication:Bool,delta:Bool,informational:Bool)->Bool {
        guard signed,regularApplication,!delta,!informational,length>0,
              let buildNumber=Int(build),let current=Int(installedBuild),buildNumber>current,
              String(buildNumber)==build,String(current)==installedBuild,
              let expected=releaseURL(version:version),let url,url.absoluteString==expected else{return false}
        return true
    }
    static func fixture(){
        let u=URL(string:releaseURL(version:"0.7.5")!)!
        func allowed(_ signed:Bool=true,_ build:String="16",_ version:String="0.7.5",_ url:URL?=u,_ regular:Bool=true,_ delta:Bool=false,_ info:Bool=false,_ length:UInt64=100)->Bool {
            allowUpdate(signed:signed,build:build,installedBuild:"15",version:version,url:url,length:length,regularApplication:regular,delta:delta,informational:info)
        }
        precondition(allowed());precondition(!allowed(false));precondition(!allowed(true,"15"));precondition(!allowed(true,"14"));precondition(!allowed(true,"016"));precondition(!allowed(true,"16","0.7.5-beta"));precondition(!allowed(true,"16","0.7.5",URL(string:"https://evil.example/update.zip")));precondition(!allowed(true,"16","0.7.5",URL(string:u.absoluteString+"?redirect=evil")));precondition(!allowed(true,"16","0.7.5",u,false));precondition(!allowed(true,"16","0.7.5",u,true,true));precondition(!allowed(true,"16","0.7.5",u,true,false,true));precondition(!allowed(true,"16","0.7.5",u,true,false,false,0));precondition(!validKey("invalid"))
        print("Update policy: signed increasing build, exact repository/tag/arm64 ZIP, nonzero length; rejects 11 invalid cases.")
    }
}
