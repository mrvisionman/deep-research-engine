#import "WebCrawler.h"
#import <Foundation/Foundation.h>
#include <string>
#include <vector>
#include <regex>
#include <sstream>
#include <atomic>
#include <algorithm>

static NSArray<NSString *> *kUserAgents;

static NSDictionary<NSString *, NSArray<NSString *> *> *kSearchEngines;

__attribute__((constructor)) static void initConstants() {
    kUserAgents = @[
        @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
        @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36",
        @"Mozilla/5.0 (Macintosh; Intel Mac OS X 14_2) AppleWebKit/605.1.15"
    ];
    kSearchEngines = @{
        @"DuckDuckGo":  @[ @"https://html.duckduckgo.com/html/?q=%@" ],
        @"Brave":       @[ @"https://search.brave.com/search?q=%@&source=web" ],
        @"Ecosia":      @[ @"https://www.ecosia.org/search?q=%@" ],
        @"Qwant":       @[ @"https://www.qwant.com/?q=%@&t=web" ],
        @"Mojeek":      @[ @"https://www.mojeek.com/search?q=%@" ],
        @"Startpage":   @[ @"https://www.startpage.com/sp/search?query=%@" ],
        @"Swisscows":   @[ @"https://swisscows.com/web?query=%@" ],
        @"Yandex":      @[ @"https://yandex.com/search/?text=%@" ],
        @"Bing":        @[ @"https://www.bing.com/search?q=%@&count=30" ],
        @"Google":      @[ @"https://www.google.com/search?q=%@&num=30&hl=en" ],
    };
}

static NSString *randomUA() {
    return kUserAgents[arc4random_uniform((uint32_t)kUserAgents.count)];
}

#pragma mark - C++ HTML Parser

namespace html {

static std::string stripTags(const std::string &html) {
    std::string result;
    result.reserve(html.size());
    bool inTag = false;
    bool skipContent = false;
    std::string tagBuf;
    
    for (size_t i = 0; i < html.size(); i++) {
        char c = html[i];
        if (c == '<') { inTag = true; tagBuf = "<"; continue; }
        if (inTag) {
            tagBuf += c;
            if (c == '>') {
                inTag = false;
                if (tagBuf.find("<script") != std::string::npos ||
                    tagBuf.find("<style") != std::string::npos ||
                    tagBuf.find("<nav") != std::string::npos ||
                    tagBuf.find("<footer") != std::string::npos ||
                    tagBuf.find("<noscript") != std::string::npos) {
                    skipContent = true;
                }
                if (tagBuf.find("</script>") != std::string::npos ||
                    tagBuf.find("</style>") != std::string::npos ||
                    tagBuf.find("</nav>") != std::string::npos ||
                    tagBuf.find("</footer>") != std::string::npos ||
                    tagBuf.find("</noscript>") != std::string::npos) {
                    skipContent = false;
                }
                if (tagBuf.find("<br") != std::string::npos || tagBuf.find("<p") != std::string::npos ||
                    tagBuf.find("<div") != std::string::npos || tagBuf.find("<li") != std::string::npos ||
                    tagBuf.find("<h1") != std::string::npos || tagBuf.find("<h2") != std::string::npos ||
                    tagBuf.find("<h3") != std::string::npos) {
                    result += '\n';
                }
                tagBuf.clear();
            }
            continue;
        }
        if (skipContent) continue;
        result += c;
    }
    
    std::vector<std::pair<std::string, std::string>> entities = {
        {"&amp;", "&"}, {"&lt;", "<"}, {"&gt;", ">"}, {"&quot;", "\""},
        {"&#39;", "'"}, {"&nbsp;", " "}, {"&#x27;", "'"}, {"&#x2F;", "/"}
    };
    for (auto &[from, to] : entities) {
        size_t pos = 0;
        while ((pos = result.find(from, pos)) != std::string::npos) {
            result.replace(pos, from.size(), to);
            pos += to.size();
        }
    }
    
    result = std::regex_replace(result, std::regex(R"(\s+)"), " ");
    result = std::regex_replace(result, std::regex(R"(\n\s*\n\s*\n)"), "\n\n");
    
    size_t s = result.find_first_not_of(" \t\n\r");
    if (s == std::string::npos) return "";
    size_t e = result.find_last_not_of(" \t\n\r");
    return result.substr(s, e - s + 1);
}

static std::string extractTitle(const std::string &html) {
    std::regex titleRe("<title[^>]*>(.*?)</title>", std::regex::icase);
    std::smatch m;
    if (std::regex_search(html, m, titleRe) && m.size() > 1) {
        std::string t = m[1].str();
        t = std::regex_replace(t, std::regex(R"(\s+)"), " ");
        size_t s = t.find_first_not_of(" ");
        if (s == std::string::npos) return "Untitled";
        return t.substr(s);
    }
    return "Untitled";
}

struct Link {
    std::string url;
    std::string text;
};

static std::vector<Link> extractLinks(const std::string &html, const std::string &baseUrl) {
    std::vector<Link> links;
    std::regex hrefRe(R"(<a[^>]+href\s*=\s*["']([^"']+)["'])", std::regex::icase);
    auto begin = std::sregex_iterator(html.begin(), html.end(), hrefRe);
    auto end = std::sregex_iterator();
    
