#import <AppKit/AppKit.h>
#import <MetalKit/MetalKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "MN1.h"
#import "Renderer.h"
#import "probe.h"
#include <errno.h>

extern int MN1ExtendOutput(uint32_t *display_id);

static const unsigned modes[] = {MN1Stereo, MN1StereoLabels, MN1Mono, MN1SideBySide, MN1SideBySideLabels};
static const unsigned verification[] = {MN1Mono, MN1SideBySide, MN1SideBySideLabels, MN1Stereo, MN1StereoLabels};

static NSScreen *screenForID(CGDirectDisplayID display) {
    for (NSScreen *screen in NSScreen.screens)
        if ([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == display) return screen;
    return nil;
}

static BOOL sessionLocked(void) {
    NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    return [session[@"CGSSessionScreenIsLocked"] boolValue];
}

@interface AppController : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property BOOL verify;
@property BOOL holdPattern;
@property unsigned diagnosticMode;
@property int result;
@end

@implementation AppController {
    NSWindow *_control, *_output;
    NSTextField *_videoStatus, *_usbStatus;
    NSSlider *_distance, *_phase;
    NSTextField *_distanceLabel, *_phaseLabel, *_guide;
    NSButton *_swap;
    NSButton *_follow;
    NSTextField *_sensorStatus;
    MN1Tracking *_tracking;
    NSSegmentedControl *_modes;
    NSButton *_retry, *_open, *_demo;
    CGDirectDisplayID _display;
    MN1Renderer *_renderer;
    MTKView *_view;
    NSTimer *_timer, *_retryTimer;
    double _started;
    NSUInteger _replyBytes;
    uint64_t _lastStage;
    NSUInteger _stage;
    BOOL _probing, _connecting;
}

- (void)buildMenu {
    NSMenu *bar = [NSMenu new];
    NSMenuItem *app = [bar addItemWithTitle:@"" action:nil keyEquivalent:@""];
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"操作パネル" action:@selector(showControl:) keyEquivalent:@"1"].target = self;
    [menu addItemWithTitle:@"SBS画像を開く…" action:@selector(openImage:) keyEquivalent:@"o"].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"ELF-MN1 を終了" action:@selector(terminate:) keyEquivalent:@"q"];
    app.submenu = menu;
    NSApp.mainMenu = bar;
}

