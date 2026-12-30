#import <AVFAudio/AVFAudio.h>

NS_ASSUME_NONNULL_BEGIN

@interface AVAudioPlayerNode (StartPlaying)

/// `play`, but with a failure returned as an error.
///
/// `play` raises an Objective-C exception when the output device does not start
/// ("player did not see an IO cycle.", after about five seconds) or when the
/// player is not connected. So does its macOS 27 replacement,
/// `playAndReturnError:`, at least for a player without an engine. Swift cannot
/// catch an exception. Raised inside a main-actor task, it also leaves the Swift runtime's record of the current executor pointing
/// at a dead stack frame, and the app crashes later in unrelated code. Off the
/// main thread it ends the app at once.
///
/// This is Objective-C so that no Swift frame lies between the exception and
/// the code that catches it.
- (BOOL)startPlayingAndReturnError:(NSError **)error NS_SWIFT_NAME(startPlaying());

@end

NS_ASSUME_NONNULL_END
