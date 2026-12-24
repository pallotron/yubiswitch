//  AppDelegate.m
//  yubiswitch

/*
 yubiswitch - enable/disable yubikey
 Copyright (C) 2013-2015  Angelo "pallotron" Failla <pallotron@freaknet.org>

 This program is free software: you can redistribute it and/or modify
 it under the terms of the GNU General Public License as published by
 the Free Software Foundation, either version 3 of the License, or
 (at your option) any later version.

 This program is distributed in the hope that it will be useful,
 but WITHOUT ANY WARRANTY; without even the implied warranty of
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 GNU General Public License for more details.

 You should have received a copy of the GNU General Public License
 along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

#import "AppDelegate.h"
#import "AboutWindowController.h"
#import <ShortcutRecorder/ShortcutRecorder.h>

static NSImage *StatusIconTransitionFrame(NSImage *enabledIcon, NSImage *blockedIcon, CGFloat progress) {
    NSSize size = enabledIcon.size;
    NSImage *frame = [NSImage imageWithSize:size flipped:YES drawingHandler:^BOOL(NSRect bounds) {
        // Match the slash direction in the artwork (39° from vertical).
        CGFloat angle = 39 * M_PI / 180;
        CGFloat dx = sin(angle);
        CGFloat dy = cos(angle);
        CGFloat distance = (progress - 0.5) * size.width * 0.8;
        CGFloat reach = size.width + size.height;
        NSPoint (^point)(CGFloat, CGFloat) = ^NSPoint(CGFloat along, CGFloat across) {
            return NSMakePoint(NSMidX(bounds) + along * dx + across * dy,
                               NSMidY(bounds) + along * dy - across * dx);
        };
        NSBezierPath *revealed = [NSBezierPath bezierPath];
        [revealed moveToPoint:point(distance, -reach)];
        [revealed lineToPoint:point(distance, reach)];
        [revealed lineToPoint:point(-reach, reach)];
        [revealed lineToPoint:point(-reach, -reach)];
        [revealed closePath];

        [NSGraphicsContext saveGraphicsState];
        [enabledIcon drawInRect:bounds fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                       fraction:1 respectFlipped:YES hints:nil];
        [revealed addClip];
        CGContextClearRect(NSGraphicsContext.currentContext.CGContext, NSRectToCGRect(bounds));
        [blockedIcon drawInRect:bounds fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                       fraction:1 respectFlipped:YES hints:nil];
        [NSGraphicsContext restoreGraphicsState];
        return YES;
    }];
    frame.template = YES;
    return frame;
}

// This is the main class, responsible for the status bar icon and general
// application behavior

@implementation AppDelegate {
    NSTimer *_statusIconTimer;
    CGFloat _statusIconProgress;
}
@synthesize window;
@synthesize controller;

- (void)updateStatusIconEnabled:(BOOL)enabled animated:(BOOL)animated {
    NSStatusBarButton *button = statusItem.button;
    NSString *description = enabled ? @"YubiKey enabled" : @"YubiKey disabled";
    button.toolTip = [description stringByAppendingString:@" — Click to toggle; right-click for menu"];
    [button setAccessibilityLabel:description];

    [_statusIconTimer invalidate];
    _statusIconTimer = nil;
    NSImage *enabledIcon = [NSImage imageNamed:@"YubikeyEnabled"];
    NSImage *blockedIcon = [NSImage imageNamed:@"YubikeyDisabled"];
    NSImage *destination = enabled ? enabledIcon : blockedIcon;
    CGFloat target = enabled ? 0 : 1;
    CGFloat start = _statusIconProgress;
    NSTimeInterval duration = 0.18 * fabs(target - start);
    if (!animated || duration == 0 || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        _statusIconProgress = target;
        button.image = destination;
        return;
    }

    NSTimeInterval began = NSProcessInfo.processInfo.systemUptime;
    __weak AppDelegate *weakSelf = self;
    _statusIconTimer = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *timer) {
        AppDelegate *delegate = weakSelf;
        if (!delegate) {
            [timer invalidate];
            return;
        }
        CGFloat fraction = MIN(1, (NSProcessInfo.processInfo.systemUptime - began) / duration);
        if (fraction == 1) {
            delegate->_statusIconProgress = target;
            button.image = destination;
            [timer invalidate];
            delegate->_statusIconTimer = nil;
            return;
        }
        CGFloat eased = fraction * fraction * (3 - 2 * fraction);
        delegate->_statusIconProgress = start + (target - start) * eased;
        button.image = StatusIconTransitionFrame(enabledIcon, blockedIcon, delegate->_statusIconProgress);
    }];
    [NSRunLoop.mainRunLoop addTimer:_statusIconTimer forMode:NSRunLoopCommonModes];
}

- (id)init {
    self = [super init];
    if (self) {
        // Set default values for preferences, load it from
        // DefaultPreferences.plist file
        NSString *defaultPrefsFile =
        [[NSBundle mainBundle] pathForResource:@"DefaultPreferences"
                                        ofType:@"plist"];
        NSDictionary *defaultPrefs =
        [NSDictionary dictionaryWithContentsOfFile:defaultPrefsFile];

        [[NSUserDefaults standardUserDefaults] registerDefaults:defaultPrefs];

        dispatch_async(dispatch_get_main_queue(), ^{
            m_timer =
            [NSTimer scheduledTimerWithTimeInterval:1
                                             target:self
                                           selector:@selector(updateMenuState:)
                                           userInfo:nil
                                            repeats:YES];
        });
    }
    return self;
}

- (void)updateMenuState:(NSTimer *)foo {
    if (yk != NULL) {
        if (isEnabled && [yk state]) { // inverted this means change
            NSLog(@"noticed change...");
            [self updateStatusIconEnabled:NO animated:YES];
            isEnabled = false;
            [[statusMenu itemAtIndex:0] setState:0];
            [self notify:@"YubiKey disabled"];
        }
    }
}
- (void)applicationDidFinishLaunching:(NSNotification *)aNotification {
    yk = [[YubiKey alloc] init];
    [yk disable];
    state_monitor = [[ComputerStateMonitor alloc] initWithYubiKey:yk];
    usernotification = [[NSUserNotification alloc] init];
    [self notify:@"YubiKey disabled"];
    aboutwc = [[AboutWindowController alloc]
               initWithWindowNibName:@"AboutWindowController"];
    prefwc = [[PreferencesController alloc]
              initWithWindowNibName:@"PreferencesController"];
}

- (void)awakeFromNib {

    statusItem = [[NSStatusBar systemStatusBar]
                  statusItemWithLength:NSVariableStatusItemLength];
    NSStatusBarButton *button = statusItem.button;
    button.target = self;
    button.action = @selector(handleStatusButtonClick:);
    [button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    button.accessibilityCustomActions = @[
        [[NSAccessibilityCustomAction alloc] initWithName:@"Show YubiSwitch Menu"
                                                  target:self
                                                selector:@selector(showStatusMenu)]
    ];
    [self updateStatusIconEnabled:NO animated:NO];

    isEnabled = false;

    // setup observer method, when the global hotkey is changed in the
    // preference controller this method gets notified.
    NSUserDefaultsController *defaults =
    [NSUserDefaultsController sharedUserDefaultsController];
    NSString *keyPath = @"values.hotkey";
    [defaults addObserver:self
               forKeyPath:keyPath
                  options:NSKeyValueObservingOptionInitial
                  context:NULL];

    SRShortcutAction *hotkeyAction =
    [SRShortcutAction shortcutActionWithKeyPath:keyPath
                                       ofObject:defaults
                                  actionHandler:^BOOL(SRShortcutAction *anAction) {
        [self toggle:nil];
        return YES;
    }];
    [[SRGlobalShortcutMonitor sharedMonitor] addAction:hotkeyAction forKeyEvent:SRKeyEventTypeDown];

    controller = [NSUserDefaultsController sharedUserDefaultsController];
    NSString *defaultPrefsFile =
    [[NSBundle mainBundle] pathForResource:@"DefaultPreferences"
                                    ofType:@"plist"];
    NSDictionary *defaultPrefs =
    [NSDictionary dictionaryWithContentsOfFile:defaultPrefsFile];
    [controller setInitialValues:defaultPrefs];
    [controller setAppliesImmediately:NO];
}

- (void)handleStatusButtonClick:(NSStatusBarButton *)button {
    NSEvent *event = NSApp.currentEvent;
    if (event && (event.type == NSEventTypeRightMouseUp ||
                  (event.type == NSEventTypeLeftMouseUp && (event.modifierFlags & NSEventModifierFlagControl)))) {
        [self showStatusMenu];
        return;
    }
    [self toggle:button];
}

- (BOOL)showStatusMenu {
    NSStatusBarButton *button = statusItem.button;
    if (!button || !statusMenu) {
        return NO;
    }

    // Keep the button in its normal template tint while the separate menu tracks.
    [button highlight:NO];
    NSRect bounds = button.bounds;
    CGFloat bottom = button.isFlipped ? NSMaxY(bounds) : NSMinY(bounds);
    [statusMenu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(bounds), bottom) inView:button];
    return YES;
}

- (void)observeValueForKeyPath:(NSString *)aKeyPath
                      ofObject:(id)anObject
                        change:(NSDictionary *)aChange
                       context:(void *)aContext {
    if ([aKeyPath isEqualToString:@"values.hotkey"]) {
        NSDictionary *hotkey =
        [[[NSUserDefaultsController sharedUserDefaultsController] values]
         valueForKey:@"hotkey"];
        [[statusMenu itemAtIndex:0]
         setKeyEquivalent:[hotkey valueForKey:@"charactersIgnoringModifiers"]];
        [[statusMenu itemAtIndex:0]
         setKeyEquivalentModifierMask:
         [[hotkey valueForKey:@"modifierFlags"] unsignedIntValue]];
    } else
        [super observeValueForKeyPath:aKeyPath
                             ofObject:anObject
                               change:aChange
                              context:aContext];
}

- (void)notify:(NSString *)msg {
    BOOL displayNotifications = [[NSUserDefaults standardUserDefaults]
                                 boolForKey:@"displayNotifications"];
    if (!displayNotifications)
        return;
    usernotification.title = msg;
    [[NSUserNotificationCenter defaultUserNotificationCenter]
     deliverNotification:usernotification];
}

// TODO: create enable/disable methods and use them in toggle: and createTimer:
- (NSTimer *)createTimer:(NSInteger)interval {
    return [NSTimer scheduledTimerWithTimeInterval:interval
                                            target:self
                                          selector:@selector(reDisableYK)
                                          userInfo:nil
                                           repeats:NO];
}

- (void)reDisableYK {
    BOOL res;
    res = [yk disable];
    if (res == TRUE) {
        [self updateStatusIconEnabled:NO animated:YES];
        isEnabled = false;
        [[statusMenu itemAtIndex:0] setState:0];
        [self notify:@"YubiKey disabled"];
    }
}

- (void)enableYubiKey:(BOOL)enable {
    BOOL res;
    if (enable == TRUE) {
        res = [yk enable];
    } else {
        res = [yk disable];
    }
    if (res == TRUE) {
        [reDisableTimer invalidate];
        reDisableTimer = nil;
        if (enable == TRUE) {
            [self updateStatusIconEnabled:YES animated:YES];
            isEnabled = true;
            [[statusMenu itemAtIndex:0] setState:1];
            [self notify:@"YubiKey enabled"];
            NSDictionary *switchOffDelayPrefs = [[NSUserDefaults standardUserDefaults]
                                                 dictionaryForKey:@"switchOffDelay"];
            bool enabled = [[switchOffDelayPrefs valueForKey:@"enabled"] boolValue];
            if (enabled == TRUE) {
                NSNumberFormatter *f = [[NSNumberFormatter alloc] init];
                [f setNumberStyle:NSNumberFormatterDecimalStyle];
                NSNumber *interval =
                [f numberFromString:[switchOffDelayPrefs valueForKey:@"interval"]];
                reDisableTimer = [self createTimer:(long)[interval integerValue]];
            }
        } else {
            [self updateStatusIconEnabled:NO animated:YES];
            isEnabled = false;
            [[statusMenu itemAtIndex:0] setState:0];
            [self notify:@"YubiKey disabled"];
        }
    }
}

-(bool)application:(NSApplication *)sender delegateHandlesKey:(NSString *)key {
    return [key isEqualToString:@"status"]; 
}

- (bool)status {
    return isEnabled;
}

- (IBAction)toggle:(id)sender {
    if (isEnabled == TRUE) {
        [self enableYubiKey:FALSE];
    } else {
        [self enableYubiKey:TRUE];
    }
}

- (IBAction)toggleSwitchOffDelay:(id)sender {
    [controller save:self];
}

- (IBAction)toggleLockWhenUnplugged:(id)sender {
    [controller save:self];
}

- (IBAction)toggleDisplayNotications:(id)sender {
    [controller save:self];
}

- (IBAction)toggleDisableSleepLock:(id)sender {
    [controller save:self];
}

- (IBAction)about:(id)sender {
    [[aboutwc window] makeKeyAndOrderFront:self];
    [[aboutwc window] setOrderedIndex:0];
    [NSApp activateIgnoringOtherApps:YES];
    [aboutwc showWindow:self];
}

- (IBAction)pref:(id)sender {
    [[prefwc window] makeKeyAndOrderFront:self];
    [[prefwc window] setOrderedIndex:0];
    [NSApp activateIgnoringOtherApps:YES];
    [prefwc showWindow:self];
}

- (IBAction)quit:(id)sender {
    [yk enable];
    [self notify:@"YubiKey enabled"];
    [reDisableTimer invalidate];
    reDisableTimer = nil;
    [[NSApplication sharedApplication] terminate:self];
}

- (void)lockComputer {
    NSAppleScript *lockScript = [[NSAppleScript alloc] initWithSource:@"activate application \"ScreenSaverEngine\""];
    [lockScript executeAndReturnError:nil];
}

@end