- (void)buildControl {
    _control = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,510,360)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    _control.title = @"ELF-MN1";
    _control.releasedWhenClosed = NO;
    _control.delegate = self;
    _videoStatus = [NSTextField wrappingLabelWithString:@"映像出力を確認中…"];
    _usbStatus = [NSTextField wrappingLabelWithString:@"USBを確認中…"];
    _usbStatus.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    _usbStatus.textColor = NSColor.secondaryLabelColor;
    _modes = [NSSegmentedControl segmentedControlWithLabels:@[@"裸眼3D", @"3D位置合わせ", @"単眼", @"SBS", @"SBS識別"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(changeMode:)];
    _modes.selectedSegment = 0;
    _distanceLabel = [NSTextField labelWithString:@""];
    _phaseLabel = [NSTextField labelWithString:@""];
    NSUserDefaults *settings = NSUserDefaults.standardUserDefaults;
    _tracking=[MN1Tracking new];
    _follow=[NSButton checkboxWithTitle:@"顔に追従" target:self action:@selector(updateTracking:)];
    _follow.state=[settings boolForKey:@"ManualViewOnly"] ? NSControlStateValueOff : NSControlStateValueOn;
    _sensorStatus=[NSTextField labelWithString:@"ELF センサーを確認中…"];
    _sensorStatus.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    [_sensorStatus.widthAnchor constraintEqualToConstant:363].active=YES;
    NSStackView *sensorRow=[NSStackView stackViewWithViews:@[_follow,_sensorStatus]];
    NSInteger cm = [settings integerForKey:@"ViewingDistanceCM"];
    NSInteger offset = [settings integerForKey:@"LensPhasePercent"];
    if (cm < 25 || cm > 80) cm = MN1DefaultDistanceMM/10;
    if (offset < -50 || offset > 50) offset = 0;
    _distance = [NSSlider sliderWithValue:cm minValue:25 maxValue:80 target:self action:@selector(adjust:)];
    _phase = [NSSlider sliderWithValue:offset minValue:-50 maxValue:50 target:self action:@selector(adjust:)];
    [_distance setAccessibilityLabel:@"視聴距離（cm）"];
    [_phase setAccessibilityLabel:@"左右の見える位置"];
    _swap = [NSButton checkboxWithTitle:@"左右を交換" target:self action:@selector(adjust:)];
    _swap.state = [settings boolForKey:@"SwapEyes"] ? NSControlStateValueOn : NSControlStateValueOff;
    NSButton *reset = [NSButton buttonWithTitle:@"初期位置" target:self action:@selector(resetOptics:)];
    for (NSTextField *label in @[_distanceLabel, _phaseLabel]) {
        label.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
        [label.widthAnchor constraintEqualToConstant:118].active = YES;
    }
    for (NSSlider *slider in @[_distance, _phase]) {
        [slider.widthAnchor constraintEqualToConstant:210].active = YES;
        slider.continuous = YES;
    }
    NSStackView *distanceRow = [NSStackView stackViewWithViews:@[_distanceLabel,_distance,reset]];
    NSStackView *phaseRow = [NSStackView stackViewWithViews:@[_phaseLabel,_phase,_swap]];
    _guide = [NSTextField wrappingLabelWithString:@"「3D位置合わせ」で左目に赤い L、右目に青い R が見えるよう調整し、「裸眼3D」に戻します。追従中に顔を見失うと視差が弱まります。固定視点で見るには「顔に追従」を外します。"];
    _guide.font = [NSFont systemFontOfSize:12];
    _guide.textColor = NSColor.secondaryLabelColor;
    [_guide.widthAnchor constraintEqualToConstant:458].active = YES;
    [self adjust:nil];
    _open = [NSButton buttonWithTitle:@"SBS画像を開く…" target:self action:@selector(openImage:)];
    _demo = [NSButton buttonWithTitle:@"デモに戻す" target:self action:@selector(showDemo:)];
    _retry = [NSButton buttonWithTitle:@"再接続" target:self action:@selector(reconnect:)];
    NSStackView *actions = [NSStackView stackViewWithViews:@[_open, _demo, _retry]];
    actions.spacing = 8;
    NSStackView *stack = [NSStackView stackViewWithViews:@[_videoStatus,_usbStatus,_modes,sensorRow,distanceRow,phaseRow,_guide,actions]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_control.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:_control.contentView.leadingAnchor constant:20],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:_control.contentView.trailingAnchor constant:-20],
        [stack.centerYAnchor constraintEqualToAnchor:_control.contentView.centerYAnchor],
        [_videoStatus.widthAnchor constraintLessThanOrEqualToConstant:470],
        [_usbStatus.widthAnchor constraintLessThanOrEqualToConstant:470]
    ]];
    [_control center];
    [_control makeKeyAndOrderFront:nil];
}

- (void)stopOutput {
    [_tracking stop];
    _sensorStatus.stringValue=@"映像出力を待っています";
    [_timer invalidate]; _timer = nil;
    _view.paused = YES;
    _view.delegate = nil;
    [_output orderOut:nil];
    [_output close];
    _output = nil; _view = nil; _renderer = nil; _display = 0;
    _open.enabled = _demo.enabled = _modes.enabled = NO;
}

- (void)failure:(NSString *)message {
    [self stopOutput];
    _videoStatus.stringValue = message;
    if (self.verify) {
        fprintf(stderr, "%s\n", message.UTF8String);
        exit(EXIT_FAILURE);
    }
}

- (void)updateTracking:(id)sender {
    if (!_tracking) return;
    BOOL enabled=_follow.state==NSControlStateValueOn;
    if (sender) [NSUserDefaults.standardUserDefaults setBool:!enabled forKey:@"ManualViewOnly"];
    _renderer.follows=enabled;
    [_tracking stop];
    _sensorStatus.stringValue=enabled ? @"センサーを確認中…" : @"固定視点";
    if (enabled && _output && !_probing && _replyBytes) [_tracking start];
}

