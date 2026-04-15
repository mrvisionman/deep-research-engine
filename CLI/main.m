#import <Foundation/Foundation.h>
#import "WebCrawler.h"

@interface CLIResponder : NSObject <CrawlerDelegate>
@property (nonatomic, strong) WebCrawler *crawler;
@property (nonatomic, assign) NSInteger resultCount;
@property (nonatomic, strong) NSMutableString *summaryBuffer;
@end

@implementation CLIResponder

- (instancetype)init {
    self = [super init];
    if (self) {
        _crawler = [WebCrawler new];
        _crawler.delegate = self;
        _resultCount = 0;
        _summaryBuffer = [NSMutableString new];
    }
    return self;
}

- (void)crawler:(WebCrawler *)crawler didFindResultWithTitle:(NSString *)title url:(NSString *)url snippet:(NSString *)snippet sourceName:(NSString *)sourceName relevance:(double)relevance {
    self.resultCount++;
    NSString *relStr = [NSString stringWithFormat:@"%.0f%%", relevance * 100];
    printf("  [%4ld] [%s] %s\n        %s\n        Relevance: %s\n\n",
           (long)self.resultCount,
           sourceName.UTF8String,
           title.UTF8String,
           url.UTF8String,
           relStr.UTF8String);
}

- (void)crawler:(WebCrawler *)crawler didUpdateStatus:(NSString *)message {
    printf("[status] %s\n", message.UTF8String);
}

- (void)crawler:(WebCrawler *)crawler didStartEngine:(NSString *)engineName {
    printf("[engine] Querying %s...\n", engineName.UTF8String);
}

- (void)crawler:(WebCrawler *)crawler didFinishEngine:(NSString *)engineName resultsCount:(NSInteger)count {
    printf("[engine] %s done — %ld URLs found\n", engineName.UTF8String, (long)count);
}

- (void)crawler:(WebCrawler *)crawler didFinishPhase:(NSString *)phaseName {
    printf("[phase] %s\n", phaseName.UTF8String);
}

- (void)crawler:(WebCrawler *)crawler didStartCrawl:(NSString *)url {
    NSURL *u = [NSURL URLWithString:url];
    if (u.host) {
        printf("  [fetch] %s\n", u.host.UTF8String);
    }
}

- (void)crawler:(WebCrawler *)crawler didCompleteSummary:(NSString *)summary {
    [self.summaryBuffer appendString:summary];
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        if (argc < 2) {
            printf("Usage: research-cli \"your search query\"\n");
            printf("       research-cli --summary-only \"your search query\"\n");
            printf("\nDeep Research Engine CLI\n");
            printf("Searches 10 engines, crawls thousands of pages, builds a research snapshot.\n");
            return 1;
        }
        
        BOOL summaryOnly = NO;
        NSString *query;
        
        if (argc >= 3 && strcmp(argv[1], "--summary-only") == 0) {
            summaryOnly = YES;
            query = [NSString stringWithUTF8String:argv[2]];
        } else {
            query = [NSString stringWithUTF8String:argv[1]];
        }
        
        if (summaryOnly) {
            printf("Researching: \"%s\" (summary only)\n\n", query.UTF8String);
        } else {
            printf("Researching: \"%s\"\n\n", query.UTF8String);
        }
        
        CLIResponder *responder = [CLIResponder new];
        
        if (summaryOnly) {
            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            [responder.crawler crawlWithQuery:query maxSites:500 completion:^{
                dispatch_semaphore_signal(sem);
            }];
            dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 180 * NSEC_PER_SEC));
            
            printf("\n========== RESEARCH SNAPSHOT ==========\n\n");
            printf("%s\n", responder.summaryBuffer.UTF8String);
            printf("========================================\n");
            printf("Total results: %ld\n", (long)responder.resultCount);
        } else {
            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            [responder.crawler crawlWithQuery:query maxSites:500 completion:^{
                dispatch_semaphore_signal(sem);
            }];
            dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 180 * NSEC_PER_SEC));
            
            printf("\n========== SUMMARY ==========\n");
            printf("Total results: %ld\n", (long)responder.resultCount);
            printf("=============================\n");
        }
        
        return 0;
    }
}