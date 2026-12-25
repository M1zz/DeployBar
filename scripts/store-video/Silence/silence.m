// 녹화하는 앱에만 끼운다(DYLD_INSERT_LIBRARIES). 앱은 그대로 연주하고, 스피커로 가기 직전에 0 으로 지운다.
// 멈추게 하지 않는 까닭: 메트로놈처럼 소리의 시계로 화면을 움직이는 앱이 있다.
@import AVFoundation;
@import AudioToolbox;
@import CoreHaptics;
@import UserNotifications;
@import UIKit;
@import ObjectiveC;

static void note(const char *what) {
    const char *path = getenv("SILENCE_LOG");
    if (!path) return;
    FILE *f = fopen(path, "a");
    if (f) { fprintf(f, "%s\n", what); fclose(f); }
}

static OSStatus zero(void *ref, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *ts, UInt32 bus, UInt32 frames, AudioBufferList *io) {
    static bool heard;            // 진짜 소리가 이 자리를 지나갔고 지웠다는 증거
    if ((*flags & kAudioUnitRenderAction_PostRender) && bus == 0 && io)
        for (UInt32 i = 0; i < io->mNumberBuffers; i++) {
            char *data = io->mBuffers[i].mData;
            if (!data) continue;
            for (UInt32 b = 0; !heard && b < io->mBuffers[i].mDataByteSize; b++)
                if (data[b]) { heard = true; dispatch_async(dispatch_get_global_queue(0, 0), ^{ note("erased"); }); }
            memset(data, 0, io->mBuffers[i].mDataByteSize);
        }
    return noErr;
}

static OSStatus my_start(AudioUnit unit) {
    AudioUnitRemoveRenderNotify(unit, zero, NULL);
    note(AudioUnitAddRenderNotify(unit, zero, NULL) == noErr ? "unit" : "unit-failed");
    return AudioOutputUnitStart(unit);
}
static OSStatus my_queue(AudioQueueRef q, const AudioTimeStamp *t) {
    AudioQueueSetParameter(q, kAudioQueueParam_Volume, 0);
    note("queue");
    return AudioQueueStart(q, t);
}
static OSStatus my_queue_param(AudioQueueRef q, AudioQueueParameterID p, AudioQueueParameterValue v) {
    return AudioQueueSetParameter(q, p, p == kAudioQueueParam_Volume ? 0 : v);
}
static void my_system(SystemSoundID s) { note("system"); }
static void my_system_done(SystemSoundID s, void (^done)(void)) { note("system"); if (done) dispatch_async(dispatch_get_main_queue(), done); }

#define SWAP(new, old) __attribute__((used, section("__DATA,__interpose"))) static struct { const void *n, *o; } swap_##old = { (const void *)new, (const void *)old }
SWAP(my_start, AudioOutputUnitStart);
SWAP(my_queue, AudioQueueStart);
SWAP(my_queue_param, AudioQueueSetParameter);
SWAP(my_system, AudioServicesPlaySystemSound);
SWAP(my_system, AudioServicesPlayAlertSound);
SWAP(my_system_done, AudioServicesPlaySystemSoundWithCompletion);
SWAP(my_system_done, AudioServicesPlayAlertSoundWithCompletion);

