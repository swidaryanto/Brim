// Now Playing reader for Brim.
//
// Recent macOS only shares Now Playing details (title, artist, artwork,
// position) with Apple's own programs. /usr/bin/perl is one of them, so
// Brim runs `perl nowplaying.pl <this library>`; the script loads this
// library and calls brim_stream, which prints one JSON line to stdout
// every time the song or play state changes. Nothing is stored or sent
// anywhere else. Commands come back on stdin, one per line: toggle, next,
// previous, or "seek <seconds>". Exits when Brim exits.
#import <Foundation/Foundation.h>
#import <dlfcn.h>

typedef void (*GetInfo)(dispatch_queue_t, void (^)(NSDictionary *));
typedef void (*Register)(dispatch_queue_t);
typedef Boolean (*SendCommand)(int, CFDictionaryRef);
typedef void (*SetElapsed)(double);

static GetInfo getInfo;
static NSString *lastArtwork;

static void emit(void) {
    getInfo(dispatch_get_main_queue(), ^(NSDictionary *info) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        NSString *title = info[@"kMRMediaRemoteNowPlayingInfoTitle"];
        if (title.length) {
            out[@"title"] = title;
            if (info[@"kMRMediaRemoteNowPlayingInfoArtist"]) out[@"artist"] = info[@"kMRMediaRemoteNowPlayingInfoArtist"];
            if (info[@"kMRMediaRemoteNowPlayingInfoAlbum"]) out[@"album"] = info[@"kMRMediaRemoteNowPlayingInfoAlbum"];
            if (info[@"kMRMediaRemoteNowPlayingInfoDuration"]) out[@"duration"] = info[@"kMRMediaRemoteNowPlayingInfoDuration"];
            if (info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"]) out[@"elapsed"] = info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"];
            out[@"rate"] = info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] ?: @0;
            NSDate *stamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
            if ([stamp isKindOfClass:NSDate.class]) out[@"timestamp"] = @(stamp.timeIntervalSince1970);
            // Artwork only when it changes, to keep lines short.
            NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
            if ([art isKindOfClass:NSData.class] && art.length) {
                NSString *key = [NSString stringWithFormat:@"%@|%@|%lu", title, info[@"kMRMediaRemoteNowPlayingInfoArtworkIdentifier"] ?: @"", (unsigned long)art.length];
                if (![key isEqualToString:lastArtwork]) {
                    lastArtwork = key;
                    out[@"artwork"] = [art base64EncodedStringWithOptions:0];
                }
            }
        } else {
            lastArtwork = nil;
        }
        NSData *json = [NSJSONSerialization dataWithJSONObject:out options:0 error:nil];
        if (!json) return;
        fwrite(json.bytes, 1, json.length, stdout);
        fputc('\n', stdout);
        fflush(stdout);
    });
}

// Called by perl as an XSUB; the perl arguments are ignored. Never returns.
void brim_stream(void *interpreter, void *cv) {
    void *media = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    getInfo = media ? (GetInfo)dlsym(media, "MRMediaRemoteGetNowPlayingInfo") : NULL;
    Register registerForChanges = media ? (Register)dlsym(media, "MRMediaRemoteRegisterForNowPlayingNotifications") : NULL;
    if (!getInfo || !registerForChanges) exit(2);
    registerForChanges(dispatch_get_main_queue());
    for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *note) { emit(); }];
    }
    SendCommand send = (SendCommand)dlsym(media, "MRMediaRemoteSendCommand");
    SetElapsed seek = (SetElapsed)dlsym(media, "MRMediaRemoteSetElapsedTime");
    // MediaRemote command numbers: 2 toggle play/pause, 4 next, 5 previous.
    dispatch_source_t input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, dispatch_get_main_queue());
    static NSMutableString *pending;
    pending = [NSMutableString string];
    dispatch_source_set_event_handler(input, ^{
        char buffer[512];
        ssize_t count = read(STDIN_FILENO, buffer, sizeof buffer);
        if (count <= 0) exit(0);
        [pending appendString:[[NSString alloc] initWithBytes:buffer length:count encoding:NSUTF8StringEncoding] ?: @""];
        NSRange end;
        while ((end = [pending rangeOfString:@"\n"]).location != NSNotFound) {
            NSString *line = [pending substringToIndex:end.location];
            [pending deleteCharactersInRange:NSMakeRange(0, end.location + 1)];
            if ([line isEqualToString:@"toggle"] && send) send(2, NULL);
            else if ([line isEqualToString:@"next"] && send) send(4, NULL);
            else if ([line isEqualToString:@"previous"] && send) send(5, NULL);
            else if ([line hasPrefix:@"seek "] && seek) { seek([line substringFromIndex:5].doubleValue); emit(); }
        }
    });
    dispatch_resume(input);
    // Quit with Brim.
    dispatch_source_t parent = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, getppid(), DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    dispatch_source_set_event_handler(parent, ^{ exit(0); });
    dispatch_resume(parent);
    if (getppid() == 1) exit(0);
    emit();
    CFRunLoopRun();
    exit(0);
}