    for (auto it = begin; it != end; ++it) {
        std::smatch m = *it;
        std::string href = m[1].str();
        
        if (href.empty() || href[0] == '#' || href.find("javascript:") == 0 ||
            href.find("mailto:") == 0 || href.find("tel:") == 0 || href.size() > 500) continue;
        
        if (href.find("http") != 0) {
            if (href[0] == '/') {
                size_t schemeEnd = baseUrl.find("://");
                size_t pathStart = baseUrl.find("/", schemeEnd + 3);
                if (pathStart != std::string::npos) {
                    href = baseUrl.substr(0, pathStart) + href;
                } else {
                    href = baseUrl + href;
                }
            } else {
                href = baseUrl + "/" + href;
            }
        }
        
        if (href.find("http") == 0) {
            links.push_back({href, ""});
        }
    }
    return links;
}

static double computeRelevance(const std::string &text, const std::string &query) {
    std::string lowerText = text;
    std::string lowerQuery = query;
    std::transform(lowerText.begin(), lowerText.end(), lowerText.begin(), ::tolower);
    std::transform(lowerQuery.begin(), lowerQuery.end(), lowerQuery.begin(), ::tolower);
    
    std::istringstream qStream(lowerQuery);
    std::vector<std::string> terms;
    std::string term;
    while (qStream >> term) terms.push_back(term);
    if (terms.empty()) return 0.0;
    
    int matches = 0;
    for (auto &t : terms) {
        if (lowerText.find(t) != std::string::npos) matches++;
    }
    
    double score = (double)matches / terms.size();
    if (text.size() < 100) score *= 0.5;
    else if (text.size() > 2000) score *= 1.2;
    if (score > 1.0) score = 1.0;
    return score;
}

}

#pragma mark - WebCrawler

@interface WebCrawler ()
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *cache;
@property (nonatomic, strong) NSMutableSet<NSString *> *visitedURLs;
@property (nonatomic, assign) std::atomic_bool *running;
@end

@implementation WebCrawler

- (instancetype)init {
    self = [super init];
    if (self) {
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 15.0;
        cfg.timeoutIntervalForResource = 60.0;
        cfg.HTTPMaximumConnectionsPerHost = 4;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        cfg.HTTPShouldUsePipelining = YES;
        _session = [NSURLSession sessionWithConfiguration:cfg];
        _cache = [NSMutableDictionary new];
        _visitedURLs = [NSMutableSet new];
        _running = new std::atomic_bool(false);
    }
    return self;
}

- (void)dealloc {
    delete _running;
}

