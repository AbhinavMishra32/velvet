#import <Foundation/Foundation.h>
#include "curl/curl.h"
#include <cstdarg>
#include <string>

typedef size_t (*Take)(char *, size_t, size_t, void *); typedef int (*Ask)(void *, curl_off_t, curl_off_t, curl_off_t, curl_off_t);
struct Curl { std::string url, range, agent, real; Take head = nullptr, body = nullptr; Ask ask = nullptr; void *headTo = nullptr, *bodyTo = nullptr, *askTo = nullptr; long wait = 15; };

/// One answer on its way. The network fills it, the thread that asked empties it. When that one is slow the network is told to pause, so memory stays small.
@interface Answer : NSObject <NSURLSessionDataDelegate> { @public NSCondition *lock; NSMutableArray<NSData *> *parts; size_t held; NSHTTPURLResponse *reply; BOOL over, failed, paused; } @end
@implementation Answer
- (instancetype)init { if ((self = [super init])) { lock = [NSCondition new]; parts = [NSMutableArray new]; } return self; }
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSURLResponse *)r completionHandler:(void (^)(NSURLSessionResponseDisposition))go { [lock lock]; reply = [r isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)r : nil; [lock signal]; [lock unlock]; go(NSURLSessionResponseAllow); }
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d { [lock lock]; [parts addObject:d]; held += d.length; if (held > (4 << 20) && !paused) { paused = YES; [t suspend]; } [lock signal]; [lock unlock]; }
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e { [lock lock]; over = YES; failed = e != nil; [lock signal]; [lock unlock]; }
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r newRequest:(NSURLRequest *)n completionHandler:(void (^)(NSURLRequest *))go { NSString *k = n.URL.scheme.lowercaseString; go([k isEqual:@"https"] || [k isEqual:@"http"] ? n : nil); }
@end

static NSURLSession *line() { static NSURLSession *s; static dispatch_once_t o; dispatch_once(&o, ^{ NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration; c.URLCache = nil; c.HTTPMaximumConnectionsPerHost = 8; c.HTTPCookieStorage = nil; c.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData; s = [NSURLSession sessionWithConfiguration:c]; }); return s; }

CURLcode curl_global_init(long) { return CURLE_OK; }
CURL *curl_easy_init(void) { return new Curl; }
void curl_easy_cleanup(CURL *c) { delete c; }
CURLcode curl_easy_setopt(CURL *c, CURLoption o, ...) { va_list a; va_start(a, o);
    switch (o) {
    case CURLOPT_URL: c->url = va_arg(a, const char *); break; case CURLOPT_RANGE: c->range = va_arg(a, const char *); break; case CURLOPT_USERAGENT: c->agent = va_arg(a, const char *); break; case CURLOPT_CONNECTTIMEOUT: c->wait = va_arg(a, long); break;
    case CURLOPT_HEADERFUNCTION: c->head = va_arg(a, Take); break; case CURLOPT_HEADERDATA: c->headTo = va_arg(a, void *); break; case CURLOPT_WRITEFUNCTION: c->body = va_arg(a, Take); break; case CURLOPT_WRITEDATA: c->bodyTo = va_arg(a, void *); break;
    case CURLOPT_XFERINFOFUNCTION: c->ask = va_arg(a, Ask); break; case CURLOPT_XFERINFODATA: c->askTo = va_arg(a, void *); break; default: break; }
    va_end(a); return CURLE_OK; }
CURLcode curl_easy_getinfo(CURL *c, CURLINFO i, ...) { va_list a; va_start(a, i); if (i == CURLINFO_EFFECTIVE_URL) *va_arg(a, char **) = c->real.empty() ? nullptr : c->real.data(); va_end(a); return CURLE_OK; }

CURLcode curl_easy_perform(CURL *c) { @autoreleasepool {
    NSURL *u = [NSURL URLWithString:@(c->url.c_str())]; NSString *k = u.scheme.lowercaseString; if (!u || !([k isEqual:@"https"] || [k isEqual:@"http"])) return CURLE_FAILED_INIT;
    NSMutableURLRequest *q = [NSMutableURLRequest requestWithURL:u]; q.timeoutInterval = c->wait * 2; [q setValue:[@"bytes=" stringByAppendingString:@(c->range.c_str())] forHTTPHeaderField:@"Range"]; [q setValue:@(c->agent.c_str()) forHTTPHeaderField:@"User-Agent"]; [q setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    Answer *w = [Answer new]; NSURLSessionDataTask *t = [line() dataTaskWithRequest:q]; t.delegate = w; t.priority = NSURLSessionTaskPriorityHigh; [t resume]; BOOL told = NO; CURLcode r = CURLE_OK;
    while (true) { @autoreleasepool {
        [w->lock lock]; if (!w->parts.count && !w->over && !(w->reply && !told)) [w->lock waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        NSArray<NSData *> *now = [w->parts copy]; [w->parts removeAllObjects]; w->held = 0; NSHTTPURLResponse *reply = w->reply; BOOL over = w->over, failed = w->failed; if (w->paused) { w->paused = NO; [t resume]; } [w->lock unlock];
        if (reply && !told) { told = YES; if (NSString *e = (t.currentRequest.URL ?: reply.URL).absoluteString) c->real = e.UTF8String;
            std::string h = "HTTP/1.1 " + std::to_string((long)reply.statusCode) + " \r\n"; if (c->head) { c->head(h.data(), 1, h.size(), c->headTo); if (NSString *g = [reply valueForHTTPHeaderField:@"Content-Range"]) { h = std::string("Content-Range: ") + g.UTF8String + "\r\n"; c->head(h.data(), 1, h.size(), c->headTo); } } }
        for (NSData *d in now) { __block bool ok = true; [d enumerateByteRangesUsingBlock:^(const void *b, NSRange n, BOOL *end) { if (c->body && c->body((char *)b, 1, n.length, c->bodyTo) != n.length) { ok = false; *end = YES; } }]; if (!ok) { r = CURLE_WRITE_ERROR; break; } }
        if (r == CURLE_OK && c->ask && c->ask(c->askTo, 0, 0, 0, 0)) r = CURLE_ABORTED_BY_CALLBACK;
        if (r != CURLE_OK) { [t cancel]; break; }
        if (over && !now.count) { r = failed ? CURLE_RECV_ERROR : CURLE_OK; break; } } }
    return r; } }
