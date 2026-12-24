// SPDX-License-Identifier: MulanPSL-2.0
#import "SengenUpdateBridge.h"
#import <os/log.h>

void SengenStartReleaseQuery(NSXPCConnection *connection,
                             void (^completion)(NSInteger, NSData *)) {
    // The owner retains the connection, bounds the request lifetime and
    // ignores duplicate terminal callbacks using the request UUID.
    connection.remoteObjectInterface =
        [NSXPCInterface interfaceWithProtocol:@protocol(SengenReleaseQuery)];
    connection.interruptionHandler = ^{
        os_log_error(OS_LOG_DEFAULT, "Sengen update XPC interrupted");
        completion(-3000, [NSData data]);
    };
    connection.invalidationHandler = ^{
        completion(-3000, [NSData data]);
    };
    [connection resume];

    // Never send the remote proxy through Swift dynamic casting.
    id<SengenReleaseQuery> proxy = [connection remoteObjectProxyWithErrorHandler:^(NSError *error) {
        os_log_error(OS_LOG_DEFAULT, "Sengen update XPC error %{public}ld", (long)error.code);
        completion(-3000, [NSData data]);
    }];
    if (!proxy) {
        completion(-3000, [NSData data]);
        return;
    }
    [proxy checkWithReply:^(NSInteger status, NSData *bytes) {
        os_log_info(OS_LOG_DEFAULT, "Sengen update HTTP/transport status %{public}ld", (long)status);
        completion(status, bytes ?: [NSData data]);
    }];
}