- (void)crawlWithQuery:(NSString *)query maxSites:(NSInteger)maxSites completion:(void (^)(void))completion {
    self.running->store(true);
    [self.visitedURLs removeAllObjects];
    [self.cache removeAllObjects];
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self phase1:query maxSites:maxSites];
        [self phase2:query maxResults:maxSites];
        [self phase3:query];
        self.running->store(false);
        [self.delegate crawler:self didUpdateStatus:@"Research complete"];
        dispatch_async(dispatch_get_main_queue(), completion);
    });
}

- (void)stop {
    self.running->store(false);
    [self.delegate crawler:self didUpdateStatus:@"Stopping..."];
}

#pragma mark - Delegate notifications

- (void)notifyResult:(NSString *)title url:(NSString *)url snippet:(NSString *)snippet source:(NSString *)source relevance:(double)relevance {
    [self.delegate crawler:self didFindResultWithTitle:title url:url snippet:snippet sourceName:source relevance:relevance];
}

- (void)notifyStatus:(NSString *)msg {
    [self.delegate crawler:self didUpdateStatus:msg];
}

#pragma mark - Phase 1

- (void)phase1:(NSString *)query maxSites:(NSInteger)maxSites {
    [self.delegate crawler:self didFinishPhase:@"Phase 1: Querying 10 search engines"];
    
    NSString *encoded = [query stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSMutableArray<NSString *> *discoveredURLs = [NSMutableArray new];
    
    dispatch_group_t engineGroup = dispatch_group_create();
    
    for (NSString *engine in kSearchEngines) {
        if (!self.running->load()) break;
        
        NSArray<NSString *> *templates = kSearchEngines[engine];
        NSString *tmpl = templates[0];
        NSString *urlStr = [NSString stringWithFormat:tmpl, encoded];
        
        [self.delegate crawler:self didStartEngine:engine];
        dispatch_group_enter(engineGroup);
        
        [self fetchSearchPage:urlStr engine:engine completion:^(NSString *html, NSInteger linkCount) {
            if (html) {
                std::string cppHtml(html.UTF8String);
                std::string base(urlStr.UTF8String);
                auto links = html::extractLinks(cppHtml, base);
                
                NSInteger validCount = 0;
                @synchronized(discoveredURLs) {
                    for (auto &link : links) {
                        @try {
                            NSString *nsURL = [NSString stringWithUTF8String:link.url.c_str()];
                            if ([self isValidResultURL:nsURL] && ![self.visitedURLs containsObject:nsURL]) {
                                [discoveredURLs addObject:nsURL];
                                [self.visitedURLs addObject:nsURL];
                                validCount++;
                            }
                        } @catch (NSException *e) { }
                    }
                }
                linkCount = validCount;
            }
            
            [self.delegate crawler:self didFinishEngine:engine resultsCount:linkCount];
            dispatch_group_leave(engineGroup);
        }];
    }
    
    dispatch_group_wait(engineGroup, dispatch_time(DISPATCH_TIME_NOW, 45 * NSEC_PER_SEC));
    
    NSInteger toFetch = MIN(discoveredURLs.count, maxSites);
    NSString *statusMsg = [NSString stringWithFormat:@"Found %lu URLs, crawling %ld...", (unsigned long)discoveredURLs.count, (long)toFetch];
    [self.delegate crawler:self didUpdateStatus:statusMsg];
    
    [self phase1b:discoveredURLs query:query limit:toFetch];
}

- (void)phase1b:(NSArray<NSString *> *)urls query:(NSString *)query limit:(NSInteger)limit {
    [self.delegate crawler:self didFinishPhase:@"Phase 1b: Crawling search results"];
    
    dispatch_group_t fetchGroup = dispatch_group_create();
    NSInteger batchLimit = MIN(limit, urls.count);
    
    NSInteger batchSize = 8;
    for (NSInteger i = 0; i < batchLimit; i++) {
        if (!self.running->load()) break;
        
        NSString *url = urls[i];
        dispatch_group_enter(fetchGroup);
        [self fetchAndExtract:url source:@"Search" query:query completion:^{
            dispatch_group_leave(fetchGroup);
        }];
        
        if ((i + 1) % batchSize == 0) {
            dispatch_group_wait(fetchGroup, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
        }
    }
    
    dispatch_group_wait(fetchGroup, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC));
}

#pragma mark - Phase 2

- (void)phase2:(NSString *)query maxResults:(NSInteger)maxResults {
    if (!self.running->load()) return;
    
    [self.delegate crawler:self didFinishPhase:@"Phase 2: Deep crawl"];
    
    NSMutableArray<NSString *> *toBeCrawled = [NSMutableArray new];
    
    @synchronized(self.cache) {
        NSArray *cachedURLs = [self.cache allKeys];
        for (NSString *url in cachedURLs) {
            NSString *html = self.cache[url];
            if (html.length > 300) {
                std::string cppHtml(html.UTF8String);
                std::string base(url.UTF8String);
                auto links = html::extractLinks(cppHtml, base);
                for (auto &link : links) {
                    @try {
                        NSString *nsURL = [NSString stringWithUTF8String:link.url.c_str()];
                        if ([self isValidResultURL:nsURL] && ![self.visitedURLs containsObject:nsURL]) {
                            [toBeCrawled addObject:nsURL];
                            [self.visitedURLs addObject:nsURL];
                        }
                    } @catch (NSException *e) { }
                }
            }
        }
    }
    
    NSInteger secondPass = MIN(toBeCrawled.count, (long)(maxResults / 3));
    if (secondPass > 0) {
        NSString *msg = [NSString stringWithFormat:@"Deep crawling %ld additional pages...", (long)secondPass];
        [self.delegate crawler:self didUpdateStatus:msg];
        
        dispatch_group_t deepGroup = dispatch_group_create();
        for (NSInteger i = 0; i < secondPass; i++) {
            if (!self.running->load()) break;
            NSString *url = toBeCrawled[i];
            dispatch_group_enter(deepGroup);
            [self fetchAndExtract:url source:@"Deep Crawl" query:query completion:^{
                dispatch_group_leave(deepGroup);
            }];
        }
        dispatch_group_wait(deepGroup, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC));
    }
}

