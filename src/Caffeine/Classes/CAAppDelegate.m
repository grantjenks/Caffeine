//
//  CAAppDelegate.m
//  Caffeine
//
//  Created by Tomas Franzén on 2006-05-20.
//  Copyright 2006 Lighthead Software. All rights reserved.
//

#import "CAAppDelegate.h"

#import "CAPreferencesWindowController.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#import <CommonCrypto/CommonDigest.h>

@implementation CAAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)aNotification
{
    timer = [NSTimer scheduledTimerWithTimeInterval:10.0 target:self selector:@selector(timer:) userInfo:nil repeats:YES];
    
    // Prevent the computer from going to sleep when another account was active.
    userSessionIsActive = YES;
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(workspaceSessionDidResignActiveNotification:)
                                                               name:NSWorkspaceSessionDidResignActiveNotification
                                                             object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(workspaceSessionDidBecomeActiveNotification:)
                                                               name:NSWorkspaceSessionDidBecomeActiveNotification
                                                             object:nil];
    
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(workspaceWillSleepNotification:)
                                                               name:NSWorkspaceWillSleepNotification
                                                             object:nil];
        
    [[NSUserDefaults standardUserDefaults] registerDefaults:[NSDictionary dictionaryWithObject:[NSNumber numberWithBool:NO]
                                                                                        forKey:@"CASuppressLaunchMessage"]];
    
    preferencesWindowController = [[CAPreferencesWindowController alloc] init];
    lidModeItem = [[NSMenuItem alloc] initWithTitle:@"Keep awake with lid closed" action:@selector(toggleLidMode:) keyEquivalent:@""];
    lidModeItem.target = self;
    [menu insertItem:lidModeItem atIndex:MAX(0, menu.numberOfItems - 2)];
    if (isActive) [self startLidMode];
    
    if(![[NSUserDefaults standardUserDefaults] boolForKey:@"CASuppressLaunchMessage"])
        [self showPreferences:nil];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)theApplication hasVisibleWindows:(BOOL)flag
{
    [self showPreferences:nil];
    return NO;
}

- (void)awakeFromNib
{
    lidSocket = -1;
    statusItemMenuIcon = [NSImage imageNamed:@"inactive"];
    statusItemMenuIcon.template = YES;
    statusItemMenuIconActive= [NSImage imageNamed:@"active"];
    statusItemMenuIconActive.template = YES;
    
    statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    statusItem.button.image = statusItemMenuIcon;
    [statusItem.button sendActionOn:NSEventMaskLeftMouseUp|NSEventMaskRightMouseUp];
    [statusItem.button setAction:@selector(statusItemAction:)];
    [statusItem.button setTarget:self];
    
    if([[NSUserDefaults standardUserDefaults] boolForKey:@"CAActivateAtLaunch"])
        [self activate];
}



#pragma mark Actions
#pragma mark ---
- (void)statusItemAction:(id)sender
{
    NSEvent *event = NSApp.currentEvent;
    if (event.type == NSEventTypeRightMouseUp)
        [statusItem popUpStatusItemMenu:menu];
    else
        [self toggleActive:sender];
        
}

- (IBAction)activateWithTimeout:(id)sender
{
    int minutes = (int)[(NSMenuItem *)sender tag];
    int seconds = minutes*60;
    
    if(seconds == -60)
        seconds = 2;
    if(minutes)
        [self activateWithTimeoutDuration:seconds];
    else
        [self activate];
}

- (IBAction)showAbout:(id)sender
{
    [NSApp activateIgnoringOtherApps:YES];
    
    NSString *credits = @"© 2006 Tomas Franzén \n © 2018 Michael Jones \n © 2022 Dominic Rodemer \n\n Source code: \n https://github.caffeine-app.net";
    [NSApp orderFrontStandardAboutPanelWithOptions:@{@"Copyright" : credits, @"ApplicationName": @"Caffeine Lid Preview"}];
}

- (IBAction)showPreferences:(id)sender
{
    [NSApp activateIgnoringOtherApps:YES];
    [preferencesWindowController showWindow:self];
}

- (IBAction)checkForUpdates:(id)sender
{
    // Local experimental build does not auto-update.
}


#pragma mark Accessors
#pragma mark ---
- (BOOL)isActive
{
    return isActive;
}



#pragma mark Public
#pragma mark ---
- (void)activate
{
    [self activateWithTimeoutDuration:0];
}

- (void)activateWithTimeoutDuration:(NSTimeInterval)interval
{
    if(timeoutTimer)
        [timeoutTimer invalidate];
    timeoutTimer = nil;
    
    if(interval > 0)
        timeoutTimer = [NSTimer scheduledTimerWithTimeInterval:interval
                                                        target:self
                                                      selector:@selector(timeoutReached:)
                                                      userInfo:nil
                                                       repeats:NO];
    
    isActive = YES;
    statusItem.button.image = statusItemMenuIconActive;
    [self timer:nil];
    [self startLidMode];
}

