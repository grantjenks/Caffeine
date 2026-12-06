//
//  CAAppDelegate.m
//  Caffeine
//
//  Created by Tomas Franzén on 2006-05-20.
//  Copyright 2006 Lighthead Software. All rights reserved.
//

#import "CAAppDelegate.h"

#import "CAPreferencesWindowController.h"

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
    lidModeItem.toolTip = @"Requires administrator approval when activated. Normal sleep resumes at 10% battery.";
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

- (void)startLidMode
{
    if (!lidModeItem || !isActive || !userSessionIsActive ||
        ![[NSUserDefaults standardUserDefaults] boolForKey:@"CALidClosed"] ||
        lidLease || lidAuthorization) return;

    // The privileged watchdog accepts only numeric PIDs, follows an unprivileged
    // child lease and restores sleep when the app exits, crashes or is deactivated.
    NSTask *lease = [[NSTask alloc] init];
    lease.executableURL = [NSURL fileURLWithPath:@"/bin/sleep"];
    lease.arguments = @[@"2147483647"];
    NSError *error = nil;
    if (![lease launchAndReturnError:&error]) {
        [self showLidError:error.localizedDescription];
        return;
    }
    lidLease = lease;
    NSString *script = [NSString stringWithFormat:
        @"app=%d; lease=%d; owned=0; "
        "alive() { test \"$(/bin/ps -o ppid= -p \"$lease\" | /usr/bin/tr -d ' ')\" = \"$app\" && /bin/kill -0 \"$app\" 2>/dev/null; }; "
        "allowed() { power=$(/usr/bin/pmset -g batt) || return 1; "
        "if printf '%%s' \"$power\" | /usr/bin/grep -q 'AC Power'; then return 0; fi; "
        "battery=$(printf '%%s' \"$power\" | /usr/bin/grep -oE '[0-9]+%%' | /usr/bin/head -1 | /usr/bin/tr -d '%%'); "
        "test -n \"$battery\" && test \"$battery\" -gt 10; }; "
        "sleep_state() { value=$(/usr/sbin/ioreg -r -n IOPMrootDomain -d 1 | /usr/bin/grep -E '\"SleepDisabled\" = '); "
        "case \"$value\" in *'= Yes'|*'= true'|*'= 1') echo 1;; *'= No'|*'= false'|*'= 0') echo 0;; *) echo unknown;; esac; }; "
        "restore() { if test \"$owned\" = 1; then /usr/bin/pmset -a disablesleep 0 && owned=0; fi; }; "
        "trap 'restore' EXIT; trap 'exit 1' HUP INT TERM; "
        "if ! alive; then exit 0; fi; "
        "if test \"$(sleep_state)\" != 0; then echo 'Sleep is already disabled by another setting; refusing to override it.' >&2; exit 1; fi; "
        "while alive; do "
        "if allowed; then state=$(sleep_state); if test \"$state\" = unknown; then exit 1; fi; if test \"$owned\" = 0; then if test \"$state\" != 0; then exit 1; fi; owned=1; fi; if test \"$state\" = 0; then /usr/bin/pmset -a disablesleep 1 || exit 1; fi; "
        "else restore || exit 1; fi; /bin/sleep 2; done; restore",
        getpid(), lease.processIdentifier];
    // Pass separately as argv, not interpolated into AppleScript syntax.
    NSTask *authorization = [[NSTask alloc] init];
    authorization.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    authorization.arguments = @[@"-e", @"on run argv", @"-e",
        @"do shell script (item 1 of argv) with administrator privileges",
        @"-e", @"end run", script];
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
            BOOL wasRequested = strongSelf->lidLease != nil;
            [strongSelf stopLidMode];
            strongSelf->lidAuthorization = nil;
            if (wasRequested && task.terminationStatus != 0) {
                [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"CALidClosed"];
                [strongSelf showLidError:message ?: @"Administrator approval was not granted."];
            }
        });
    };
    if (![authorization launchAndReturnError:&error]) {
        lidAuthorization = nil;
        [self stopLidMode];
        [self showLidError:error.localizedDescription];
    }
}

- (void)stopLidMode
{
    // Do not kill the privileged shell; let it observe the ended lease and restore sleep.
    if (lidLease.running) [lidLease terminate];
    lidLease = nil;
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
