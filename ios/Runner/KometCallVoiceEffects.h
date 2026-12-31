#import <Flutter/Flutter.h>

@interface KometCallVoiceEffects : NSObject

+ (void)installOnMessenger:(NSObject<FlutterBinaryMessenger> *)messenger
    NS_SWIFT_NAME(install(on:));

@end
