#import <AppKit/AppKit.h>

@interface NSSound (AlertType)
+ (void)_setAlertType:(NSUInteger)type;
@end

/// Turns the alert sound off in the process that runs the tests, before the first of them starts. AppKit beeps
/// when a search finds nothing or a replacement is refused, and the tests do that on purpose, hundreds of times.
/// The sounds of other apps stay as they are.
///
/// There is no public way to do this for one process: `NSBeep` always plays through a system service. If the
/// method is gone one day, the tests beep again and nothing else changes.
__attribute__((constructor)) static void silenceAlerts(void) {
    if ([NSSound respondsToSelector:@selector(_setAlertType:)]) [NSSound _setAlertType:0];
}