- (void)deactivate
{
    isActive = NO;
    [self stopLidMode];
    if (sleepAssertionID) { IOPMAssertionRelease(sleepAssertionID); sleepAssertionID = 0; }
    
    if(timeoutTimer)
        [timeoutTimer invalidate];
    timeoutTimer = nil;
    
    statusItem.button.image = statusItemMenuIcon;
}

- (void)toggleActive:(id)sender
{
    if(timeoutTimer) [timeoutTimer invalidate];
    timeoutTimer = nil;
    
    if(isActive)
    {
        [self deactivate];
    }
    else
    {
        int defaultMinutesDuration = (int)[[NSUserDefaults standardUserDefaults] integerForKey:@"CADefaultDuration"];
        int seconds = defaultMinutesDuration*60;
        if(seconds == -60) seconds = 2;
        if(defaultMinutesDuration)
            [self activateWithTimeoutDuration:seconds];
        else
            [self activate];
    }
}



#pragma mark Private
#pragma mark ---
- (void)timeoutReached:(NSTimer*)timer
{
    [self deactivate];
}

- (void)timer:(NSTimer*)timer
{
    if (lidSocket >= 0) {
        char byte;
        ssize_t rc = recv(lidSocket, &byte, 1, MSG_PEEK | MSG_DONTWAIT);
        if (rc >= 0 || (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR)) {
            [self stopLidMode];
            [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"CALidClosed"];
            [self showLidError:@"The sleep helper disconnected. Normal sleep has been restored or is being repaired."];
        }
    }
    if(isActive && userSessionIsActive)
    {
        if (sleepAssertionID)
            IOPMAssertionRelease(sleepAssertionID);
        sleepAssertionID = 0;
        IOPMAssertionCreateWithDescription(kIOPMAssertPreventUserIdleDisplaySleep,
                                           CFSTR("Caffeine prevents sleep"),
                                           NULL,
                                           NULL,
                                           NULL,
                                           8, //Timeout assertion after 8 sec
                                           NULL,
                                           &sleepAssertionID);
    }
}

- (void)menuNeedsUpdate:(NSMenu *)m
{
    lidModeItem.toolTip = @"One-time administrator approval. Normal sleep resumes at 10% battery.";
    lidModeItem.state = [[NSUserDefaults standardUserDefaults] boolForKey:@"CALidClosed"] ? NSControlStateValueOn : NSControlStateValueOff;
    if(isActive)
    {
        [infoMenuItem setHidden:NO];
        [infoSeparatorItem setHidden:NO];
        
        if(timeoutTimer)
        {
            NSTimeInterval left = [[timeoutTimer fireDate] timeIntervalSinceNow];
            if(left >= 3600)
                [infoMenuItem setTitle:[NSString stringWithFormat:@"%02d:%02d", (int)(left/3600), (int)(((int)left%3600)/60)]];
            else if(left > 60)
                [infoMenuItem setTitle:[NSString stringWithFormat:NSLocalizedString(@"%d minutes", @"e.g. 5 minutes"), (int)(left/60)]];
            else
                [infoMenuItem setTitle:[NSString stringWithFormat:NSLocalizedString(@"%d seconds", @"e.g. 54 seconds"), (int)left]];
        }
        else
        {
            [infoMenuItem setTitle:NSLocalizedString(@"Caffeine is active", @"Indicate that Caffeine is active")];
        }
    }
    else
    {
        [infoMenuItem setHidden:YES];
        [infoSeparatorItem setHidden:YES];
    }
}



#pragma mark NSWorkspace Notifications
#pragma mark ---
- (void)workspaceSessionDidResignActiveNotification:(NSNotification *)notification
{
    userSessionIsActive = NO;
    [self stopLidMode];
}

- (void)workspaceSessionDidBecomeActiveNotification:(NSNotification *)notification
{
    userSessionIsActive = YES;
    [self startLidMode];
}

- (void)workspaceWillSleepNotification:(NSNotification *)notification
{
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"CADeactivateOnManualSleep"])
        [self deactivate];
}



#pragma mark Lid-closed mode

- (void)toggleLidMode:(id)sender
{
    BOOL enabled = ![[NSUserDefaults standardUserDefaults] boolForKey:@"CALidClosed"];
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:@"CALidClosed"];
    if (enabled) [self startLidMode]; else [self stopLidMode];
}

- (BOOL)connectLidHelper
{
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return NO;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    struct sockaddr_un address = {0};
    address.sun_family = AF_UNIX;
    strlcpy(address.sun_path, "/var/run/com.grantjenks.caffeine-lid-preview.sock", sizeof(address.sun_path));
    if (connect(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        close(fd);
        return NO;
    }
    uid_t uid;
    gid_t gid;
    if (getpeereid(fd, &uid, &gid) != 0 || uid != 0) {
        close(fd);
        return NO;
    }
    lidSocket = fd;
    return YES;
}

- (NSString *)sha256OfFile:(NSString *)path
{
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data || data.length > UINT32_MAX) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hash = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hash appendFormat:@"%02x", digest[i]];
    return hash;
}