- (BOOL)refreshTracking {
    if (!_tracking || _follow.state!=NSControlStateValueOn) return NO;
    MN1TrackingState s=_tracking.state;
    BOOL current=mn1_pose_is_current(&s.pose,mn1_now());
    if (!_replyBytes && !_probing) _sensorStatus.stringValue=@"USB 未確認";
    else if (s.error==-ETIMEDOUT) _sensorStatus.stringValue=@"受信停止　再試行中。続く場合は本体の電源を入れ直してください";
    else if (s.error) _sensorStatus.stringValue=s.error==-EBUSY ? @"センサー使用中　再試行しています" :
        @"センサーの再接続を待っています";
    else if (current) _sensorStatus.stringValue=[NSString stringWithFormat:
        @"追従中　横 %+.0f  縦 %+.0f  距離 %.0f mm　%.0f Hz",s.pose.head.x,s.pose.head.y,s.pose.head.z,s.rate];
    else if (s.unrecognized) _sensorStatus.stringValue=@"位置を判定できません";
    else if (s.rate>0) _sensorStatus.stringValue=[NSString stringWithFormat:@"顔を待っています　ELF センサー %.0f Hz",s.rate];
    else _sensorStatus.stringValue=@"センサーを確認中…";
    return current;
}

- (void)probe {
    if (_probing) return;
    _probing = YES;
    _retry.enabled = NO;
    _replyBytes = 0;
    _usbStatus.stringValue = @"USB応答を待っています…";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSError *error = nil;
        NSData *reply = MN1ProbeReply(&error);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_probing = NO;
            self->_retry.enabled = YES;
            self->_replyBytes = reply.length;
            if (!reply) {
                self->_usbStatus.stringValue = [NSString stringWithFormat:@"USB IF1　%@", error.localizedDescription];
                if (self.verify) [self failure:self->_usbStatus.stringValue ?: error.localizedDescription];
                return;
            }
            self->_usbStatus.stringValue = @"USB　ELF-MN1 接続済み";
            [self updateTracking:nil];
            if (self.verify) printf("USB IF1 ELF-MN1 verified (%lu bytes)\n",(unsigned long)reply.length);
        });
    });
}

- (void)tick:(NSTimer *)timer {
    if (!CGDisplayIsActive(_display) || CGDisplayIsInMirrorSet(_display) ||
        [_output.screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] != _display) {
        if (self.verify) fprintf(stderr,"target=%u active=%u mirror=%u windowScreen=%u frame=%s\n",
            _display, CGDisplayIsActive(_display), CGDisplayIsInMirrorSet(_display),
            [_output.screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue],
            NSStringFromRect(_output.frame).UTF8String);
        [self failure:@"映像出力が切断されました。接続後に「再接続」を押してください。"];
        return;
    }
    if (_renderer.gpuError) { [self failure:_renderer.gpuError]; return; }
    uint64_t count = _renderer.presented;
    if (count) {
        CGSize size = _view.drawableSize;
        BOOL stereo = _renderer.mode == MN1Stereo || _renderer.mode == MN1StereoLabels;
        if (stereo && (size.width != 3840 || size.height != 2160)) {
            [self failure:@"裸眼3Dには SR Display MN への 3840 × 2160 出力が必要です。"];
            return;
        }
        BOOL follow=[self refreshTracking];
        _videoStatus.stringValue = [NSString stringWithFormat:@"SR Display MN　%.0f × %.0f px　%@",size.width,size.height,
                                    stereo ? (follow ? @"顔追従 3D" :
                                        _follow.state==NSControlStateValueOn ?
                                        (_renderer.mode==MN1StereoLabels ? @"位置合わせ" : @"顔を待機中") :
                                        @"固定視点 3D") : @"表示中"];
        if (self.verify && count >= _lastStage + 30) {
            printf("display=%u drawable=%.0fx%.0f mode=%u presented=%llu\n",_display,size.width,size.height,
                   _renderer.mode,count);
            BOOL last = self.diagnosticMode || _stage+1 == sizeof(verification)/sizeof(verification[0]);
            if (last && _replyBytes &&
                !CGDisplayIsAsleep(_display) && !sessionLocked()) {
                puts("session=unlocked");
                if (self.holdPattern) {
                    [timer invalidate];
                    puts("Holding the selected pattern on the Sony display for 180 seconds.");
                    fflush(stdout);
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 180 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                        [self stopOutput];
                        exit(EXIT_SUCCESS);
                    });
                    return;
                }
                [self stopOutput];
                exit(EXIT_SUCCESS);
            } else if (!last) {
                _lastStage = count;
                _renderer.mode = verification[++_stage];
            }
        }
    }
    if (self.verify && NSProcessInfo.processInfo.systemUptime - _started > 15)
        [self failure:@"USB応答と実画面へのフレーム提示を両方確認できませんでした。画面のロックと電源を確認してください。"];
}

