#import <Foundation/Foundation.h>
#import <pwd.h>
#import <unistd.h>
#import <stdlib.h>
#import <string.h>

/// AppKit and macOS localization still read NSUserDefaults.standard, which for
/// this non-sandboxed build is ~/Library/Preferences/YapToText.plist. The user's
/// real settings live in the App Store container plist, so import that file
/// before AppKit restores windows or picks a language.
///
/// Isolated launches (`YAPTOTEXT_DATA_ROOT` / `--yap-data-root`) must not read
/// or write the real home preferences domain.

static BOOL YapIsIsolatedLaunch(void) {
    const char *env = getenv("YAPTOTEXT_DATA_ROOT");
    if (env && env[0] != '\0') {
        return YES;
    }
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    NSUInteger idx = [args indexOfObject:@"--yap-data-root"];
    return idx != NSNotFound && idx + 1 < args.count && args[idx + 1].length > 0;
}

static NSString *YapRealHome(void) {
    struct passwd *pw = getpwuid(getuid());
    if (pw && pw->pw_dir) {
        return [NSString stringWithUTF8String:pw->pw_dir];
    }
    return NSHomeDirectory();
}

static NSString *YapDataRoot(void) {
    const char *env = getenv("YAPTOTEXT_DATA_ROOT");
    if (env && env[0] != '\0') {
        return [NSString stringWithUTF8String:env];
    }
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    NSUInteger idx = [args indexOfObject:@"--yap-data-root"];
    if (idx != NSNotFound && idx + 1 < args.count && args[idx + 1].length > 0) {
        return args[idx + 1];
    }
    if (getenv("XCTestConfigurationFilePath") != NULL) {
        return [NSTemporaryDirectory() stringByAppendingPathComponent:
                [NSString stringWithFormat:@"YapToText-xctest-%d", NSProcessInfo.processInfo.processIdentifier]];
    }
    return [[YapRealHome() stringByAppendingPathComponent:@"Library/Containers/YapToText/Data"] copy];
}

static NSString *YapPreferencesPath(void) {
    return [[YapDataRoot() stringByAppendingPathComponent:@"Library/Preferences"]
            stringByAppendingPathComponent:@"YapToText.plist"];
}

static void YapImportPreferencesIntoStandardDefaults(void) {
    if (YapIsIsolatedLaunch() || getenv("XCTestConfigurationFilePath") != NULL) {
        return;
    }
    NSString *path = YapPreferencesPath();
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:path]) {
        return;
    }
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:path];
    if (plist == nil) {
        // The file exists but could not be parsed. Leave both the container
        // file and the process defaults untouched.
        return;
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"YapToText";
    [defaults removePersistentDomainForName:bundleID];
    [plist enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
        if ([key isKindOfClass:[NSString class]] && obj != nil) {
            [defaults setObject:obj forKey:key];
        }
    }];
    [defaults synchronize];
}

__attribute__((constructor))
static void YapBootstrapStorage(void) {
    @autoreleasepool {
        NSString *prefsDir = [YapDataRoot() stringByAppendingPathComponent:@"Library/Preferences"];
        [[NSFileManager defaultManager] createDirectoryAtPath:prefsDir
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:nil];
        YapImportPreferencesIntoStandardDefaults();
    }
}
