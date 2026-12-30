#import "AVAudioPlayerNode+StartPlaying.h"

@implementation AVAudioPlayerNode (StartPlaying)

- (BOOL)startPlayingAndReturnError:(NSError **)error {
  @try {
    [self play];
    return YES;
  } @catch (NSException *exception) {
    if (error) {
      *error = [NSError errorWithDomain:exception.name
                                   code:-1
                               userInfo:@{NSLocalizedDescriptionKey : exception.reason ?: exception.name}];
    }
    return NO;
  }
}

@end