- (void)reconnect:(id)sender {
    (void)sender;
    if (_connecting) return;
    [_retryTimer invalidate]; _retryTimer = nil;
    _connecting = YES;
    [self stopOutput];
    [self probe];
    uint32_t target = 0;
    int result = mn1_prepare_display(&target);
    if (result == -ENXIO) result = MN1ExtendOutput(&target);
    _connecting = NO;
    if (result) {
        NSString *message = result == -ENODEV ? @"ELF-MN1のUSB端子が見つかりません。" :
            @"映像出力を開けません。SR Display MNを拡張ディスプレイにして「再接続」を押してください。";
        [self failure:[NSString stringWithFormat:@"%@ (%s)",message,strerror(-result)]];
        return;
    }
    NSScreen *screen = screenForID(target);
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!screen || !device) { [self failure:@"Sony画面またはMetalを利用できません。"]; return; }
    _display = target;
    NSRect local = (NSRect){NSZeroPoint, screen.frame.size};
    _output = [[NSWindow alloc] initWithContentRect:local styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO screen:screen];
    _output.releasedWhenClosed = NO;
    _output.backgroundColor = NSColor.blackColor;
    _output.opaque = YES;
    _output.hasShadow = NO;
    _output.ignoresMouseEvents = YES;
    _output.level = NSMainMenuWindowLevel + 1;
    _output.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary;
    [_output setFrame:screen.frame display:NO];
    _view = [[MTKView alloc] initWithFrame:local device:device];
    _view.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
    _view.preferredFramesPerSecond = 60;
    _view.autoResizeDrawable = YES;
    NSError *error = nil;
    _renderer = [[MN1Renderer alloc] initWithView:_view display:target error:&error];
    if (!_renderer) { [self failure:error.localizedDescription ?: @"Metalレンダラーの作成に失敗しました。"]; return; }
    _renderer.tracking=_tracking;
    _renderer.follows=_follow.state==NSControlStateValueOn;
    _stage = 0;
    if (self.verify) _renderer.mode = self.diagnosticMode ?: verification[0];
    else {
        [self changeMode:nil];
        [self adjust:nil];
    }
    _view.delegate = _renderer;
    _output.contentView = _view;
    [_output orderFrontRegardless];
    if (self.verify) printf("target=%u name=%s screenFrame=%s windowFrame=%s\n",target,
        screen.localizedName.UTF8String, NSStringFromRect(screen.frame).UTF8String,
        NSStringFromRect(_output.frame).UTF8String);
    _started = NSProcessInfo.processInfo.systemUptime;
    _lastStage = 0;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.20 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    _open.enabled = _demo.enabled = _modes.enabled = YES;
    _videoStatus.stringValue = @"SR Display MN　最初のフレームを待っています…";
}

- (void)retryAfterWake:(NSNotification *)notification {
    (void)notification;
    if (self.verify || _connecting || _output || _retryTimer) return;
    _retryTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        self->_retryTimer = nil;
        if (!self->_output && !sessionLocked()) [self reconnect:nil];
    }];
}

