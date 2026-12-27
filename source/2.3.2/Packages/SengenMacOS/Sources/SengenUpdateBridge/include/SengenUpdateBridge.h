// SPDX-License-Identifier: MulanPSL-2.0
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Keep this selector and payload identical to the shipped update service.
@protocol SengenReleaseQuery
- (void)checkWithReply:(void (^)(NSInteger status, NSData *bytes))reply
    NS_SWIFT_NAME(check(reply:));
@end

FOUNDATION_EXPORT void SengenStartReleaseQuery(
    NSXPCConnection *connection, void (^completion)(NSInteger status, NSData *bytes));

NS_ASSUME_NONNULL_END
