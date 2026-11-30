#import "../../Sileo/SileoSystemTranslation.h"
int main(int argc, char **argv) {
    @autoreleasepool {
        int width = argc == 2 && atoi(argv[1]) == 2 ? 2 : 1;
        NSArray *texts = @[@"This build is for ROOTLESS jailbreaks.", @"new image models with gif making, new gpt-6.2 series models astra and sol.", @"Download on non jailbroken devices from Apple's TestFlight app.", @"Bug fixes ui improvements", @"Check out the GitHub before starting, to learn more about what's under the hood.", @"Browse and play your sounds in a dedicated library, mark favorites, rename, edit, share, and delete them."];
        NSMutableIndexSet *busy = [NSMutableIndexSet indexSet];
        NSUInteger pos = 0;
        NSMutableArray *pending = [NSMutableArray array];
        for (NSUInteger i=0; i<texts.count; i++) [pending addObject:@(i)];
        __block BOOL serial = width == 1;
        __block NSUInteger done = 0, bad = 0;
        NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
        while (done < texts.count && NSProcessInfo.processInfo.systemUptime-start < 45) {
            for (int lane=0; lane<(serial ? 1 : width) && pos<pending.count; lane++) {
                if (serial && busy.count) break;
                BOOL speculative = !serial;
                if ([busy containsIndex:lane]) continue;
                [busy addIndex:lane];
                NSUInteger i = [pending[pos++] unsignedIntegerValue];
                SileoSystemTranslateOnLane(lane != 0, speculative, texts[i], @"en_US", @"zh_Hans_CN", NO, ^(NSString *s) {
                    [busy removeIndex:lane];
                    if (!s.length && speculative) { serial = YES; [pending addObject:@(i)]; return; }
                    done++;
                    if (!s.length || [s rangeOfString:@"[一-鿿]" options:NSRegularExpressionSearch].location == NSNotFound) bad++;
                    printf("%lu: %s\n", (unsigned long)i,s.UTF8String ?: "(empty)");
                });
            }
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
        }
        printf("width=%d done=%lu bad=%lu seconds=%.2f\n",width,(unsigned long)done,(unsigned long)bad,NSProcessInfo.processInfo.systemUptime-start);
        return done != texts.count || bad != 0;
    }
}