- (void)applicationDidChangeScreenParameters:(NSNotification *)notification {
    (void)notification;
    if (_output && !_connecting) {
        NSScreen *screen = screenForID(_display);
        if (!screen || CGDisplayIsInMirrorSet(_display)) {
            [self failure:@"Sony画面への出力が終了しました。接続後に「再接続」を押してください。"];
        } else {
            [_output setFrame:screen.frame display:YES];
        }
    }
    if (!_output) [self retryAfterWake:notification];
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    (void)note;
    [self buildMenu];
    if (!self.verify) {
        [self buildControl];
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(retryAfterWake:)
            name:NSWorkspaceScreensDidWakeNotification object:nil];
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(retryAfterWake:)
            name:NSWorkspaceSessionDidBecomeActiveNotification object:nil];
    }
    [self reconnect:nil];
}
- (void)showControl:(id)sender {
    (void)sender;
    [_control makeKeyAndOrderFront:nil];
    if (!_output) [self retryAfterWake:nil];
}
- (void)changeMode:(id)sender {
    (void)sender;
    _renderer.mode = modes[_modes.selectedSegment];
}
- (void)adjust:(id)sender {
    int distance = (int)lround(_distance.doubleValue);
    int phase = (int)lround(_phase.doubleValue);
    _distanceLabel.stringValue = [NSString stringWithFormat:@"視聴距離　%d cm",distance];
    _phaseLabel.stringValue = [NSString stringWithFormat:@"左右位置　%+d",phase];
    _renderer.distanceMM = distance*10;
    _renderer.phase = phase*0.01f + (_swap.state == NSControlStateValueOn ? 0.5f : 0);
    if (sender) {
        NSUserDefaults *settings = NSUserDefaults.standardUserDefaults;
        [settings setInteger:distance forKey:@"ViewingDistanceCM"];
        [settings setInteger:phase forKey:@"LensPhasePercent"];
        [settings setBool:_swap.state == NSControlStateValueOn forKey:@"SwapEyes"];
    }
}
- (void)resetOptics:(id)sender {
    _distance.doubleValue = MN1DefaultDistanceMM/10;
    _phase.doubleValue = 0;
    _swap.state = NSControlStateValueOff;
    [self adjust:sender];
}
- (void)showDemo:(id)sender { (void)sender; [_renderer showDemo]; }
- (void)openImage:(id)sender {
    (void)sender;
    if (!_renderer || !_control) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[UTTypePNG, UTTypeJPEG, UTTypeTIFF];
    panel.message = @"左目・右目の順に横に並べた画像を選択してください。";
    [panel beginSheetModalForWindow:_control completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK || !self->_renderer) return;
        NSError *error = nil;
        if (![self->_renderer loadStereoImage:panel.URL error:&error]) {
            [self->_control presentError:error]; return;
        }
        self->_modes.selectedSegment = 0;
        [self changeMode:nil];
    }];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender; (void)flag; [self showControl:nil]; return YES;
}
- (void)windowWillClose:(NSNotification *)note { if (note.object == _control) [NSApp terminate:nil]; }
- (void)applicationWillTerminate:(NSNotification *)note {
    (void)note;
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [_retryTimer invalidate];
    [self stopOutput];
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        AppController *delegate = [AppController new];
        if (argc == 3 && strcmp(argv[1],"--pattern") == 0) {
            if (strcmp(argv[2],"map") == 0) delegate.diagnosticMode = MN1SignalMap;
            else if (strcmp(argv[2],"stripes") == 0) delegate.diagnosticMode = MN1Stripes;
            else if (strcmp(argv[2],"border") == 0) delegate.diagnosticMode = MN1Border;
            else if (strcmp(argv[2],"channels") == 0) delegate.diagnosticMode = MN1Channels;
            else if (strcmp(argv[2],"channels-reversed") == 0) delegate.diagnosticMode = MN1ChannelsReversed;
            else if (strcmp(argv[2],"stereo") == 0) delegate.diagnosticMode = MN1Stereo;
            else if (strcmp(argv[2],"eyes") == 0) delegate.diagnosticMode = MN1StereoLabels;
            else { fprintf(stderr, "Expected --pattern map, stripes, border, channels, channels-reversed, stereo or eyes\n"); return 2; }
        }
        delegate.holdPattern = delegate.diagnosticMode ||
            (argc == 3 && strcmp(argv[1],"--verify") == 0 && strcmp(argv[2],"--hold") == 0);
        delegate.verify = delegate.holdPattern || (argc == 2 && strcmp(argv[1],"--verify") == 0);
        delegate.result = delegate.verify ? 1 : 0;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:delegate.verify ? NSApplicationActivationPolicyAccessory : NSApplicationActivationPolicyRegular];
        NSApp.delegate = delegate;
        [NSApp run];
        return delegate.result;
    }
}