// 시스템 라이브러리 안에서 서로 부르는 길은 위의 바꿔치기를 지나지 않는다 → 앱이 부르는 Objective-C 문을 막는다.
static void swap(Class c, SEL sel, id (^make)(IMP old)) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) return;
    IMP old = method_getImplementation(m);
    IMP now = imp_implementationWithBlock(make(old));
    if (!class_addMethod(c, sel, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
}

static void hush(AVAudioEngine *e) {
    AudioUnit unit = e.outputNode.audioUnit;
    AudioUnitRemoveRenderNotify(unit, zero, NULL);
    note(unit && AudioUnitAddRenderNotify(unit, zero, NULL) == noErr ? "engine" : "unit-failed");
}

__attribute__((constructor)) static void setup(void) {
    note("loaded");
    swap(AVAudioEngine.class, @selector(startAndReturnError:), ^id(IMP old) {
        return ^BOOL(AVAudioEngine *e, NSError **err) { hush(e); return ((BOOL (*)(id, SEL, NSError **))old)(e, @selector(startAndReturnError:), err); };
    });
    // 시작 전 준비만으로도 출력이 열린다 → 거기서부터 막는다
    swap(AVAudioEngine.class, @selector(prepare), ^id(IMP old) {
        return ^(AVAudioEngine *e) { hush(e); ((void (*)(id, SEL))old)(e, @selector(prepare)); };
    });
    swap(AVAudioEngine.class, @selector(mainMixerNode), ^id(IMP old) {
        return ^id(AVAudioEngine *e) { id node = ((id (*)(id, SEL))old)(e, @selector(mainMixerNode)); hush(e); return node; };
    });
    // 마이크 자리(inputNode)를 건드리기만 해도 출력까지 함께 열린다 (코레아나비의 안내 방송 듣기)
    swap(AVAudioEngine.class, @selector(inputNode), ^id(IMP old) {
        return ^id(AVAudioEngine *e) { hush(e); return ((id (*)(id, SEL))old)(e, @selector(inputNode)); };
    });
    for (NSString *name in @[@"play", @"prepareToPlay"]) {
        SEL sel = NSSelectorFromString(name);
        swap(AVAudioPlayer.class, sel, ^id(IMP old) {
            return ^BOOL(AVAudioPlayer *p) { p.volume = 0; note("audioplayer"); return ((BOOL (*)(id, SEL))old)(p, sel); };
        });
    }
    swap(AVAudioPlayer.class, @selector(playAtTime:), ^id(IMP old) {
        return ^BOOL(AVAudioPlayer *p, NSTimeInterval t) { p.volume = 0; note("audioplayer"); return ((BOOL (*)(id, SEL, NSTimeInterval))old)(p, @selector(playAtTime:), t); };
    });
    swap(AVAudioPlayer.class, @selector(setVolume:), ^id(IMP old) {
        return ^(AVAudioPlayer *p, float v) { ((void (*)(id, SEL, float))old)(p, @selector(setVolume:), 0); };
    });
    swap(AVAudioPlayer.class, @selector(setVolume:fadeDuration:), ^id(IMP old) {
        return ^(AVAudioPlayer *p, float v, NSTimeInterval d) { ((void (*)(id, SEL, float, NSTimeInterval))old)(p, @selector(setVolume:fadeDuration:), 0, d); };
    });
    swap(AVSpeechSynthesizer.class, @selector(speakUtterance:), ^id(IMP old) {
        return ^(AVSpeechSynthesizer *y, AVSpeechUtterance *u) { u.volume = 0; note("speech"); ((void (*)(id, SEL, id))old)(y, @selector(speakUtterance:), u); };
    });
    // 후원 부탁 카드(LeeoKit)는 "다시 보지 않기" 를 고른 것으로 한다
    swap(NSUserDefaults.class, @selector(boolForKey:), ^id(IMP old) {
        return ^BOOL(NSUserDefaults *d, NSString *key) { return [key hasPrefix:@"leeo.tips.ask.never."] || ((BOOL (*)(id, SEL, id))old)(d, @selector(boolForKey:), key); };
    });
    // 알림 허용 창이 장면을 덮지 않게, 묻지 않고 허용했다고 답한다 (simctl privacy 는 알림을 모른다)
    swap(UNUserNotificationCenter.class, @selector(requestAuthorizationWithOptions:completionHandler:), ^id(IMP old) {
        return ^(UNUserNotificationCenter *c, UNAuthorizationOptions o, void (^done)(BOOL, NSError *)) { if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(YES, nil); }); };
    });
    // 시뮬레이터에서는 진동 엔진도 스피커를 연다
    for (NSString *name in @[@"startAndReturnError:", @"createPlayerWithPattern:error:", @"startWithCompletionHandler:"]) {
        SEL sel = NSSelectorFromString(name);
        if ([name hasPrefix:@"create"])
            swap(CHHapticEngine.class, sel, ^id(IMP old) { return ^id(CHHapticEngine *e, id p, NSError **err) { e.isMutedForAudio = YES; note("haptic"); return ((id (*)(id, SEL, id, NSError **))old)(e, sel, p, err); }; });
        else if ([name hasPrefix:@"startAnd"])
            swap(CHHapticEngine.class, sel, ^id(IMP old) { return ^BOOL(CHHapticEngine *e, NSError **err) { e.isMutedForAudio = YES; note("haptic"); return ((BOOL (*)(id, SEL, NSError **))old)(e, sel, err); }; });
        else
            swap(CHHapticEngine.class, sel, ^id(IMP old) { return ^(CHHapticEngine *e, id done) { e.isMutedForAudio = YES; note("haptic"); ((void (*)(id, SEL, id))old)(e, sel, done); }; });
    }
    // 손끝 진동(UIFeedbackGenerator)도 같은 길로 스피커를 연다. 영상에는 안 보이니 울리지 않는다
    NSDictionary *taps = @{ @"UIFeedbackGenerator": @[@"prepare"], @"UIImpactFeedbackGenerator": @[@"prepare", @"impactOccurred", @"impactOccurredAtLocation:"],
        @"UISelectionFeedbackGenerator": @[@"prepare", @"selectionChanged", @"selectionChangedAtLocation:"], @"UINotificationFeedbackGenerator": @[@"prepare"] };
    for (NSString *c in taps) for (NSString *name in taps[c])
        swap(NSClassFromString(c), NSSelectorFromString(name), ^id(IMP old) { return ^(id g) {}; });
    swap(UIImpactFeedbackGenerator.class, @selector(impactOccurredWithIntensity:), ^id(IMP old) { return ^(id g, CGFloat i) {}; });
    swap(UINotificationFeedbackGenerator.class, @selector(notificationOccurred:), ^id(IMP old) { return ^(id g, NSInteger t) {}; });
    swap(AVPlayer.class, @selector(play), ^id(IMP old) {
        return ^(AVPlayer *p) { p.muted = YES; note("player"); ((void (*)(id, SEL))old)(p, @selector(play)); };
    });
    swap(AVPlayer.class, @selector(setRate:), ^id(IMP old) {
        return ^(AVPlayer *p, float r) { p.muted = YES; note("player"); ((void (*)(id, SEL, float))old)(p, @selector(setRate:), r); };
    });
    swap(AVPlayer.class, @selector(setMuted:), ^id(IMP old) {
        return ^(AVPlayer *p, BOOL m) { ((void (*)(id, SEL, BOOL))old)(p, @selector(setMuted:), YES); };
    });
}
