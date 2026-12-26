#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0
import argparse, base64, pathlib, plistlib, subprocess, zipfile, re
p=argparse.ArgumentParser();p.add_argument('app',type=pathlib.Path);p.add_argument('archive',type=pathlib.Path);p.add_argument('source_plist',type=pathlib.Path);p.add_argument('public_key',type=pathlib.Path);a=p.parse_args()
key=a.public_key.read_text().strip();raw=base64.b64decode(key,validate=True);assert len(raw)==32 and base64.b64encode(raw).decode()==key
bundle=a.app/'Contents'; d=plistlib.loads((bundle/'Info.plist').read_bytes());src=plistlib.loads(a.source_plist.read_bytes())
assert d['CFBundleIdentifier']=='local.tailremote.NativeViewer' and d['CFBundleExecutable']=='TailRemoteViewer' and d['CFBundlePackageType']=='APPL'
assert d['CFBundleShortVersionString']==src['CFBundleShortVersionString'] and d['CFBundleVersion']==src['CFBundleVersion']
assert re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+',d['CFBundleShortVersionString']) and re.fullmatch(r'[1-9][0-9]*',d['CFBundleVersion'])
assert a.archive.name==f"TailRemote-Viewer-{d['CFBundleShortVersionString']}-macOS-arm64.zip"
assert d['SUPublicEDKey']==key and d['SUFeedURL']=='https://github.com/kaansey/tailremote-viewer/releases/latest/download/appcast.xml'
assert 'NSAppTransportSecurity' not in d
for k,v in dict(SUEnableAutomaticChecks=False,SUAutomaticallyUpdate=False,SUAllowsAutomaticUpdates=True,SUEnableSystemProfiling=False,SUVerifyUpdateBeforeExtraction=True,SURequireSignedFeed=True,SURequireFeedBundleIdentifier=True,SUSignedFeedFailureExpirationInterval=0,SUAllowsKeyRotationBeforeExtraction=False,SUAllowsPackageUpdates=False,SUEnableJavaScript=False).items():assert d[k]==v,(k,d.get(k))
assert subprocess.check_output(['lipo','-archs',bundle/'MacOS/TailRemoteViewer'],text=True).strip()=='arm64'
subprocess.run(['codesign','--verify','--deep','--strict',a.app],check=True)
sparkle=plistlib.loads((bundle/'Frameworks/Sparkle.framework/Resources/Info.plist').read_bytes());assert sparkle['CFBundleShortVersionString']=='2.11.1'
print(d['CFBundleShortVersionString'],d['CFBundleVersion'])
