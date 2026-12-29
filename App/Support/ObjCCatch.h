#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// AVFoundation meldet ungültige Fotoeinstellungen als Objective-C-Ausnahme. Swift kann sie nicht fangen,
/// die App würde abstürzen. Nur für einzelne, synchrone Aufrufe verwenden.
NSException *_Nullable SKCatch(void (NS_NOESCAPE ^block)(void));

NS_ASSUME_NONNULL_END
