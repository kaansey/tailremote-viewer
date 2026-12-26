import os, pathlib, sys, subprocess, tempfile, shutil, plistlib, base64, json, time, threading, functools, http.server, signal
from xml.sax.saxutils import escape
if len(sys.argv)<3: raise SystemExit("Usage: python3 run.py SPARKLE_SDK_DIRECTORY RESULT_DIRECTORY [case ...]")
proof=pathlib.Path(__file__).resolve().parent; sdk=pathlib.Path(sys.argv[1]).resolve(); result=pathlib.Path(sys.argv[2]).resolve()
result.mkdir(parents=True,exist_ok=True)
assert (sdk/'Sparkle.framework').is_dir() and (sdk/'bin/sign_update').is_file()
# No secrets in command arguments, output, source, app bundles, or Keychain.
seed=base64.b64encode(os.urandom(32))+b'\n'; wrong=base64.b64encode(os.urandom(32))+b'\n'
def run(*args, data=None):
 return subprocess.run([str(x) for x in args],input=data,stdout=subprocess.PIPE,stderr=subprocess.PIPE,check=True).stdout.decode(errors='replace').strip()
def public(seed):return run('swift',proof/'pubkey.swift',data=seed)
pub=public(seed); badpub=public(wrong)
build_dir=tempfile.TemporaryDirectory(prefix='tailremote-updater-proof-build-');code=pathlib.Path(build_dir.name)/'Proof'
run('clang','-fobjc-arc','-target','arm64-apple-macos14.0','-F',sdk,'-framework','Sparkle','-framework','AppKit','-Wl,-rpath,@executable_path/../Frameworks',proof/'main.m','-o',code)
http_root=pathlib.Path(tempfile.mkdtemp(prefix='tailremote-updater-proof-'))
server=http.server.ThreadingHTTPServer(('127.0.0.1',0),functools.partial(http.server.SimpleHTTPRequestHandler,directory=str(http_root)))
port=server.server_port; base=f'http://127.0.0.1:{port}';threading.Thread(target=server.serve_forever,daemon=True).start()
print('Local loopback fixture server ready',port,flush=True)
def make_app(path,identifier,version,feed,log,pub):
 c=path/'Contents';(c/'MacOS').mkdir(parents=True);(c/'Frameworks').mkdir()
 shutil.copy2(code,c/'MacOS/Proof');run('ditto',sdk/'Sparkle.framework',c/'Frameworks/Sparkle.framework')
 info={'CFBundleExecutable':'Proof','CFBundleIdentifier':identifier,'CFBundleName':'TailRemote Disposable Update Proof','CFBundlePackageType':'APPL','CFBundleVersion':str(version),'CFBundleShortVersionString':f'{version}.0','LSMinimumSystemVersion':'14.0','NSPrincipalClass':'NSApplication','LSUIElement':True,'ProofResultPath':str(log),'SUFeedURL':feed,'SUPublicEDKey':pub,'SUEnableAutomaticChecks':False,'SUAutomaticallyUpdate':False,'SUAllowsAutomaticUpdates':False,'SUEnableSystemProfiling':False,'SUVerifyUpdateBeforeExtraction':True,'SURequireSignedFeed':True,'SURequireFeedBundleIdentifier':True,'SUSignedFeedFailureExpirationInterval':0,'SUAllowsKeyRotationBeforeExtraction':False,'SUAllowsPackageUpdates':False,'SUEnableJavaScript':False,'NSAppTransportSecurity':{'NSAllowsLocalNetworking':True}}
 if 'auto-quit' in str(path): info.update(ProofAutoQuit=True,SUEnableAutomaticChecks=True,SUAutomaticallyUpdate=True,SUAllowsAutomaticUpdates=True)
 with (c/'Info.plist').open('wb') as f:plistlib.dump(info,f)
 run('codesign','--force','--sign','-',path);run('codesign','--verify','--deep','--strict',path)
 return path
cases=sys.argv[3:] or ['good','tamper-archive','wrong-signer-archive','wrong-signer-feed','tamper-feed','downgrade','wrong-bundle-feed','wrong-bundle-payload','auto-quit']
ids=[]
passed=[]