#pragma mark - Phase 3

- (void)phase3:(NSString *)query {
    [self.delegate crawler:self didFinishPhase:@"Phase 3: Building summary"];
    
    NSMutableSet<NSString *> *domains = [NSMutableSet new];
    NSMutableString *body = [NSMutableString new];
    
    @synchronized(self.cache) {
        for (NSString *url in self.cache) {
            NSString *html = self.cache[url];
            if (html.length < 50) continue;
            
            NSURL *nsurl = [NSURL URLWithString:url];
            if (nsurl.host) [domains addObject:nsurl.host];
            
            std::string cppHtml(html.UTF8String);
            std::string title = html::extractTitle(cppHtml);
            NSString *nsTitle = [NSString stringWithUTF8String:title.c_str()];
            
            [body appendFormat:@"--- %@ ---\nSource: %@\n\n", nsTitle, url];
        }
    }
    
    NSString *summary = [NSString stringWithFormat:
        @"Research: \"%@\"\n"
        @"Total URLs discovered: %lu\n"
        @"Unique domains: %lu\n"
        @"Pages crawled: %lu\n\n"
        @"%@", query, (unsigned long)self.visitedURLs.count, (unsigned long)domains.count, (unsigned long)self.cache.count, body];
    
    [self.delegate crawler:self didCompleteSummary:summary];
}

#pragma mark - HTTP

