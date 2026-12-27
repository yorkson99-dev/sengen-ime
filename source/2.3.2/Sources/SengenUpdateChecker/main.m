// SPDX-License-Identifier: MulanPSL-2.0
#import <Foundation/Foundation.h>

@protocol SengenReleaseQuery
- (void)checkWithReply:(void (^)(NSInteger, NSData *))reply;
@end

@interface Checker : NSObject <NSXPCListenerDelegate, SengenReleaseQuery, NSURLSessionTaskDelegate>
@end

@implementation Checker
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)client {
    client.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(SengenReleaseQuery)];
    client.exportedObject = self;
    [client resume];
    return YES;
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
 willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}

// The caller supplies no URL, credentials, text, settings or local version.
- (void)checkWithReply:(void (^)(NSInteger, NSData *))reply {
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.URLCache = nil;
    config.HTTPCookieStorage = nil;
    config.URLCredentialStorage = nil;
    config.HTTPShouldSetCookies = NO;
    config.timeoutIntervalForResource = 10;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    NSURL *url = [NSURL URLWithString:@"https://api.github.com/repos/yorkson99-dev/sengen-ime/releases/latest"];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:8];
    [req setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [req setValue:@"Sengen-Release-Check" forHTTPHeaderField:@"User-Agent"];
    [[session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = 0;
        NSData *result = [NSData data];
        if (error) {
            status = [error.domain isEqualToString:NSURLErrorDomain] ? error.code : -1;
        } else if ([response isKindOfClass:NSHTTPURLResponse.class]) {
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
            status = http.statusCode;
            if (status == 403 && ([[http valueForHTTPHeaderField:@"X-RateLimit-Remaining"] isEqual:@"0"]
                || [http valueForHTTPHeaderField:@"Retry-After"])) status = 429;
            if (status == 200 && data.length <= 1048576) {
                id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([json isKindOfClass:NSDictionary.class] &&
                    [json[@"tag_name"] isKindOfClass:NSString.class] && [json[@"tag_name"] length] <= 32 &&
                    [json[@"draft"] isEqual:@NO] && [json[@"prerelease"] isEqual:@NO]) {
                    result = [json[@"tag_name"] dataUsingEncoding:NSUTF8StringEncoding];
                }
            }
        }
        reply(status, result);
        [session finishTasksAndInvalidate];
    }] resume];
}
@end

int main(void) {
    @autoreleasepool {
        Checker *checker = [Checker new];
        NSXPCListener *listener = [NSXPCListener serviceListener];
        listener.delegate = checker;
        [listener resume];
    }
    return 0;
}
