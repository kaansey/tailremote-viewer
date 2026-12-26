#import <AppKit/AppKit.h>
#import <Sparkle/Sparkle.h>
@interface Proof : NSObject <NSApplicationDelegate,SPUUserDriver,SPUUpdaterDelegate>
@property SPUUpdater *updater;
@end
@implementation Proof
- (void)note:(NSString*)s {
 NSString *path=[[NSBundle mainBundle] objectForInfoDictionaryKey:@"ProofResultPath"];
 NSFileHandle *h=[NSFileHandle fileHandleForWritingAtPath:path];
 if (!h) {[[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil]; h=[NSFileHandle fileHandleForWritingAtPath:path];}
 [h seekToEndOfFile];[h writeData:[[s stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];[h closeFile];
}
- (void)finish:(NSString*)s { [self note:s]; dispatch_async(dispatch_get_main_queue(),^{ [NSApp terminate:nil]; }); }
- (void)applicationDidFinishLaunching:(NSNotification*)n {
 NSString *v=[[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"];
 [self note:[@"LAUNCH version=" stringByAppendingString:v]];
 NSUserDefaults *d=[NSUserDefaults standardUserDefaults];
 if ([v isEqualToString:@"2"]) { [self finish:[d boolForKey:@"ProofSentinel"]?@"RELAUNCH prefs-preserved":@"RELAUNCH prefs-missing"];return; }
 [d setBool:YES forKey:@"ProofSentinel"];[d synchronize];
 _updater=[[SPUUpdater alloc] initWithHostBundle:[NSBundle mainBundle] applicationBundle:[NSBundle mainBundle] userDriver:self delegate:self];
 NSError *error=nil;
 if (![_updater startUpdater:&error]) { [self finish:[NSString stringWithFormat:@"START_ERROR %@:%ld %@",error.domain,error.code,error.localizedDescription]]; return; }
 if ([[[NSBundle mainBundle] objectForInfoDictionaryKey:@"ProofAutoQuit"] boolValue]) {
  [self note:@"AUTO_CHECK"];
  [self.updater checkForUpdatesInBackground];
 } else {dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/3),dispatch_get_main_queue(), ^{[self.updater checkForUpdates];});}
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,50*NSEC_PER_SEC),dispatch_get_main_queue(), ^{[self finish:@"TIMEOUT"];});
}
- (void)showUpdatePermissionRequest:(SPUUpdatePermissionRequest*)r reply:(void(^)(SUUpdatePermissionResponse*))reply { [self finish:@"UNEXPECTED_PERMISSION"]; }
- (void)showUserInitiatedUpdateCheckWithCancellation:(void(^)(void))cancellation { [self note:@"CHECK"]; }
- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem*)item state:(SPUUserUpdateState*)state reply:(void(^)(SPUUserUpdateChoice))reply { [self note:[@"FOUND " stringByAppendingString:item.versionString]]; reply(SPUUserUpdateChoiceInstall); }
- (void)showUpdateReleaseNotesWithDownloadData:(SPUDownloadData*)data {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError*)error {}
- (void)showUpdateNotFoundWithError:(NSError*)error acknowledgement:(void(^)(void))a { a(); [self finish:[NSString stringWithFormat:@"NO_UPDATE %@:%ld %@",error.domain,error.code,error.localizedDescription]]; }
- (void)showUpdaterError:(NSError*)error acknowledgement:(void(^)(void))a { a(); [self finish:[NSString stringWithFormat:@"UPDATE_ERROR %@:%ld %@",error.domain,error.code,error.localizedDescription]]; }
- (void)showDownloadInitiatedWithCancellation:(void(^)(void))cancellation { [self note:@"DOWNLOAD"]; }
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)length {}
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)length {}
- (void)showDownloadDidStartExtractingUpdate { [self note:@"EXTRACT"]; }
- (void)showExtractionReceivedProgress:(double)progress {}
- (void)showReadyToInstallAndRelaunch:(void(^)(SPUUserUpdateChoice))reply { [self note:@"READY_TO_INSTALL"];reply(SPUUserUpdateChoiceInstall); }
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)terminated retryTerminatingApplication:(void(^)(void))retry { [self note:@"INSTALL"]; }
- (void)showUpdateInstalledAndRelaunched:(BOOL)relaunched acknowledgement:(void(^)(void))a { a();[self note:@"INSTALL_COMPLETE"]; }
- (void)dismissUpdateInstallation {}
- (BOOL)updater:(SPUUpdater*)updater willInstallUpdateOnQuit:(SUAppcastItem*)item immediateInstallationBlock:(void(^)(void))handler {
  [self note:@"STAGED_ON_QUIT"];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC),dispatch_get_main_queue(),^{
   NSString *v=[[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"];
   [self note:[@"BEFORE_NORMAL_QUIT version=" stringByAppendingString:v]];
   [self finish:@"NORMAL_QUIT"];
  });
  return YES; // Do not invoke immediate install/relaunch handler.
}
@end
int main(int argc,const char *argv[]) { @autoreleasepool { NSApplication *app=[NSApplication sharedApplication];[app setActivationPolicy:NSApplicationActivationPolicyAccessory]; Proof *proof=[Proof new];app.delegate=proof;[app run]; } return 0; }