- (void)fetchSearchPage:(NSString *)urlString engine:(NSString *)engine completion:(void (^)(NSString *html, NSInteger linkCount))completion {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    [req setValue:randomUA() forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" forHTTPHeaderField:@"Accept"];
    [req setValue:@"en-US,en;q=0.9" forHTTPHeaderField:@"Accept-Language"];
    [req setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    
    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || !data) {
            completion(nil, 0);
            return;
        }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (http.statusCode >= 400) {
            completion(nil, 0);
            return;
        }
        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!html) html = [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
        completion(html, 0);
    }] resume];
}

- (void)fetchAndExtract:(NSString *)urlString source:(NSString *)source query:(NSString *)query completion:(void (^)(void))completion {
    if (!self.running->load()) { completion(); return; }
    
    [self.delegate crawler:self didStartCrawl:urlString];
    
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    [req setValue:randomUA() forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" forHTTPHeaderField:@"Accept"];
    [req setValue:@"en-US,en;q=0.9" forHTTPHeaderField:@"Accept-Language"];
    [req setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    [req setTimeoutInterval:15.0];
    
    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (!self.running->load()) { completion(); return; }
        
        if (error || !data || data.length < 50) { completion(); return; }
        
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (http.statusCode >= 400) { completion(); return; }
        
        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!html) html = [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
        if (!html || html.length < 50) { completion(); return; }
        
        @synchronized(self.cache) {
            self.cache[urlString] = html;
        }
        
        std::string cppHtml(html.UTF8String);
        std::string cppQuery(query.UTF8String);
        std::string title = html::extractTitle(cppHtml);
        std::string text = html::stripTags(cppHtml);
        double relevance = html::computeRelevance(text, cppQuery);
        
        if (text.size() < 30) { completion(); return; }
        
        NSString *nsTitle = [NSString stringWithUTF8String:title.c_str()];
        NSString *nsText = [NSString stringWithUTF8String:text.c_str()];
        NSString *snippet = nsText.length > 500 ? [NSString stringWithFormat:@"%@...", [nsText substringToIndex:497]] : nsText;
        
        [self.delegate crawler:self didFindResultWithTitle:nsTitle url:urlString snippet:snippet sourceName:source relevance:relevance];
        
        NSString *status = [NSString stringWithFormat:@"Crawled %lu | %ld domains | %@", (unsigned long)self.cache.count, (long)self.visitedURLs.count, urlString];
        [self.delegate crawler:self didUpdateStatus:status];
        
        completion();
    }] resume];
}

#pragma mark - URL Filter

- (BOOL)isValidResultURL:(NSString *)url {
    if (!url || url.length < 8) return NO;
    if (![url hasPrefix:@"https://"] && ![url hasPrefix:@"http://"]) return NO;
    
    NSString *lower = [url lowercaseString];
    
    NSArray *extensionBlacklist = @[
        @".png", @".jpg", @".jpeg", @".gif", @".svg", @".ico", @".webp",
        @".mp4", @".mp3", @".wav", @".avi", @".mov", @".webm",
        @".pdf", @".zip", @".tar", @".gz", @".rar", @".7z",
        @".css", @".js", @".json", @".xml", @".rss", @".atom"
    ];
    for (NSString *ext in extensionBlacklist) {
        if ([lower hasSuffix:ext]) return NO;
    }
    
    NSArray *pathBlacklist = @[
        @"/login", @"/signin", @"/signup", @"/register",
        @"/cart", @"/checkout", @"/purchase",
        @"/auth/login", @"/auth/signin",
        @"/account/login", @"/accounts/login"
    ];
    for (NSString *path in pathBlacklist) {
        if ([lower containsString:path]) return NO;
    }
    
    NSArray *domainBlacklist = @[
        @".doubleclick.net", @".googlesyndication.com",
        @".googleadservices.com", @".google-analytics.com",
        @"analytics.", @"tracker.", @"pixel.", @"cdn.ampproject.org"
    ];
    for (NSString *domain in domainBlacklist) {
        if ([lower containsString:domain]) return NO;
    }
    
    return YES;
}

@end