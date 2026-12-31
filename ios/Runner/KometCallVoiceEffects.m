#import "KometCallVoiceEffects.h"
#import "KometCallVoiceDSP.h"
#import <flutter_webrtc/AudioManager.h>
#import <flutter_webrtc/AudioProcessingAdapter.h>
#import <os/lock.h>

@interface KometCallVoiceEffects () <ExternalAudioProcessingDelegate>
- (void)handleCall:(FlutterMethodCall *)call result:(FlutterResult)result;
@end

@implementation KometCallVoiceEffects {
    os_unfair_lock _lock;
    KometCallVoiceDSP _dsp;
    double _sampleRate;
    FlutterMethodChannel *_channel;
}

+ (instancetype)sharedInstance {
    static KometCallVoiceEffects *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [KometCallVoiceEffects new];
        [AudioManager.sharedInstance.capturePostProcessingAdapter addProcessing:instance];
    });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        KometCallVoiceDSPReset(&_dsp);
    }
    return self;
}

+ (void)installOnMessenger:(NSObject<FlutterBinaryMessenger> *)messenger {
    KometCallVoiceEffects *instance = self.sharedInstance;
    [instance->_channel setMethodCallHandler:nil];
    os_unfair_lock_lock(&instance->_lock);
    KometCallVoiceDSPReset(&instance->_dsp);
    instance->_sampleRate = 0;
    os_unfair_lock_unlock(&instance->_lock);

    instance->_channel = [FlutterMethodChannel
        methodChannelWithName:@"ru.komet.app/call_voice_effects"
              binaryMessenger:messenger];
    __weak KometCallVoiceEffects *weakInstance = instance;
    [instance->_channel setMethodCallHandler:^(FlutterMethodCall *call, FlutterResult result) {
        KometCallVoiceEffects *strongInstance = weakInstance;
        if (!strongInstance) {
            result(@NO);
            return;
        }
        [strongInstance handleCall:call result:result];
    }];
}

- (void)handleCall:(FlutterMethodCall *)call result:(FlutterResult)result {
    NSDictionary *arguments = [call.arguments isKindOfClass:NSDictionary.class]
        ? call.arguments : nil;
    NSNumber *leaseValue = [arguments[@"lease"] isKindOfClass:NSNumber.class]
        ? arguments[@"lease"] : nil;
    if (!leaseValue || leaseValue.longLongValue <= 0) {
        result(@NO);
        return;
    }
    NSUInteger lease = leaseValue.unsignedIntegerValue;
    NSString *preset = [arguments[@"preset"] isKindOfClass:NSString.class]
        ? arguments[@"preset"] : nil;
    BOOL succeeded = NO;
    os_unfair_lock_lock(&_lock);
    if ([call.method isEqualToString:@"begin"]) {
        succeeded = KometCallVoiceDSPBegin(&_dsp, lease);
    } else if ([call.method isEqualToString:@"select"]) {
        if ([preset isEqualToString:@"original"] || [preset isEqualToString:@"robot"]) {
            succeeded = KometCallVoiceDSPSelect(&_dsp, lease, [preset isEqualToString:@"robot"]);
        }
    } else if ([call.method isEqualToString:@"end"]) {
        succeeded = KometCallVoiceDSPEnd(&_dsp, lease);
    } else {
        os_unfair_lock_unlock(&_lock);
        result(FlutterMethodNotImplemented);
        return;
    }
    os_unfair_lock_unlock(&_lock);
    result(@(succeeded));
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz channels:(size_t)channels {
    os_unfair_lock_lock(&_lock);
    _sampleRate = sampleRateHz;
    KometCallVoiceDSPResetSignal(&_dsp);
    os_unfair_lock_unlock(&_lock);
}

- (void)audioProcessingProcess:(RTC_OBJC_TYPE(RTCAudioBuffer) *)audioBuffer {
    os_unfair_lock_lock(&_lock);
    if (_dsp.activeLease != 0 && (_dsp.enabled || _dsp.mix > 0) &&
        audioBuffer.channels > 0 && audioBuffer.channels <= 8) {
        float *planes[8];
        BOOL valid = YES;
        for (size_t channel = 0; channel < audioBuffer.channels; ++channel) {
            planes[channel] = [audioBuffer rawBufferForChannel:channel];
            if (!planes[channel]) {
                valid = NO;
                break;
            }
        }
        if (valid) {
            double sampleRate = _sampleRate > 0 ? _sampleRate : audioBuffer.frames * 100.0;
            KometCallVoiceDSPProcess(&_dsp, planes, audioBuffer.channels, audioBuffer.frames, sampleRate);
        }
    }
    os_unfair_lock_unlock(&_lock);
}

- (void)audioProcessingRelease {
    os_unfair_lock_lock(&_lock);
    _sampleRate = 0;
    KometCallVoiceDSPResetSignal(&_dsp);
    os_unfair_lock_unlock(&_lock);
}

@end
