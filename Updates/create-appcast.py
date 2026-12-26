#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0
"""Generate unsigned release metadata; Sparkle's official sign_update signs it."""
import argparse, base64, pathlib, re, xml.etree.ElementTree as ET
p=argparse.ArgumentParser();p.add_argument('version');p.add_argument('build');p.add_argument('archive',type=pathlib.Path);p.add_argument('signature');p.add_argument('output',type=pathlib.Path);a=p.parse_args()
assert re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+',a.version) and re.fullmatch(r'[1-9][0-9]*',a.build)
assert a.archive.name==f'TailRemote-Viewer-{a.version}-macOS-arm64.zip' and a.archive.stat().st_size>0
assert len(base64.b64decode(a.signature,validate=True))==64
assert not a.output.exists()
S='http://www.andymatuschak.org/xml-namespaces/sparkle';ET.register_namespace('sparkle',S);s=lambda tag:f'{{{S}}}{tag}'
repo='https://github.com/kaansey/tailremote-viewer';root=ET.Element('rss',{'version':'2.0'});channel=ET.SubElement(root,'channel');ET.SubElement(channel,'title').text='TailRemote Viewer for macOS';ET.SubElement(channel,s('bundleIdentifier')).text='local.tailremote.NativeViewer';item=ET.SubElement(channel,'item')
ET.SubElement(item,'title').text=f'TailRemote Viewer {a.version}'
ET.SubElement(item,'description',{s('format'):'plain-text'}).text='Verified Apple Silicon release. See the matching release changelog for details.'
for tag,val in [('version',a.build),('shortVersionString',a.version),('minimumSystemVersion','14.0'),('hardwareRequirements','arm64')]: ET.SubElement(item,s(tag)).text=val
ET.SubElement(item,'enclosure',{'url':f'{repo}/releases/download/v{a.version}/{a.archive.name}',s('edSignature'):a.signature,'length':str(a.archive.stat().st_size),'type':'application/octet-stream',s('installationType'):'application'})
ET.indent(root);ET.ElementTree(root).write(a.output,encoding='utf-8',xml_declaration=True)