try:
 for case in cases:
  print('CASE',case,flush=True);d=http_root/case;d.mkdir(); staging=d/'staging'; staging.mkdir(); dest=d/'installed';dest.mkdir();log=result/(case+'.txt'); assert not log.exists(), 'Choose a new proof output directory'
  ident='local.tailremote.UpdaterProof.'+os.urandom(4).hex();ids.append(ident);feed=f'{base}/{case}/appcast.xml';old=make_app(dest/'DisposableProof.app',ident,1,feed,log,pub)
  newver=0 if case=='downgrade' else 2
  new=make_app(staging/'DisposableProof.app',ident+'.wrong' if case=='wrong-bundle-payload' else ident,newver,feed,log,pub)
  zip_path=d/'update.zip';run('ditto','-c','-k','--sequesterRsrc','--keepParent',new,zip_path)
  sig=run(sdk/'bin/sign_update','--ed-key-file','-','-p',zip_path,data=wrong if case=='wrong-signer-archive' else seed)
  assert len(base64.b64decode(sig,validate=True))==64
  length=zip_path.stat().st_size
  if case=='tamper-archive':
   with zip_path.open('r+b') as f: f.seek(100);b=f.read(1);f.seek(100);f.write(bytes([b[0]^1]))
  feed_ident=ident+'.wrong' if case=='wrong-bundle-feed' else ident
  xml=d/'appcast.xml';xml.write_text(f'''<?xml version="1.0" encoding="utf-8"?>\n<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>Disposable proof</title><sparkle:bundleIdentifier>{feed_ident}</sparkle:bundleIdentifier><item><title>Proof update</title><description sparkle:format="plain-text">Synthetic fixture only.</description><sparkle:version>{newver}</sparkle:version><sparkle:shortVersionString>{newver}.0</sparkle:shortVersionString><sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion><sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements><enclosure url="{base}/{case}/update.zip" sparkle:edSignature="{sig}" length="{length}" type="application/octet-stream"/></item></channel></rss>\n''')
  run(sdk/'bin/sign_update','--ed-key-file','-',xml,data=wrong if case=='wrong-signer-feed' else seed)
  if case=='tamper-feed':xml.write_text(xml.read_text().replace('Disposable proof','Tampered proof'))
  # This is a throwaway test app with an isolated bundle ID and no user content. Never touch Applications.
  run('open','-g','-n',old)
  for _ in range(120):
   time.sleep(.5)
   notes=log.read_text() if log.exists() else ''
   if 'RELAUNCH ' in notes or any(x in notes for x in ['START_ERROR','UPDATE_ERROR','NO_UPDATE','TIMEOUT','UNEXPECTED_PERMISSION']):break
   if 'NORMAL_QUIT' in notes:
    try:
     if plistlib.loads((old/'Contents/Info.plist').read_bytes())['CFBundleVersion']=='2': time.sleep(3);break
    except (FileNotFoundError,plistlib.InvalidFileException):pass
  notes=log.read_text() if log.exists() else 'NO_LOG'
  info=plistlib.loads((old/'Contents/Info.plist').read_bytes());print(notes.strip(), '\nFINAL_VERSION',info['CFBundleVersion'], 'ID_MATCH',info['CFBundleIdentifier']==ident,flush=True)
  # Stop a possibly timed-out process only if its path matches our unique fixture executable.
  try:
   for line in run('ps','-axo','pid=,command=').splitlines():
    bits=line.strip().split(None,1)
    if len(bits)>1 and bits[1]==str(old/'Contents/MacOS/Proof'): os.kill(int(bits[0]),signal.SIGTERM)
  except Exception:pass
  if case=='good' and ('RELAUNCH prefs-preserved' not in notes or info['CFBundleVersion']!='2'): print('GOOD PATH BLOCKED; see logs',flush=True)
  if case=='auto-quit': print('AUTO_QUIT_PASS', 'STAGED_ON_QUIT' in notes and 'BEFORE_NORMAL_QUIT version=1' in notes and 'RELAUNCH' not in notes and info['CFBundleVersion']=='2',flush=True)
  if case=='good': ok='RELAUNCH prefs-preserved' in notes and info['CFBundleVersion']=='2' and info['CFBundleIdentifier']==ident
  elif case=='auto-quit': ok='STAGED_ON_QUIT' in notes and 'BEFORE_NORMAL_QUIT version=1' in notes and 'RELAUNCH' not in notes and info['CFBundleVersion']=='2' and info['CFBundleIdentifier']==ident
  else: ok=info['CFBundleVersion']=='1' and info['CFBundleIdentifier']==ident and ('UPDATE_ERROR' in notes or (case=='downgrade' and 'NO_UPDATE' in notes)) and 'INSTALL' not in notes
  passed.append(ok);print('PASS' if ok else 'FAIL',case,flush=True)
finally:
 server.shutdown();server.server_close();
 # Remove only unique test preference domains; never touch production viewer defaults or login keychain.
 for ident in ids:subprocess.run(['defaults','delete',ident],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
 shutil.rmtree(http_root,ignore_errors=True)
 build_dir.cleanup()
print('Proof loopback server and throwaway apps cleaned up.',flush=True)
assert len(passed)==len(cases) and all(passed), 'A Sparkle proof case failed'