- (void)startLidMode
{
    if (!lidModeItem || !isActive || !userSessionIsActive ||
        ![[NSUserDefaults standardUserDefaults] boolForKey:@"CALidClosed"] ||
        lidSocket >= 0 || lidAuthorization) return;
    if ([self connectLidHelper]) return;
    // The locally built app has no Developer ID identity. Install a narrow,
    // root-owned launchd helper once via the system authorization dialog.
    // No sudoers rule, no arbitrary command interface, no user-writable daemon.
    NSString *base = @"/Applications/Caffeine.app/Contents/Resources";
    NSString *helper = [base stringByAppendingPathComponent:@"CaffeineLidHelper"];
    NSString *plist = [base stringByAppendingPathComponent:@"CaffeineLidHelper.plist"];
    NSString *helperHash = [self sha256OfFile:helper];
    NSString *plistHash = [self sha256OfFile:plist];
    if (!helperHash || !plistHash) {
        [self showLidError:@"The bundled helper is missing. Please reinstall the local Caffeine build."];
        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"CALidClosed"];
        return;
    }
    NSString *command = [NSString stringWithFormat:
        @"set -eu; PATH=/usr/bin:/bin:/usr/sbin:/sbin; "
        "label=com.grantjenks.caffeine-lid-preview; "
        "dest=/Library/PrivilegedHelperTools/$label; config=/Library/LaunchDaemons/$label.plist; "
        "stage=$(/usr/bin/mktemp -d /var/db/caffeine-install.XXXXXX); "
        "trap '/bin/rm -rf \"$stage\"' EXIT; "
        "/usr/bin/install -m 755 '%@' \"$stage/helper\"; "
        "/usr/bin/install -m 644 '%@' \"$stage/daemon.plist\"; "
        "test \"$(/usr/bin/shasum -a 256 \"$stage/helper\" | /usr/bin/awk '{print $1}')\" = %@; "
        "test \"$(/usr/bin/shasum -a 256 \"$stage/daemon.plist\" | /usr/bin/awk '{print $1}')\" = %@; "
        "/usr/bin/plutil -lint \"$stage/daemon.plist\" >/dev/null; "
        "/bin/launchctl bootout system/$label 2>/dev/null || true; "
        "/usr/bin/install -o root -g wheel -m 755 \"$stage/helper\" \"$dest\"; "
        "/usr/bin/install -o root -g wheel -m 644 \"$stage/daemon.plist\" \"$config\"; "
        "/bin/launchctl enable system/$label; /bin/launchctl bootstrap system \"$config\"",
        helper, plist, helperHash, plistHash];
    NSTask *authorization = [[NSTask alloc] init];
    authorization.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    authorization.arguments = @[@"-e", @"on run argv", @"-e",
        @"do shell script (item 1 of argv) with administrator privileges with prompt \"Caffeine needs one-time permission to install its sleep-only helper.\"",
        @"-e", @"end run", command];
    NSPipe *errors = [NSPipe pipe];
    authorization.standardError = errors;
    lidAuthorization = authorization;
    __weak CAAppDelegate *weakSelf = self;
    authorization.terminationHandler = ^(NSTask *task) {
        NSData *data = [[errors fileHandleForReading] readDataToEndOfFile];
        NSString *message = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        dispatch_async(dispatch_get_main_queue(), ^{
            CAAppDelegate *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf->lidAuthorization = nil;
            if (task.terminationStatus == 0) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                    if (strongSelf.isActive && [[NSUserDefaults standardUserDefaults] boolForKey:@"CALidClosed"] &&
                        strongSelf->lidSocket < 0 && ![strongSelf connectLidHelper]) {
                        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"CALidClosed"];
                        [strongSelf showLidError:@"The helper was installed but could not be contacted."];
                    }
                });
            } else {
                [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"CALidClosed"];
                [strongSelf showLidError:message.length ? message : @"Administrator approval was not granted."];
            }
        });
    };
    NSError *error = nil;
    if (![authorization launchAndReturnError:&error]) {
        lidAuthorization = nil;
        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"CALidClosed"];
        [self showLidError:error.localizedDescription];
    }
}

- (void)stopLidMode
{
    if (lidSocket >= 0) { close(lidSocket); lidSocket = -1; }
}

- (void)showLidError:(NSString *)message
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Lid-closed mode unavailable";
    alert.informativeText = message ?: @"Caffeine continues to prevent idle sleep normally.";
    [alert runModal];
}

- (void)applicationWillTerminate:(NSNotification *)notification
{
    [self deactivate];
}

@end
