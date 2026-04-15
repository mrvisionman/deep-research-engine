#ifndef WebCrawler_h
#define WebCrawler_h

#import <Foundation/Foundation.h>

@class WebCrawler;

@protocol CrawlerDelegate <NSObject>
@required
- (void)crawler:(WebCrawler *)crawler didFindResultWithTitle:(NSString *)title url:(NSString *)url snippet:(NSString *)snippet sourceName:(NSString *)sourceName relevance:(double)relevance;
- (void)crawler:(WebCrawler *)crawler didUpdateStatus:(NSString *)message;
- (void)crawler:(WebCrawler *)crawler didStartEngine:(NSString *)engineName;
- (void)crawler:(WebCrawler *)crawler didFinishEngine:(NSString *)engineName resultsCount:(NSInteger)count;
- (void)crawler:(WebCrawler *)crawler didFinishPhase:(NSString *)phaseName;
- (void)crawler:(WebCrawler *)crawler didStartCrawl:(NSString *)url;
- (void)crawler:(WebCrawler *)crawler didCompleteSummary:(NSString *)summary;
@end

@interface WebCrawler : NSObject

@property (nonatomic, weak) id<CrawlerDelegate> delegate;

- (void)crawlWithQuery:(NSString *)query maxSites:(NSInteger)maxSites completion:(void (^)(void))completion;
- (void)stop;

@end

#endif