// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

/// @file IMKSwift.m
/// @brief Implementation file for `IMKInputSessionController`.
///
/// This file provides the `@implementation` block for `IMKInputSessionController`,
/// which is declared in `IMKSwift.h` as a subclass of `IMKInputController`.
///
/// All IMK dispatch is handled via **class-level static blocks** — set once from
/// Swift at startup via `+IMKSwift_configureWithActivatingServer:...`, shared by
/// all controller instances.  Each block receives raw `uintptr_t` memory addresses
/// instead of object references — no retain/release is performed on the client
/// or the controller itself.  This eliminates per-instance block ivars, MRC
/// life‑cycle management, delayed‑dealloc block release, and `-activateServer:`
/// re‑injection complexity.

#import "include/IMKSwift.h"
#import "SengenA2RangePolicy.h"
#import <Foundation/Foundation.h>
#import <InputMethodKit/InputMethodKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <time.h>
#import <sys/stat.h>
#import <unistd.h>
#import "K1NativePolicy.h"
#import "include/IMKControllerLifetimeTracker.h"

NS_ASSUME_NONNULL_BEGIN

// Forward-declare private IMK class methods used by the dealloc path.
// +respondsToSelector: guards call sites at runtime, but the compiler still
// needs to know the selector signatures to avoid -Wundeclared-selector warnings.
@interface NSObject (IPMDServerClientWrapperTermination)
+ (void)terminateForClientXPCConn:(id)client;
+ (void)terminateForClientDOProxy:(id)client;
+ (void)terminateForClient:(id)client;
@end

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"

// MARK: - Class-level Static Blocks (shared by all controller instances)

static void (^_IMKSwift_onActivatingServer)(uintptr_t);
static void (^_IMKSwift_onDeactivatingServer)(uintptr_t);
static void (^_IMKSwift_onDealloc)(uintptr_t);
static void (^_IMKSwift_onShowingPreferences)(uintptr_t);
static void (^_IMKSwift_onHidingPallettes)(uintptr_t);
static void (^_IMKSwift_onInputControllerWillClose)(uintptr_t);
static NSRange (^_IMKSwift_onProvidingSelectionRange)(uintptr_t);
static NSMenu *_Nullable (^_IMKSwift_onProvidingIMEMenu)(uintptr_t);
static id _Nullable (^_IMKSwift_onProvidingComposedString)(uintptr_t);
static void (^_IMKSwift_onAutoCommittingComposition)(uintptr_t);
static NSUInteger (^_IMKSwift_onProvidingRecognizedEvents)(uintptr_t);
static BOOL (^_IMKSwift_onHandlingGivenNullableEvent)(uintptr_t, uintptr_t);
static BOOL (^_IMKSwift_syntheticReadProbeAllowed)(void);
static NSString *(^_IMKSwift_syntheticCaseAuthorization)(NSString *, NSString *, int32_t, int32_t);
static void (^_IMKSwift_onSettingObjCValue)(uintptr_t, intptr_t, uintptr_t);
static void (^_IMKSwift_onLogging)(const char *_Nullable);

/// Diagnostic kill-switches for the private-surface interventions.  Evaluated
/// at each decision point (never cached) so that a running process can be
/// reconfigured from the preferences; `README`-style docs live in the header.
static BOOL (^_IMKSwift_serverControllerPruningDisabled)(void);
static BOOL (^_IMKSwift_evictedClientInvalidationDisabled)(void);
static BOOL (^_IMKSwift_clientWrapperTerminationDisabled)(void);
static BOOL (^_IMKSwift_controllerDelayedDeallocationDisabled)(void);

/// Associated-object key marking that `-IMKSwift_delayedDealloc` has already
/// terminated this controller's client wrapper.  Purely diagnostic: it lets the
/// activation log tell a fresh controller apart from a resurrected shell whose
/// client connection was torn down 3 seconds after deactivation.
static char kIMKSwiftClientTerminatedKey;
// R54 recovery evidence is available only inside the real main-thread callback.
// Raw addresses are never retained, logged or used after callback return.
static uintptr_t kRecoveryCallbackController, kRecoveryCallbackSender;
static NSUInteger kRecoveryCallbackDepth;
// Fixed reason only; never store field text, ranges, or keystrokes for diagnostics.
static NSString *kRecoveryReadRefusal = @"callback";
static char kRecoveryActivationEpochKey;
static char kRecoveryActiveEpochKey;
static char kRecoveryTerminationEpochKey;
static char kRecoveryA2LeaseKey;
static char kRecoveryA2StatusKey;
static char kRecoveryA2BlockedEpochKey;
static char kRecoveryA2ReceiptKey;
static SengenA2Range A2Range(NSRange r) { return (SengenA2Range){r.location,r.length}; }
static NSRange A2NativeRange(SengenA2Range r) { return NSMakeRange(r.location,r.length); }
static void RecoveryAdvanceEpoch(id controller) {
  uint64_t value = [objc_getAssociatedObject(controller,&kRecoveryActivationEpochKey) unsignedLongLongValue];
  objc_setAssociatedObject(controller,&kRecoveryActivationEpochKey,@(value+1),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// Forwards a formatted diagnostic message to the sink installed from Swift.
/// Safe to call unconditionally: the sink performs its own debug-mode gating.
static void IMKSwiftLog(NSString *format, ...) {
  if (!_IMKSwift_onLogging) return;
  @autoreleasepool {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    const char *utf8 = [message UTF8String];
    if (utf8) _IMKSwift_onLogging(utf8);
    [message release];
  }
}

/// Evaluates one of the diagnostic kill-switches above.  A switch that was
/// never installed reads as "not disabled", which is the shipping behaviour.
static BOOL IMKSwiftIsDisabled(BOOL (^_Nullable toggle)(void)) {
  if (!toggle) return NO;
  return toggle();
}

// MARK: - Callback-local STG diagnostic (read-only, no client escapes MRC)
static NSString *const K1HostID = @"dev.yorkson99.sengen.stg.acceptance";

static const char * _Nullable K1ForegroundFailure(pid_t pid) {
  if (pid <= 0) return "pid_missing";
  if (IsSecureEventInputEnabled()) return "secure";
  if (![NSThread isMainThread]) return "not_main_thread";
  TISInputSourceRef source = TISCopyCurrentKeyboardInputSource();
  if (!source) return "source_unavailable";
  CFStringRef sourceID = (CFStringRef)TISGetInputSourceProperty(source, kTISPropertyInputSourceID);
  BOOL sourceOK = sourceID && CFEqual(sourceID, CFSTR("dev.yorkson99.inputmethod.SengenSTG.IMECHT"));
  CFRelease(source);
  if (!sourceOK) return "source_mismatch";
  NSRunningApplication *app = [[NSWorkspace sharedWorkspace] frontmostApplication];
  if (app.processIdentifier != pid) return "foreground_pid_changed";
  if (![app.bundleIdentifier isEqualToString:K1HostID]) return "foreground_bundle_mismatch";
  NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:K1HostID];
  if ([apps count] != 1) return "host_instance_count";
  NSRunningApplication *only = [apps objectAtIndex:0];
  if (only.processIdentifier != pid) return "host_pid_mismatch";
  NSURL *bundle = [app.bundleURL URLByStandardizingPath];
  NSURL *exe = [app.executableURL URLByStandardizingPath];
  if (![[bundle lastPathComponent] isEqualToString:@"SengenK1.app"] ||
      ![[[bundle URLByDeletingLastPathComponent] lastPathComponent] hasPrefix:@"sengen-k1-client-"] ||
      ![[exe path] isEqualToString:[[bundle URLByAppendingPathComponent:@"Contents/MacOS/SengenK1"] path]])
    return "host_path_mismatch";
  return NULL;
}

static BOOL K1SyntheticForeground(pid_t pid) {
  return K1ForegroundFailure(pid) == NULL;
}

static const char * _Nullable K1ClientFailure(id<IMKTextInput> _Nullable client, pid_t pid) {
  const char *failure = K1ForegroundFailure(pid);
  if (failure) return failure;
  if (!client) return "client_missing";
  if (![(id<NSObject>)client respondsToSelector:@selector(bundleIdentifier)]) return "client_bundle_unsupported";
  if (![[client bundleIdentifier] isEqualToString:K1HostID]) return "client_bundle_mismatch";
  return K1ForegroundFailure(pid);
}

static void K1ReadSide(IMKInputSessionController *ctl, id<IMKTextInput> _Nullable target,
                       pid_t pid, uint64_t gen, const char *side, os_log_t logger) {
  IMKControllerLifetimeTracker *tracker = [IMKControllerLifetimeTracker shared];
  uintptr_t addr = (uintptr_t)ctl;
  // The synthetic application has one fresh editor. Pointer/identifier differences
  // are observations, never an assertion that two fields are interchangeable.
  const char * _Nullable (^failure)(void) = ^const char * _Nullable {
    if (![tracker isAddressAlive:addr]) return "controller_dead";
    if ([tracker generationForAddress:addr] != gen) return "controller_generation_changed";
    return K1ClientFailure(target, pid);
  };
  // Each operation reports immediately; unsupported metadata cannot suppress the
  // other read-only results. A changed synthetic scope stops subsequent reads.
  #define K1_CHECK() do { const char *reason = failure(); if (reason) { \
    os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s scope_rejected reason=%{public}s", side, reason); \
    return; } } while (0)
  #define K1_SUPPORTS(sel) [(id<NSObject>)target respondsToSelector:@selector(sel)]
  NSString *firstID = nil;
  NSRange initialSelected = NSMakeRange(NSNotFound, NSNotFound);
  NSRange initialMarked = NSMakeRange(NSNotFound, NSNotFound);
  BOOL selectedRead = NO, markedRead = NO;
  K1_CHECK();
  @try {
    if (K1_SUPPORTS(uniqueClientIdentifierString)) firstID = [target uniqueClientIdentifierString];
    os_log_with_type(logger, OS_LOG_TYPE_DEFAULT,
      "r39 side=%{public}s id_supported=%{public}d id_nonempty=%{public}d",
      side, K1_SUPPORTS(uniqueClientIdentifierString), [firstID length] > 0);
  } @catch (NSException *exception) {
    (void)exception;
    os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s id_exception", side);
  }
  K1_CHECK();
  @try {
    if (K1_SUPPORTS(selectedRange)) {
      NSRange r = [target selectedRange];
      initialSelected = r;
      selectedRead = YES;
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT,
        "r39 side=%{public}s selected location=%{public}llu length=%{public}llu", side,
        (unsigned long long)r.location, (unsigned long long)r.length);
    } else os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s selected_unsupported", side);
  } @catch (NSException *exception) {
    (void)exception;
    os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s selected_exception", side);
  }
  K1_CHECK();
  @try {
    if (K1_SUPPORTS(markedRange)) {
      NSRange r = [target markedRange];
      initialMarked = r;
      markedRead = YES;
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT,
        "r39 side=%{public}s marked location=%{public}llu length=%{public}llu", side,
        (unsigned long long)r.location, (unsigned long long)r.length);
    } else os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s marked_unsupported", side);
  } @catch (NSException *exception) {
    (void)exception;
    os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s marked_exception", side);
  }
  K1_CHECK();
  @try {
    if (K1_SUPPORTS(length)) {
      NSInteger n = [target length];
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s document_length=%{public}lld", side, (long long)n);
    } else os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s length_unsupported", side);
  } @catch (NSException *exception) {
    (void)exception;
    os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s length_exception", side);
  }
  // Two fixed UTF-16 spans: existing prefix (3 units), then prefix plus
  // one committed character (4 units). The synthetic right sentinel guarantees
  // that both spans are in bounds in every fixture. No arbitrary document ranges.
  for (NSUInteger n = 3; n <= 4; ++n) {
    NSRange requested = NSMakeRange(0, n);
    K1_CHECK();
    @try {
      if (K1_SUPPORTS(stringFromRange:actualRange:)) {
        NSRange actual = NSMakeRange(NSNotFound, NSNotFound);
        NSString *value = [target stringFromRange:requested actualRange:&actual];
        os_log_with_type(logger, OS_LOG_TYPE_DEFAULT,
          "r39 side=%{public}s plain span=%{public}lu available=%{public}d exact_range=%{public}d actual_location=%{public}llu actual_length=%{public}llu prefix=%{public}d english=%{public}d chinese=%{public}d",
          side, (unsigned long)n, value != nil, NSEqualRanges(actual, requested),
          (unsigned long long)actual.location, (unsigned long long)actual.length,
          [value isEqualToString:@"甲😀"], [value isEqualToString:@"甲😀a"], [value isEqualToString:@"甲😀你"]);
      } else os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s plain_unsupported", side);
    } @catch (NSException *exception) {
      (void)exception;
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s plain_exception", side);
    }
    K1_CHECK();
    @try {
      if (K1_SUPPORTS(attributedSubstringFromRange:)) {
        NSString *value = [[target attributedSubstringFromRange:requested] string];
        os_log_with_type(logger, OS_LOG_TYPE_DEFAULT,
          "r39 side=%{public}s attributed span=%{public}lu available=%{public}d prefix=%{public}d english=%{public}d chinese=%{public}d",
          side, (unsigned long)n, value != nil,
          [value isEqualToString:@"甲😀"], [value isEqualToString:@"甲😀a"], [value isEqualToString:@"甲😀你"]);
      } else os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s attributed_unsupported", side);
    } @catch (NSException *exception) {
      (void)exception;
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s attributed_exception", side);
    }
  }
  K1_CHECK();
  @try {
    NSString *lastID = K1_SUPPORTS(uniqueClientIdentifierString) ? [target uniqueClientIdentifierString] : nil;
    os_log_with_type(logger, OS_LOG_TYPE_DEFAULT,
      "r39 side=%{public}s id_stable=%{public}d",
      side, [firstID length] > 0 && [firstID isEqualToString:lastID]);
  } @catch (NSException *exception) {
    (void)exception;
    os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s id_recheck_exception", side);
  }
  K1_CHECK();
  @try {
    if (selectedRead && K1_SUPPORTS(selectedRange)) {
      NSRange current = [target selectedRange];
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT,
        "r39 side=%{public}s selected_stable=%{public}d", side, NSEqualRanges(initialSelected, current));
    }
  } @catch (NSException *exception) {
    (void)exception;
    os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s selected_recheck_exception", side);
  }
  K1_CHECK();
  @try {
    if (markedRead && K1_SUPPORTS(markedRange)) {
      NSRange current = [target markedRange];
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT,
        "r39 side=%{public}s marked_stable=%{public}d", side, NSEqualRanges(initialMarked, current));
    }
  } @catch (NSException *exception) {
    (void)exception;
    os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 side=%{public}s marked_recheck_exception", side);
  }
  #undef K1_SUPPORTS
  #undef K1_CHECK
}

static void K1CompareCallback(IMKInputSessionController *ctl, NSEvent * _Nullable event,
                              id<IMKTextInput> _Nullable sender) {
  // F17 is the existing STG read-only trigger; no ordinary key path changes.
  if (!_IMKSwift_syntheticReadProbeAllowed || event == nil ||
      event.type != NSEventTypeKeyDown || event.keyCode != kVK_F17 ||
      (event.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagControl |
                             NSEventModifierFlagOption | NSEventModifierFlagCommand)) != 0 ||
      ![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"dev.yorkson99.inputmethod.SengenSTG"] ||
      IsSecureEventInputEnabled() || ![NSThread isMainThread]) return;
  @autoreleasepool {
    os_log_t logger = os_log_create("dev.yorkson99.inputmethod.SengenSTG", "K1Acceptance");
    pid_t pid = [[[NSWorkspace sharedWorkspace] frontmostApplication] processIdentifier];
    const char *foregroundFailure = K1ForegroundFailure(pid);
    if (foregroundFailure) {
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 foreground_rejected reason=%{public}s", foregroundFailure);
      return;
    }
    if (!_IMKSwift_syntheticReadProbeAllowed()) {
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 permit_rejected");
      return;
    }
    IMKControllerLifetimeTracker *tracker = [IMKControllerLifetimeTracker shared];
    uintptr_t addr = (uintptr_t)ctl;
    uint64_t gen = [tracker generationForAddress:addr];
    if (gen == 0 || ![tracker isAddressAlive:addr]) {
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 controller_rejected");
      return;
    }
    @try {
      id<IMKTextInput> proxy = nil;
      @try {
        proxy = [ctl client];
      } @catch (NSException *exception) {
        (void)exception;
        os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 proxy_acquire_exception");
      }
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT,
        "r39 begin sender_present=%{public}d proxy_present=%{public}d same_object=%{public}d",
        sender != nil, proxy != nil, sender != nil && sender == proxy);
      @try {
        K1ReadSide(ctl, sender, pid, gen, "sender", logger);
      } @catch (NSException *exception) {
        (void)exception;
        os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 sender_scope_exception");
      }
      if (K1SyntheticForeground(pid) && [tracker isAddressAlive:addr] &&
          [tracker generationForAddress:addr] == gen) {
        @try {
          K1ReadSide(ctl, proxy, pid, gen, "proxy", logger);
        } @catch (NSException *exception) {
          (void)exception;
          os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 proxy_scope_exception");
        }
      }
      if (K1SyntheticForeground(pid) && [tracker isAddressAlive:addr] &&
          [tracker generationForAddress:addr] == gen) {
        os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 proxy_reacquire_same=%{public}d",
          proxy != nil && [ctl client] == proxy);
      }
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 end");
    } @catch (NSException *exception) {
      (void)exception;
      os_log_with_type(logger, OS_LOG_TYPE_DEFAULT, "r39 callback_exception");
    }
  }
}

// MARK: - R46 fixed STG native experiment (not a product write authorization)
// The dedicated harness independently checks actual NSTextView state before
// and after every operation. No client object or document text escapes callback.
static char kK1NativePendingKey, kK1NativeEpochKey, kK1R48ReadyKey;
// Exactly one R48 case per STG process; never cleared by controller lifecycle.
// A removed ready file cannot re-arm an already consumed case.
static NSString *kK1R48ConsumedGrant;
typedef struct {
  pid_t pid;
  uint64_t generation, epoch;
  NSTimeInterval deadline;
} K1NativePending;

static void K1NativeClear(IMKInputSessionController *ctl) {
  objc_setAssociatedObject(ctl, &kK1NativePendingKey, nil, OBJC_ASSOCIATION_RETAIN);
}

static uint64_t K1NativeEpoch(IMKInputSessionController *ctl) {
  return [objc_getAssociatedObject(ctl,&kK1NativeEpochKey) unsignedLongLongValue];
}
static void K1NativeInvalidate(IMKInputSessionController *ctl) {
  K1NativeClear(ctl);
  objc_setAssociatedObject(ctl,&kK1R48ReadyKey,nil,OBJC_ASSOCIATION_RETAIN);
  objc_setAssociatedObject(ctl,&kK1NativeEpochKey,@(K1NativeEpoch(ctl)+1),OBJC_ASSOCIATION_RETAIN);
}
static BOOL K1NativeHostPath(void) {
  NSRunningApplication *app = [[NSWorkspace sharedWorkspace] frontmostApplication];
  return [app.bundleIdentifier isEqualToString:K1HostID] &&
    [[[[app.bundleURL URLByResolvingSymlinksInPath] URLByDeletingLastPathComponent] lastPathComponent]
      hasPrefix:@"sengen-k1-client-native-"];
}

static BOOL K1NativeHost(void) {
  NSRunningApplication *app = [[NSWorkspace sharedWorkspace] frontmostApplication];
  if (![app.bundleIdentifier isEqualToString:K1HostID]) return NO;
  NSURL *bundle = [app.bundleURL URLByResolvingSymlinksInPath];
  NSURL *parent = [bundle URLByDeletingLastPathComponent];
  if (![[parent lastPathComponent] hasPrefix:@"sengen-k1-client-native-"]) return NO;
  struct stat st;
  return lstat([[parent path] fileSystemRepresentation], &st) == 0 &&
    S_ISDIR(st.st_mode) && st.st_uid == getuid() && (st.st_mode & 0777) == 0700;
}

static BOOL K1NativeScope(IMKInputSessionController *ctl, id<IMKTextInput> c,
                         pid_t pid, uint64_t gen) {
  if (!_IMKSwift_syntheticReadProbeAllowed || ![NSThread isMainThread] ||
      ![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"dev.yorkson99.inputmethod.SengenSTG"] ||
      !K1NativeHost() || K1ClientFailure(c,pid)) return NO;
  IMKControllerLifetimeTracker *tracker = [IMKControllerLifetimeTracker shared];
  if (!gen || ![tracker isAddressAlive:(uintptr_t)ctl] ||
      [tracker generationForAddress:(uintptr_t)ctl] != gen ||
      !_IMKSwift_syntheticReadProbeAllowed()) return NO;
  TISInputSourceRef source = TISCopyCurrentKeyboardInputSource();
  if (!source) return NO;
  CFStringRef bundle = (CFStringRef)TISGetInputSourceProperty(source,kTISPropertyBundleID);
  CFStringRef mode = (CFStringRef)TISGetInputSourceProperty(source,kTISPropertyInputSourceID);
  BOOL own = bundle && mode && CFEqual(bundle,CFSTR("dev.yorkson99.inputmethod.SengenSTG")) &&
    CFEqual(mode,CFSTR("dev.yorkson99.inputmethod.SengenSTG.IMECHT"));
  CFRelease(source);
  return own && K1ClientFailure(c,pid) == NULL;
}

static BOOL K1ExactUTF16(NSString *a, NSString *b) {
  if (!a || !b || a.length != b.length) return NO;
  for (NSUInteger i=0; i<a.length; ++i)
    if ([a characterAtIndex:i] != [b characterAtIndex:i]) return NO;
  return YES;
}
static NSString *K1NativeFixture(NSString *middle) {
  return [NSString stringWithFormat:@"甲😀%@右界",middle];
}
static NSRange K1NativeCaret(NSString *middle) {
  return NSMakeRange(3+middle.length,0);
}
#define K1_NATIVE_SUPPORTS(c,sel) [(id<NSObject>)(c) respondsToSelector:@selector(sel)]
static void K1NativeLog(const char *stage) {
  os_log_with_type(os_log_create("dev.yorkson99.inputmethod.SengenSTG","K1Acceptance"),
                   OS_LOG_TYPE_DEFAULT,"r46 %{public}s",stage);
}

// Reads are independent of mark/identifier availability. For writes, reject
// conflicting evidence, require exact full fixture and stable caret/mark.
static K1FixtureEvidence K1NativeEvidenceForFixture(IMKInputSessionController *ctl, id<IMKTextInput> c,
    pid_t pid, uint64_t gen, NSString *middle, NSString *expected, NSRange caret,
    const char *side, NSRange *reportedMark) {
  K1FixtureEvidence e = {0};
  e.mark = K1MarkUnknown;
  NSRange initialMark = NSMakeRange(NSNotFound,NSNotFound);
  if (reportedMark) *reportedMark = initialMark;
  NSRange range = NSMakeRange(0,expected.length);
  BOOL markRead = NO, selectedRead = NO;
  os_log_t logger = os_log_create("dev.yorkson99.inputmethod.SengenSTG","K1Acceptance");
  #define K1_NATIVE_CHECK() do { if (!K1NativeScope(ctl,c,pid,gen)) { \
    K1NativeLog("scope_rejected"); return e; } } while (0)
  K1_NATIVE_CHECK();
  @try {
    if (K1_NATIVE_SUPPORTS(c,selectedRange)) {
      NSRange selected = [c selectedRange]; selectedRead = YES;
      e.selection = NSEqualRanges(selected,caret);
      os_log_with_type(logger,OS_LOG_TYPE_DEFAULT,"r46 side=%{public}s selected=%{public}llu,%{public}llu",
        side,(unsigned long long)selected.location,(unsigned long long)selected.length);
    } else K1NativeLog("selected_unsupported");
  } @catch (NSException *ex) { (void)ex; K1NativeLog("selected_exception"); }
  K1_NATIVE_CHECK();
  @try {
    if (K1_NATIVE_SUPPORTS(c,markedRange)) {
      initialMark = [c markedRange]; markRead = YES;
      if (initialMark.length == 0) e.mark = K1MarkEmpty;
      else if (initialMark.length != NSNotFound) e.mark = K1MarkPresent;
      if (reportedMark) *reportedMark = initialMark;
      os_log_with_type(logger,OS_LOG_TYPE_DEFAULT,"r46 side=%{public}s marked=%{public}llu,%{public}llu",
        side,(unsigned long long)initialMark.location,(unsigned long long)initialMark.length);
    } else K1NativeLog("marked_unsupported");
  } @catch (NSException *ex) { (void)ex; K1NativeLog("marked_exception"); }
  K1_NATIVE_CHECK();
  @try {
    if (K1_NATIVE_SUPPORTS(c,length)) {
      NSInteger n = [c length]; e.lengthExact = n == (NSInteger)expected.length;
      if (n >= 0 && n != (NSInteger)NSNotFound && !e.lengthExact) e.conflict = true;
      os_log_with_type(logger,OS_LOG_TYPE_DEFAULT,"r46 side=%{public}s length=%{public}lld",
        side,(long long)n);
    } else K1NativeLog("length_unsupported");
  } @catch (NSException *ex) { (void)ex; K1NativeLog("length_exception"); }
  K1_NATIVE_CHECK();
  @try {
    if (K1_NATIVE_SUPPORTS(c,stringFromRange:actualRange:)) {
      NSRange actual = NSMakeRange(NSNotFound,NSNotFound);
      NSString *read = [c stringFromRange:range actualRange:&actual];
      e.plainExact = NSEqualRanges(actual,range) && K1ExactUTF16(read,expected);
      if (read && NSEqualRanges(actual,range) && !e.plainExact) e.conflict = true;
      if (read && actual.location != NSNotFound && actual.length != NSNotFound &&
          !NSEqualRanges(actual,range)) e.conflict = true;
      os_log_with_type(logger,OS_LOG_TYPE_DEFAULT,
        "r46 side=%{public}s plain_available=%{public}d actual=%{public}llu,%{public}llu exact=%{public}d",
        side,read != nil,(unsigned long long)actual.location,(unsigned long long)actual.length,e.plainExact);
    } else K1NativeLog("plain_unsupported");
  } @catch (NSException *ex) { (void)ex; K1NativeLog("plain_exception"); }
  K1_NATIVE_CHECK();
  @try {
    if (K1_NATIVE_SUPPORTS(c,attributedSubstringFromRange:)) {
      NSString *read = [[c attributedSubstringFromRange:range] string];
      e.attributedExact = K1ExactUTF16(read,expected);
      if (read && !e.attributedExact) e.conflict = true;
      os_log_with_type(logger,OS_LOG_TYPE_DEFAULT,"r46 side=%{public}s attributed_available=%{public}d exact=%{public}d",
        side,read != nil,e.attributedExact);
    } else K1NativeLog("attributed_unsupported");
  } @catch (NSException *ex) { (void)ex; K1NativeLog("attributed_exception"); }
  K1_NATIVE_CHECK();
  @try {
    e.stable = selectedRead && NSEqualRanges([c selectedRange],caret);
    if (markRead) e.stable = e.stable && NSEqualRanges([c markedRange],initialMark);
    // An exception or absent markedRange is never classified as empty.
    if (!markRead && K1_NATIVE_SUPPORTS(c,markedRange)) e.stable = false;
  } @catch (NSException *ex) { (void)ex; e.stable = false; K1NativeLog("recheck_exception"); }
  e.scope = K1NativeScope(ctl,c,pid,gen);
  os_log_with_type(logger,OS_LOG_TYPE_DEFAULT,
    "r46 side=%{public}s expected_middle_units=%{public}lu selection=%{public}d stable=%{public}d mark=%{public}d length_exact=%{public}d plain=%{public}d attributed=%{public}d conflict=%{public}d scope=%{public}d",
    side,(unsigned long)middle.length,e.selection,e.stable,e.mark,e.lengthExact,e.plainExact,e.attributedExact,e.conflict,e.scope);
  #undef K1_NATIVE_CHECK
  return e;
}

static K1FixtureEvidence K1NativeEvidence(IMKInputSessionController *ctl, id<IMKTextInput> c,
    pid_t pid, uint64_t gen, NSString *middle, const char *side, NSRange *reportedMark) {
  return K1NativeEvidenceForFixture(ctl,c,pid,gen,middle,K1NativeFixture(middle),
    K1NativeCaret(middle),side,reportedMark);
}

// Return -1 for existing normal dispatch, 1 for consumed research keys.
// A pending scalar transaction belongs only to this controller generation.
static int K1NativeCallback(IMKInputSessionController *ctl, NSEvent *event, id<IMKTextInput> c) {
  if (!_IMKSwift_syntheticReadProbeAllowed || !event || ![NSThread isMainThread]) return -1;
  NSData *token = objc_getAssociatedObject(ctl,&kK1NativePendingKey);
  BOOL pending = token.length == sizeof(K1NativePending);
  if (event.type != NSEventTypeKeyDown && event.type != NSEventTypeKeyUp) {
    if (pending) K1NativeInvalidate(ctl);
    return -1;
  }
  unsigned short key = event.keyCode;
  BOOL explicitKey = key == kVK_F15 || key == kVK_F16 || key == kVK_F17 || key == kVK_F18;
  BOOL completionKey = key == kVK_Escape || key == kVK_Return;
  if (!explicitKey && !completionKey && !pending) return -1;
  if (!K1NativeHostPath()) { if (pending) K1NativeClear(ctl); return -1; }
  if (!K1NativeHost()) { K1NativeClear(ctl); K1NativeLog("host_path_refused"); return 1; }
  if (event.type == NSEventTypeKeyUp && (explicitKey || completionKey)) return 1;
  if (event.type != NSEventTypeKeyDown) return -1;
  if (!explicitKey && !completionKey) {
    if (pending) { K1NativeClear(ctl); K1NativeLog("unexpected_key_invalidated"); }
    return -1;
  }
  if (event.modifierFlags & (NSEventModifierFlagShift|NSEventModifierFlagControl|
      NSEventModifierFlagOption|NSEventModifierFlagCommand)) {
    K1NativeClear(ctl); K1NativeLog("modified_trigger_refused"); return 1;
  }
  pid_t pid = [[NSWorkspace sharedWorkspace] frontmostApplication].processIdentifier;
  uint64_t gen = [[IMKControllerLifetimeTracker shared] generationForAddress:(uintptr_t)ctl];
  uint64_t epoch = K1NativeEpoch(ctl);
  @try {
    if (!K1NativeScope(ctl,c,pid,gen)) {
      K1NativeClear(ctl); K1NativeLog("initial_scope_refused");
      // Do not fall through to Swift's older F16 mutation in the dedicated host.
      return 1;
    }
    os_log_with_type(os_log_create("dev.yorkson99.inputmethod.SengenSTG","K1Acceptance"),
      OS_LOG_TYPE_DEFAULT,"r46 callback key=%{public}u uptime=%{public}.6f",
      (unsigned int)key,[[NSProcessInfo processInfo] systemUptime]);
    if (key == kVK_F17) {
      K1CompareCallback(ctl,event,c);
      // Host uses F17 at BASE, committed English, marked and committed Chinese.
      // Probe each fixed candidate independently; never use reads to arm writes.
      NSArray *middles = @[@"",@"su3",@"你"];
      for (NSString *middle in middles) {
        (void)K1NativeEvidence(ctl,c,pid,gen,middle,"sender",NULL);
        @try {
          id<IMKTextInput> proxy = [ctl client];
          (void)K1NativeEvidence(ctl,proxy,pid,gen,middle,"proxy",NULL);
        } @catch (NSException *ex) { (void)ex; K1NativeLog("proxy_exception"); }
      }
      return 1;
    }
    if (key == kVK_F16 || key == kVK_F15) {
      if (pending) { K1NativeLog("write_refused_pending"); return 1; }
      NSString *middle = key == kVK_F16 ? @"su3" : @"";
      K1FixtureEvidence e = K1NativeEvidence(ctl,c,pid,gen,middle,"write",NULL);
      if (!K1SyntheticWriteAllowed(e,true) || !K1NativeScope(ctl,c,pid,gen) || K1NativeEpoch(ctl) != epoch) {
        K1NativeLog("write_refused_fixture"); return 1;
      }
      if (e.mark == K1MarkUnknown) K1NativeLog("synthetic_only_unknown_mark");
      if (key == kVK_F15) {
        if (!K1_NATIVE_SUPPORTS(c,insertText:replacementRange:)) { K1NativeLog("commit_unsupported"); return 1; }
        K1NativeLog("commit_dispatch");
        [c insertText:@"你" replacementRange:NSMakeRange(3,0)];
      } else {
        if (!K1_NATIVE_SUPPORTS(c,setMarkedText:selectionRange:replacementRange:)) {
          K1NativeLog("replace_unsupported"); return 1;
        }
        K1NativeLog("replace_dispatch");
        [c setMarkedText:[[[NSAttributedString alloc] initWithString:@"你"] autorelease]
          selectionRange:NSMakeRange(1,0) replacementRange:NSMakeRange(3,3)];
        if (K1NativeScope(ctl,c,pid,gen) && K1NativeEpoch(ctl) == epoch) {
          K1NativePending next = {pid,gen,epoch,[[NSProcessInfo processInfo] systemUptime]+30.0};
          objc_setAssociatedObject(ctl,&kK1NativePendingKey,
            [NSData dataWithBytes:&next length:sizeof(next)],OBJC_ASSOCIATION_RETAIN);
        }
      }
      return 1;
    }
    K1NativePending old = {0};
    if (pending) [token getBytes:&old length:sizeof(old)];
    K1NativeClear(ctl); // one shot, even if rejected
    BOOL same = pending && old.pid == pid && old.generation == gen && old.epoch == epoch &&
      [[NSProcessInfo processInfo] systemUptime] <= old.deadline;
    NSRange mark = NSMakeRange(NSNotFound,NSNotFound);
    K1FixtureEvidence e = K1NativeEvidence(ctl,c,pid,gen,@"你","restore",&mark);
    if (!K1SyntheticRestoreAllowed(e,true,same,NSEqualRanges(mark,NSMakeRange(3,1))) ||
        !K1NativeScope(ctl,c,pid,gen) || K1NativeEpoch(ctl) != epoch ||
        !K1_NATIVE_SUPPORTS(c,insertText:replacementRange:)) {
      K1NativeLog("restore_or_commit_refused"); return 1;
    }
    NSRange range = key == kVK_Escape ? NSMakeRange(NSNotFound,0) : NSMakeRange(3,1);
    K1NativeLog(key == kVK_Escape ? "restore_sentinel_dispatch" :
      key == kVK_F18 ? "restore_explicit_dispatch" : "marked_commit_dispatch");
    [c insertText:(key == kVK_Return ? @"你" : @"su3") replacementRange:range];
    return 1;
  } @catch (NSException *ex) {
    (void)ex; K1NativeClear(ctl); K1NativeLog("callback_exception"); return 1;
  }
}
// MARK: - R47 guarded disposable-host experiments
// A separate path; R46 and normal product authorization remain unchanged.
// The host refuses any mutation unless its own NSTextView independently
// verifies the exact current fixture, selection, owned mark and incoming range.
static NSString *K1R47Case(void) {
  NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
  if (![app.bundleIdentifier isEqualToString:K1HostID]) return nil;
  NSString *parent = app.bundleURL.URLByResolvingSymlinksInPath.URLByDeletingLastPathComponent.lastPathComponent;
  NSString *prefix = @"sengen-k1-client-native-r47-";
  if (![parent hasPrefix:prefix]) return nil;
  // R48: the external runner verifies signed host metadata. Do not read
  // another application's bundle from the STG sandbox; the exact case
  // and PID/path must instead match the container-local ticket below.
  for (NSString *name in @[@"commit-explicit",@"commit-sentinel",@"escape-zero",@"escape-sentinel",
      @"explicit",@"return",@"coordinate-short",@"coordinate-long",@"negative"]) {
    if ([parent hasPrefix:[NSString stringWithFormat:@"%@%@-",prefix,name]]) return name;
  }
  return @""; // invalid R47 path must not fall through to the R46 writer
}
static NSString *K1R47Left(NSString *name) {
  if ([name isEqualToString:@"coordinate-short"]) return @"甲😀乙";
  if ([name isEqualToString:@"coordinate-long"]) return @"甲";
  return @"甲😀";
}
static NSString *K1R47Original(NSString *name) {
  if ([name isEqualToString:@"coordinate-short"]) return @"a";
  if ([name isEqualToString:@"coordinate-long"]) return @"su3cl3";
  return @"su3";
}
static K1FixtureEvidence K1R47Evidence(IMKInputSessionController *ctl,id<IMKTextInput> c,
    pid_t pid,uint64_t gen,NSString *left,NSString *middle,const char *side,NSRange *mark) {
  NSString *expected = [NSString stringWithFormat:@"%@%@右界",left,middle];
  return K1NativeEvidenceForFixture(ctl,c,pid,gen,middle,expected,
    NSMakeRange(left.length+middle.length,0),side,mark);
}
static void K1R47Log(const char *stage) {
  os_log_with_type(os_log_create("dev.yorkson99.inputmethod.SengenSTG","K1Acceptance"),
                   OS_LOG_TYPE_DEFAULT,"r48 %{public}s",stage);
}
// Diagnose the exact R46 guard without changing its success predicate.
static const char *K1R48ScopeFailure(IMKInputSessionController *ctl,id<IMKTextInput> c,pid_t pid,uint64_t gen) {
  if (K1NativeScope(ctl,c,pid,gen)) return NULL;
  if (!_IMKSwift_syntheticReadProbeAllowed) return "scope_permit_hook_missing";
  if (![NSThread isMainThread]) return "scope_thread";
  if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"dev.yorkson99.inputmethod.SengenSTG"])
    return "scope_stg_bundle";
  if (!K1NativeHost()) return "scope_host_path_or_owner";
  const char *clientFailure=K1ClientFailure(c,pid);
  if (clientFailure) return clientFailure;
  IMKControllerLifetimeTracker *tracker=[IMKControllerLifetimeTracker shared];
  if (!gen || ![tracker isAddressAlive:(uintptr_t)ctl]) return "scope_controller_dead";
  if ([tracker generationForAddress:(uintptr_t)ctl]!=gen) return "scope_generation";
  if (!_IMKSwift_syntheticReadProbeAllowed()) return "scope_runtime_permit";
  TISInputSourceRef source=TISCopyCurrentKeyboardInputSource();
  if (!source) return "scope_source_missing";
  CFStringRef bundle=(CFStringRef)TISGetInputSourceProperty(source,kTISPropertyBundleID);
  CFStringRef mode=(CFStringRef)TISGetInputSourceProperty(source,kTISPropertyInputSourceID);
  BOOL bundleOK=bundle && CFEqual(bundle,CFSTR("dev.yorkson99.inputmethod.SengenSTG"));
  BOOL modeOK=mode && CFEqual(mode,CFSTR("dev.yorkson99.inputmethod.SengenSTG.IMECHT"));
  CFRelease(source);
  if (!bundleOK) return "scope_source_bundle";
  if (!modeOK) return "scope_source_mode";
  return "scope_changed_during_check";
}

static const char *K1R48EvidenceFailure(K1FixtureEvidence e,BOOL completion,K1CoordinateClass coordinate) {
  if (!e.scope) return "evidence_scope";
  if (!e.selection) return "evidence_selection";
  if (!e.stable) return "evidence_unstable";
  if (e.conflict) return "evidence_conflict";
  if (!K1FixtureVerified(e)) return "evidence_content_unverified";
  if (!completion) return e.mark==K1MarkPresent?"evidence_existing_mark":"evidence_write_refused";
  if (e.mark!=K1MarkPresent) return "evidence_mark_not_present";
  if (!e.lengthExact) return "evidence_length";
  if (!e.plainExact) return "evidence_plain";
  if (!e.attributedExact) return "evidence_attributed";
  if (coordinate==K1CoordinateUnknown) return "evidence_coordinate_unknown";
  if (coordinate==K1CoordinateOther) return "evidence_coordinate_other";
  return "evidence_completion_refused";
}

// One F15 attempt per disposable STG process, even if delivery throws.
// Only the already-permitted fixed research callback below can reach it.
static BOOL kK1R52CommitAttempted = NO;

static int K1R47Callback(IMKInputSessionController *ctl,NSEvent *event,id<IMKTextInput> c) {
  if (!_IMKSwift_syntheticReadProbeAllowed || !event || ![NSThread isMainThread]) return -1;
  if (event.type != NSEventTypeKeyDown && event.type != NSEventTypeKeyUp) return -1;
  unsigned short key = event.keyCode;
  BOOL trigger = key==kVK_F15 || key==kVK_F16 || key==kVK_F17 || key==kVK_F18 ||
    key==kVK_Escape || key==kVK_Return;
  if (!trigger) return -1;
  NSString *name = K1R47Case();
  if (!name) return -1;
  if (event.type==NSEventTypeKeyUp) return 1;
  os_log_with_type(os_log_create("dev.yorkson99.inputmethod.SengenSTG","K1Acceptance"),
    OS_LOG_TYPE_DEFAULT,"r48 entry case=%{public}s key=%{public}u uptime=%{public}.6f",
    name.length?name.UTF8String:"invalid",(unsigned int)key,NSProcessInfo.processInfo.systemUptime);
  if (!name.length) { K1NativeInvalidate(ctl); K1R47Log("case_path_invalid"); return 1; }
  if (event.isARepeat) { K1NativeInvalidate(ctl); K1R47Log("repeat_refused"); return 1; }
  if (event.modifierFlags & (NSEventModifierFlagShift|NSEventModifierFlagControl|
      NSEventModifierFlagOption|NSEventModifierFlagCommand)) {
    K1NativeInvalidate(ctl); K1R47Log("modifiers_refused"); return 1;
  }
  pid_t pid=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
  uint64_t gen=[[IMKControllerLifetimeTracker shared] generationForAddress:(uintptr_t)ctl];
  uint64_t epoch=K1NativeEpoch(ctl);
  NSData *token=objc_getAssociatedObject(ctl,&kK1NativePendingKey);
  BOOL pending=token.length==sizeof(K1NativePending);
  @try {
    const char *scopeFailure=K1R48ScopeFailure(ctl,c,pid,gen);
    if (scopeFailure) { K1NativeInvalidate(ctl); K1R47Log(scopeFailure); return 1; }
    if (!_IMKSwift_syntheticCaseAuthorization) {
      K1NativeInvalidate(ctl); K1R47Log("ticket_hook_missing"); return 1;
    }
    NSString *path=NSWorkspace.sharedWorkspace.frontmostApplication.bundleURL.URLByResolvingSymlinksInPath.path;
    NSString *grant=_IMKSwift_syntheticCaseAuthorization(name,path?:@"",pid,0);
    if (![grant hasPrefix:@"ok:"]) {
      K1NativeInvalidate(ctl); K1R47Log(grant.UTF8String?:"ticket_nil"); return 1;
    }
    NSDictionary *ready=objc_getAssociatedObject(ctl,&kK1R48ReadyKey);
    BOOL isReady=[ready[@"grant"] isEqualToString:grant] && [ready[@"pid"] intValue]==pid &&
      [ready[@"gen"] unsignedLongLongValue]==gen && [ready[@"epoch"] unsignedLongLongValue]==epoch;
    if (kK1R48ConsumedGrant && ![kK1R48ConsumedGrant isEqualToString:grant]) {
      K1NativeInvalidate(ctl); K1R47Log("case_process_already_used"); return 1;
    }
    if (key!=kVK_F17 && !isReady) {
      K1NativeInvalidate(ctl); K1R47Log("entry_read_not_verified"); return 1;
    }
    if (isReady && ![_IMKSwift_syntheticCaseAuthorization(name,path,pid,2) isEqualToString:grant]) {
      K1NativeInvalidate(ctl); K1R47Log("ready_missing_or_changed"); return 1;
    }
    os_log_t logger=os_log_create("dev.yorkson99.inputmethod.SengenSTG","K1Acceptance");
    os_log_with_type(logger,OS_LOG_TYPE_DEFAULT,"r47 case=%{public}s key=%{public}u uptime=%{public}.6f",
      name.UTF8String,(unsigned int)key,NSProcessInfo.processInfo.systemUptime);
    NSString *left=K1R47Left(name), *original=K1R47Original(name);
    BOOL commitCase=[name hasPrefix:@"commit-"];
    BOOL coordinateCase=[name hasPrefix:@"coordinate-"];
    BOOL negative=[name isEqualToString:@"negative"];
    if (key==kVK_F17) {
      NSString *entryMiddle=(commitCase || negative)?@"":original;
      BOOL entryRead=NO;
      for (NSString *middle in @[@"",original,@"你"]) {
        NSRange raw=NSMakeRange(NSNotFound,NSNotFound);
        K1FixtureEvidence e=K1R47Evidence(ctl,c,pid,gen,left,middle,"r47_sender",&raw);
        K1CoordinateClass coordinate=K1ClassifyCoordinate(raw.location,raw.length,left.length,
          original.length,1,NSNotFound);
        os_log_with_type(logger,OS_LOG_TYPE_DEFAULT,
          "r47 case=%{public}s candidate_units=%{public}lu verified=%{public}d coordinate=%{public}d start=%{public}lu old_caret=%{public}lu",
          name.UTF8String,(unsigned long)middle.length,K1FixtureVerified(e),coordinate,
          (unsigned long)left.length,(unsigned long)(left.length+original.length));
        @try {
          id<IMKTextInput> proxy=[ctl client];
          K1FixtureEvidence other=K1R47Evidence(ctl,proxy,pid,gen,left,middle,"r47_proxy",NULL);
          if ([middle isEqualToString:entryMiddle]) {
            entryRead=K1FixtureVerified(e) && e.plainExact && e.attributedExact &&
              K1FixtureVerified(other) && other.plainExact && other.attributedExact &&
              e.mark!=K1MarkPresent && other.mark!=K1MarkPresent;
          }
        } @catch(NSException *ex) { (void)ex; K1R47Log("proxy_exception"); }
      }
      if (!isReady) {
        // A previously consumed ticket cannot re-arm after an activation change.
        if (kK1R48ConsumedGrant ||
            [_IMKSwift_syntheticCaseAuthorization(name,path,pid,2) isEqualToString:grant]) {
          K1R47Log("readonly_after_invalidation"); return 1;
        }
        if (!entryRead) { K1NativeInvalidate(ctl); K1R47Log("entry_read_evidence_refused"); return 1; }
        if (!K1NativeScope(ctl,c,pid,gen) || K1NativeEpoch(ctl)!=epoch) {
          K1NativeInvalidate(ctl); K1R47Log("entry_scope_changed"); return 1;
        }
        kK1R48ConsumedGrant=[grant copy]; // even a failed ack cannot be retried in this process
        NSString *ack=_IMKSwift_syntheticCaseAuthorization(name,path,pid,1);
        if (![ack isEqualToString:grant]) {
          K1NativeInvalidate(ctl); K1R47Log([ack hasPrefix:@"ok:"]?"ticket_changed":(ack.UTF8String?:"ready_nil"));
          return 1;
        }
        objc_setAssociatedObject(ctl,&kK1R48ReadyKey,
          @{@"grant":grant,@"pid":@(pid),@"gen":@(gen),@"epoch":@(epoch)},OBJC_ASSOCIATION_RETAIN);
        K1R47Log("entry_read_verified");
      }
      return 1;
    }
    if (key==kVK_F15 || key==kVK_F16) {
      if (pending) { K1R47Log("write_refused_pending"); return 1; }
      if ((key==kVK_F15 && !commitCase) || (key==kVK_F16 && commitCase)) {
        K1R47Log("write_refused_case"); return 1;
      }
      NSString *middle=key==kVK_F15 ? @"" : original;
      K1FixtureEvidence e=K1R47Evidence(ctl,c,pid,gen,left,middle,"r47_write",NULL);
      if (!K1SyntheticWriteAllowed(e,true)) { K1R47Log(K1R48EvidenceFailure(e,NO,K1CoordinateUnknown)); return 1; }
      if (!K1NativeScope(ctl,c,pid,gen) || K1NativeEpoch(ctl)!=epoch) {
        K1NativeInvalidate(ctl); K1R47Log("write_scope_changed"); return 1;
      }
      if (![_IMKSwift_syntheticCaseAuthorization(name,path,pid,2) isEqualToString:grant]) {
        K1NativeInvalidate(ctl); K1R47Log("write_ticket_changed"); return 1;
      }
      if (key==kVK_F15) {
        if (!K1_NATIVE_SUPPORTS(c,insertText:replacementRange:)) { K1R47Log("insert_unsupported"); return 1; }
        NSRange range=[name isEqualToString:@"commit-sentinel"] ?
          NSMakeRange(NSNotFound,NSNotFound) : NSMakeRange(left.length,0);
        // R52 changes only the client arm, not the case's historical range.
        // The product bridge resolves [self client]; compare this arm against
        // the Build33 sender baseline, in a separately authorized STG build.
        id<IMKTextInput> proxy=[ctl client];
        if (!proxy || !K1_NATIVE_SUPPORTS(proxy,insertText:replacementRange:)) {
          K1R47Log("r52_proxy_insert_unsupported"); return 1;
        }
        K1FixtureEvidence pe=K1R47Evidence(ctl,proxy,pid,gen,left,middle,"r52_proxy_write",NULL);
        BOOL sameScope=K1NativeScope(ctl,c,pid,gen) && K1NativeScope(ctl,proxy,pid,gen) &&
          K1NativeEpoch(ctl)==epoch;
        if (!K1R52ProxyCommitAllowed(e,pe,true,sameScope,!kK1R52CommitAttempted)) {
          K1R47Log("r52_proxy_evidence_or_attempt_refused"); return 1;
        }
        if (![_IMKSwift_syntheticCaseAuthorization(name,path,pid,2) isEqualToString:grant]) {
          K1NativeInvalidate(ctl); K1R47Log("r52_proxy_ticket_changed"); return 1;
        }
        // No fallback to sender, no retry, no proxy retained across callbacks.
        kK1R52CommitAttempted=YES;
        os_log_with_type(logger,OS_LOG_TYPE_DEFAULT,
          "r52 proxy_commit same_object=%{public}d range=%{public}llu,%{public}llu",
          proxy==c,(unsigned long long)range.location,(unsigned long long)range.length);
        K1R47Log("r52_proxy_commit_dispatch");
        @try {
          [proxy insertText:@"你" replacementRange:range];
          K1R47Log("r52_proxy_commit_returned");
        } @catch (NSException *ex) {
          (void)ex; K1NativeInvalidate(ctl); K1R47Log("r52_proxy_commit_exception");
        }
      } else {
        if (!K1_NATIVE_SUPPORTS(c,setMarkedText:selectionRange:replacementRange:)) {
          K1R47Log("replace_unsupported"); return 1;
        }
        K1R47Log("replace_dispatch");
        [c setMarkedText:[[[NSAttributedString alloc] initWithString:@"你"] autorelease]
          selectionRange:NSMakeRange(1,0) replacementRange:NSMakeRange(left.length,original.length)];
        if (K1NativeScope(ctl,c,pid,gen) && K1NativeEpoch(ctl)==epoch) {
          K1NativePending next={pid,gen,epoch,NSProcessInfo.processInfo.systemUptime+30.0};
          objc_setAssociatedObject(ctl,&kK1NativePendingKey,
            [NSData dataWithBytes:&next length:sizeof(next)],OBJC_ASSOCIATION_RETAIN);
        }
      }
      return 1;
    }
    K1NativePending old={0};
    if (pending) [token getBytes:&old length:sizeof(old)];
    K1NativeClear(ctl);
    BOOL correctKey=(key==kVK_Escape && [name hasPrefix:@"escape-"]) ||
      (key==kVK_F18 && [name isEqualToString:@"explicit"]) ||
      (key==kVK_Return && [name isEqualToString:@"return"]);
    BOOL same=pending && old.pid==pid && old.generation==gen && old.epoch==epoch &&
      NSProcessInfo.processInfo.systemUptime<=old.deadline;
    if (!pending) { K1R47Log("completion_no_pending"); return 1; }
    if (!same) { K1R47Log("completion_transaction_changed_or_expired"); return 1; }
    if (!correctKey || coordinateCase || negative || commitCase) { K1R47Log("completion_refused_case"); return 1; }
    NSRange mark=NSMakeRange(NSNotFound,NSNotFound);
    K1FixtureEvidence e=K1R47Evidence(ctl,c,pid,gen,left,@"你","r47_restore",&mark);
    K1CoordinateClass coordinate=K1ClassifyCoordinate(mark.location,mark.length,left.length,
      original.length,1,NSNotFound);
    // Unknown/other coordinate, conflicting content, or unstable scope always refuse.
    // Old-caret is NOT converted to a document range. Only the dedicated R47
    // host may independently check its actual mark and accept this request.
    if (!K1GuardedResearchRequest(e,true,same,coordinate)) {
      K1R47Log(K1R48EvidenceFailure(e,YES,coordinate)); return 1;
    }
    if (!K1NativeScope(ctl,c,pid,gen) || K1NativeEpoch(ctl)!=epoch) {
      K1NativeInvalidate(ctl); K1R47Log("completion_scope_changed"); return 1;
    }
    if (![_IMKSwift_syntheticCaseAuthorization(name,path,pid,2) isEqualToString:grant]) {
      K1NativeInvalidate(ctl); K1R47Log("completion_ticket_changed"); return 1;
    }
    if (!K1_NATIVE_SUPPORTS(c,insertText:replacementRange:)) {
      K1R47Log("completion_insert_unsupported"); return 1;
    }
    NSRange range=key==kVK_Escape ?
      NSMakeRange(NSNotFound,[name isEqualToString:@"escape-zero"]?0:NSNotFound) :
      NSMakeRange(left.length,1);
    os_log_with_type(logger,OS_LOG_TYPE_DEFAULT,
      "r47 guarded_completion_dispatch coordinate=%{public}d range=%{public}llu,%{public}llu",
      coordinate,(unsigned long long)range.location,(unsigned long long)range.length);
    [c insertText:(key==kVK_Return?@"你":original) replacementRange:range];
    return 1;
  } @catch(NSException *ex) {
    (void)ex; K1NativeInvalidate(ctl); K1R47Log("callback_exception"); return 1;
  }
}

#undef K1_NATIVE_SUPPORTS

@interface IMKInputSessionController (A2Private)
- (void)recoveryA2Poll;
- (BOOL)recoveryA2LocalLive:(id<IMKTextInput>)client lease:(NSDictionary *)lease;
- (BOOL)recoveryA2LeaseLive:(NSDictionary *)lease;
- (void)recoveryA2DropReceipt:(NSString *)reason;
- (BOOL)recoveryA2Live:(id<IMKTextInput>)client lease:(NSDictionary *)lease;
- (void)recoveryA2Mark:(NSAttributedString *)text selection:(NSRange)selection lease:(NSMutableDictionary *)lease;
- (void)recoveryA2Commit:(NSString *)text lease:(NSDictionary *)lease;
@end

@implementation IMKInputSessionController

// MARK: - Class Method: One-time Block Configuration (called from Swift at startup)

+ (void)IMKSwift_configureWithActivatingServer:(nullable void (^)(uintptr_t))blk {
  if (_IMKSwift_onActivatingServer != blk) {
    [_IMKSwift_onActivatingServer release];
    _IMKSwift_onActivatingServer = [blk copy];
  }
}
+ (void)IMKSwift_configureWithDeactivatingServer:(nullable void (^)(uintptr_t))blk {
  if (_IMKSwift_onDeactivatingServer != blk) {
    [_IMKSwift_onDeactivatingServer release];
    _IMKSwift_onDeactivatingServer = [blk copy];
  }
}
+ (void)IMKSwift_configureWithDealloc:(nullable void (^)(uintptr_t))blk {
  if (_IMKSwift_onDealloc != blk) {
    [_IMKSwift_onDealloc release];
    _IMKSwift_onDealloc = [blk copy];
  }
}
+ (void)IMKSwift_configureWithShowingPreferences:(nullable void (^)(uintptr_t))blk {
  if (_IMKSwift_onShowingPreferences != blk) {
    [_IMKSwift_onShowingPreferences release];
    _IMKSwift_onShowingPreferences = [blk copy];
  }
}
+ (void)IMKSwift_configureWithHidingPallettes:(nullable void (^)(uintptr_t))blk {
  if (_IMKSwift_onHidingPallettes != blk) {
    [_IMKSwift_onHidingPallettes release];
    _IMKSwift_onHidingPallettes = [blk copy];
  }
}
+ (void)IMKSwift_configureWithInputControllerWillClose:(nullable void (^)(uintptr_t))blk {
  if (_IMKSwift_onInputControllerWillClose != blk) {
    [_IMKSwift_onInputControllerWillClose release];
    _IMKSwift_onInputControllerWillClose = [blk copy];
  }
}
+ (void)IMKSwift_configureWithProvidingSelectionRange:(nullable NSRange (^)(uintptr_t))blk {
  if (_IMKSwift_onProvidingSelectionRange != blk) {
    [_IMKSwift_onProvidingSelectionRange release];
    _IMKSwift_onProvidingSelectionRange = [blk copy];
  }
}
+ (void)IMKSwift_configureWithProvidingIMEMenu:(nullable NSMenu *_Nullable (^)(uintptr_t))blk {
  if (_IMKSwift_onProvidingIMEMenu != blk) {
    [_IMKSwift_onProvidingIMEMenu release];
    _IMKSwift_onProvidingIMEMenu = [blk copy];
  }
}
+ (void)IMKSwift_configureWithProvidingComposedString:(nullable id _Nullable (^)(uintptr_t))blk {
  if (_IMKSwift_onProvidingComposedString != blk) {
    [_IMKSwift_onProvidingComposedString release];
    _IMKSwift_onProvidingComposedString = [blk copy];
  }
}
+ (void)IMKSwift_configureWithAutoCommittingComposition:(nullable void (^)(uintptr_t))blk {
  if (_IMKSwift_onAutoCommittingComposition != blk) {
    [_IMKSwift_onAutoCommittingComposition release];
    _IMKSwift_onAutoCommittingComposition = [blk copy];
  }
}
+ (void)IMKSwift_configureWithProvidingRecognizedEvents:(nullable NSUInteger (^)(uintptr_t))blk {
  if (_IMKSwift_onProvidingRecognizedEvents != blk) {
    [_IMKSwift_onProvidingRecognizedEvents release];
    _IMKSwift_onProvidingRecognizedEvents = [blk copy];
  }
}
+ (void)IMKSwift_configureWithHandlingGivenNullableEvent:(nullable BOOL (^)(uintptr_t,
                                                                            uintptr_t))blk {
  if (_IMKSwift_onHandlingGivenNullableEvent != blk) {
    [_IMKSwift_onHandlingGivenNullableEvent release];
    _IMKSwift_onHandlingGivenNullableEvent = [blk copy];
  }
}
+ (void)IMKSwift_configureWithSyntheticReadProbeAllowed:(nullable BOOL (^)(void))blk {
  if (_IMKSwift_syntheticReadProbeAllowed != blk) {
    [_IMKSwift_syntheticReadProbeAllowed release];
    _IMKSwift_syntheticReadProbeAllowed = [blk copy];
  }
}
+ (void)IMKSwift_configureWithSyntheticCaseAuthorization:
    (nullable NSString * _Nonnull (^)(NSString * _Nonnull, NSString * _Nonnull, int32_t, int32_t))blk {
  if (_IMKSwift_syntheticCaseAuthorization != blk) {
    [_IMKSwift_syntheticCaseAuthorization release];
    _IMKSwift_syntheticCaseAuthorization = [blk copy];
  }
}
+ (void)IMKSwift_configureWithSettingObjCValue:(nullable void (^)(uintptr_t, intptr_t,
                                                                  uintptr_t))blk {
  if (_IMKSwift_onSettingObjCValue != blk) {
    [_IMKSwift_onSettingObjCValue release];
    _IMKSwift_onSettingObjCValue = [blk copy];
  }
}
+ (void)IMKSwift_configureWithLoggingHandler:(nullable void (^)(const char *_Nullable))blk {
  if (_IMKSwift_onLogging != blk) {
    [_IMKSwift_onLogging release];
    _IMKSwift_onLogging = [blk copy];
  }
}
+ (void)IMKSwift_configureWithServerControllerPruningDisabled:(nullable BOOL (^)(void))blk {
  if (_IMKSwift_serverControllerPruningDisabled != blk) {
    [_IMKSwift_serverControllerPruningDisabled release];
    _IMKSwift_serverControllerPruningDisabled = [blk copy];
  }
}
+ (void)IMKSwift_configureWithEvictedClientInvalidationDisabled:(nullable BOOL (^)(void))blk {
  if (_IMKSwift_evictedClientInvalidationDisabled != blk) {
    [_IMKSwift_evictedClientInvalidationDisabled release];
    _IMKSwift_evictedClientInvalidationDisabled = [blk copy];
  }
}
+ (void)IMKSwift_configureWithClientWrapperTerminationDisabled:(nullable BOOL (^)(void))blk {
  if (_IMKSwift_clientWrapperTerminationDisabled != blk) {
    [_IMKSwift_clientWrapperTerminationDisabled release];
    _IMKSwift_clientWrapperTerminationDisabled = [blk copy];
  }
}
+ (void)IMKSwift_configureWithControllerDelayedDeallocationDisabled:(nullable BOOL (^)(void))blk {
  if (_IMKSwift_controllerDelayedDeallocationDisabled != blk) {
    [_IMKSwift_controllerDelayedDeallocationDisabled release];
    _IMKSwift_controllerDelayedDeallocationDisabled = [blk copy];
  }
}

// MARK: - Lifecycle

- (void)dealloc {
  if (_IMKSwift_syntheticReadProbeAllowed) K1NativeInvalidate(self);
  if (_IMKSwift_onDealloc) {
    @autoreleasepool {
      _IMKSwift_onDealloc((uintptr_t)self);
    }
  }
  [self IMKSwift_cancelDelayedDealloc];
  [super dealloc];
}

// MARK: - Stale Controller Pruning & Generation Tracking

/// Removes the oldest stale non-current controller from
/// `IMKServer._private._controllers`, keeping that dictionary bounded.
///
/// CpLk toggling causes IMKServer to create a new DO/XPC proxy on every
/// activation.  Because `_controllers` is keyed by proxy memory address,
/// each toggle creates a new orphan entry — the old proxy is gone and its
/// `-sessionFinished:` will never fire.  This method evicts the oldest
/// non-current controller, keeping the dictionary bounded.
///
/// - Note: The historical `count` threshold was removed in Phase 113 follow-ups
///   (`8a734b4d`); the eviction is now unconditional on every initialisation.
///
/// @param server         The `IMKServer` whose `_controllers` dictionary to prune.
/// @param selfController The controller currently being initialised (excluded from eviction).
+ (void)IMKSwift_pruneStaleControllersOnServer:(IMKServer *)server
                                 excludingSelf:(id)selfController {
  @autoreleasepool {
    if (IMKSwiftIsDisabled(_IMKSwift_serverControllerPruningDisabled)) {
      IMKSwiftLog(@"Prune: skipped (disableServerControllerPruning)");
      return;
    }
    id serverPvt = [server valueForKey:@"_private"];
    NSMutableDictionary *ctls = [serverPvt valueForKey:@"_controllers"];
    if (!ctls) return;

    id currentCtl = [serverPvt valueForKey:@"_currentController"];
    IMKControllerLifetimeTracker *tracker = [IMKControllerLifetimeTracker shared];
    IMKSwiftLog(@"Prune: controllers=%lu current=%p self=%p", (unsigned long)[ctls count],
                (void *)currentCtl, (void *)selfController);

    // Find the oldest controller (lowest generation) that is safe to evict.
    id oldest = nil;
    uint64_t oldestGen = UINT64_MAX;
    for (id ctl in [ctls allValues]) {
      if (ctl == currentCtl || ctl == selfController) continue;
      uint64_t gen = [tracker generationForAddress:(uintptr_t)ctl];
      if (gen < oldestGen) {
        oldestGen = gen;
        oldest = ctl;
      }
    }
    if (!oldest) {
      IMKSwiftLog(@"Prune: nothing evictable (controllers=%lu)", (unsigned long)[ctls count]);
      return;
    }

    // Find the dictionary key for the oldest controller and remove it.
    for (id key in [ctls allKeys]) {
      if ([ctls objectForKey:key] == oldest) {
        uintptr_t evictedAddr = (uintptr_t)oldest;
        uint64_t evictedGen = oldestGen;
        [ctls removeObjectForKey:key];
        // The invalidation of the registration's client connection is the
        // aggressive half of the eviction, so it gets its own kill-switch:
        // the entry still leaves `_controllers`, yet the client connection
        // survives for whoever still holds it.
        if (IMKSwiftIsDisabled(_IMKSwift_evictedClientInvalidationDisabled)) {
          IMKSwiftLog(@"Prune: evicted addr=%p gen=%llu remaining=%lu (client connection kept)",
                      (void *)evictedAddr, (unsigned long long)evictedGen,
                      (unsigned long)[ctls count]);
        } else {
          if ([key respondsToSelector:@selector(invalidate)]) {
            [(id)key invalidate];
          }
          IMKSwiftLog(@"Prune: evicted addr=%p gen=%llu remaining=%lu", (void *)evictedAddr,
                      (unsigned long long)evictedGen, (unsigned long)[ctls count]);
        }
        break;
      }
    }
  }
}

// MARK: - Parity / Generation

+ (uint64_t)IMKSwift_currentGeneration {
  return [[IMKControllerLifetimeTracker shared] currentGeneration];
}

// MARK: - Initializer

- (instancetype)initWithServer:(IMKServer *)server
                      delegate:(nullable id)delegate
                        client:(id)inputClient {
  self = [super initWithServer:server delegate:delegate client:inputClient];
  if (self) {
    [[IMKControllerLifetimeTracker shared] trackController:self];
    // Construction supplies a real fresh controller generation. A missing
    // activation callback can admit read-only evidence, never a write.
    objc_setAssociatedObject(self,&kRecoveryActivationEpochKey,@1,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    IMKSwiftLog(@"ControllerInit: addr=%p gen=%llu", (void *)self,
                (unsigned long long)[[IMKControllerLifetimeTracker shared]
                    generationForAddress:(uintptr_t)self]);
    // Which pair of IMK classes this process actually received.  The system
    // picks them through `+subclass` at runtime (see the header's caveat), so
    // this is the only way to tell a legacy server from a modern one at the
    // scene of a bug report.
    IMKSwiftLog(@"ServerFlavor: server=%@ client=%@", NSStringFromClass([server class]),
                NSStringFromClass([inputClient class]));
    [IMKInputSessionController IMKSwift_pruneStaleControllersOnServer:server excludingSelf:self];

    SEL hookSel = @selector(onSuperConstructionSucceeded:delegate:client:);
    if ([self respondsToSelector:hookSel]) {
      @autoreleasepool {
        NSMethodSignature *sig = [self methodSignatureForSelector:hookSel];
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        [inv setSelector:hookSel];
        [inv setTarget:self];
        [inv setArgument:&server atIndex:2];
        [inv setArgument:&delegate atIndex:3];
        [inv setArgument:&inputClient atIndex:4];
        [inv invoke];
      }
    }
  }
  return self;
}

// MARK: - IMKInputController Overrides (dispatch via class-level static blocks)

- (void)activateServer:(id)sender {
  [self recoveryA2DropReceipt:@"lifecycle"];
  [self recoveryA2Discard];
  if ([NSThread isMainThread]) {
    RecoveryAdvanceEpoch(self);
    objc_setAssociatedObject(self,&kRecoveryActiveEpochKey,
      objc_getAssociatedObject(self,&kRecoveryActivationEpochKey),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  if (_IMKSwift_syntheticReadProbeAllowed) K1NativeInvalidate(self);
  BOOL clientTerminatedBefore =
      [objc_getAssociatedObject(self, &kIMKSwiftClientTerminatedKey) boolValue];
  IMKSwiftLog(@"ActivateServer: addr=%p gen=%llu clientTerminatedBefore=%@", (void *)self,
              (unsigned long long)[[IMKControllerLifetimeTracker shared]
                  generationForAddress:(uintptr_t)self],
              clientTerminatedBefore ? @"YES" : @"NO");
  [self IMKSwift_cancelDelayedDealloc];
  if (_IMKSwift_onActivatingServer) {
    @autoreleasepool {
      _IMKSwift_onActivatingServer((uintptr_t)self);
    }
  }
}

- (void)deactivateServer:(id)sender {
  [self recoveryA2DropReceipt:@"lifecycle"];
  [self recoveryA2Discard];
  if ([NSThread isMainThread]) {
    RecoveryAdvanceEpoch(self);
    objc_setAssociatedObject(self,&kRecoveryActiveEpochKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  if (_IMKSwift_syntheticReadProbeAllowed) K1NativeInvalidate(self);
  IMKSwiftLog(@"DeactivateServer: addr=%p gen=%llu", (void *)self,
              (unsigned long long)[[IMKControllerLifetimeTracker shared]
                  generationForAddress:(uintptr_t)self]);
  if (_IMKSwift_onDeactivatingServer) {
    @autoreleasepool {
      _IMKSwift_onDeactivatingServer((uintptr_t)self);
    }
  }
  [self IMKSwift_scheduleDelayedDeallocAfterDelay:3.0];
}

- (void)showPreferences:(nullable id)sender {
  if (_IMKSwift_onShowingPreferences) {
    @autoreleasepool {
      _IMKSwift_onShowingPreferences((uintptr_t)self);
    }
  }
}

- (void)hidePalettes {
  if (_IMKSwift_onHidingPallettes) {
    @autoreleasepool {
      _IMKSwift_onHidingPallettes((uintptr_t)self);
    }
  }
}

- (void)inputControllerWillClose {
  [self recoveryA2DropReceipt:@"lifecycle"];
  [self recoveryA2Discard];
  if ([NSThread isMainThread]) {
    RecoveryAdvanceEpoch(self);
    objc_setAssociatedObject(self,&kRecoveryActiveEpochKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  if (_IMKSwift_syntheticReadProbeAllowed) K1NativeInvalidate(self);
  if (_IMKSwift_onInputControllerWillClose) {
    @autoreleasepool {
      _IMKSwift_onInputControllerWillClose((uintptr_t)self);
    }
  }
}

- (NSRange)replacementRange {
  NSDictionary *lease=objc_getAssociatedObject(self,&kRecoveryA2LeaseKey);
  if (!lease) return [super replacementRange];
  NSString *status=[self recoveryA2Status];
  os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 replacementRangeQuery phase=%{public}@",status);
  return [status isEqualToString:@"armed"] ? [lease[@"range"] rangeValue] : NSMakeRange(NSNotFound,0);
}

- (nullable NSAttributedString *)originalString:(id<IMKTextInput>)sender {
  NSDictionary *lease=[[objc_getAssociatedObject(self,&kRecoveryA2LeaseKey) retain] autorelease];
  if (lease) {
    NSString *status=[self recoveryA2Status];
    BOOL allowed=[self recoveryA2LeaseLive:lease] &&
      ([status isEqualToString:@"editing"] || [status isEqualToString:@"cancelling"]);
    os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 originalStringQuery phase=%{public}@ available=%d",status,allowed);
    return allowed ? [[[NSAttributedString alloc] initWithString:lease[@"original"]] autorelease] : nil;
  }
  if ([IMKInputController instancesRespondToSelector:_cmd]) return [super originalString:sender];
  return nil;
}

- (NSRange)selectionRange {
  if (_IMKSwift_onProvidingSelectionRange)
    return _IMKSwift_onProvidingSelectionRange((uintptr_t)self);
  return NSMakeRange(NSNotFound, 0);
}

- (nullable NSMenu *)menu {
  if (_IMKSwift_onProvidingIMEMenu) {
    NSMenu *menu = nil;
    @autoreleasepool {
      menu = [_IMKSwift_onProvidingIMEMenu((uintptr_t)self) retain];
    }
    return [menu autorelease];
  }
  return [[NSMenu new] autorelease];
}

- (nullable id)composedString:(id)sender {
  if (_IMKSwift_onProvidingComposedString) {
    id result = nil;
    @autoreleasepool {
      result = [_IMKSwift_onProvidingComposedString((uintptr_t)self) retain];
    }
    return [result autorelease];
  }
  return nil;
}

- (void)commitComposition:(id)sender {
  if (_IMKSwift_syntheticReadProbeAllowed) K1NativeInvalidate(self);
  if (_IMKSwift_onAutoCommittingComposition) {
    @autoreleasepool {
      if (![NSThread isMainThread]) {
        _IMKSwift_onAutoCommittingComposition((uintptr_t)self);
        return;
      }
      kRecoveryCallbackDepth++;
      kRecoveryCallbackController=kRecoveryCallbackDepth==1 ? (uintptr_t)self : 0;
      kRecoveryCallbackSender=kRecoveryCallbackDepth==1 ? (uintptr_t)sender : 0;
      @try {
        if (kRecoveryCallbackDepth==1) [self recoveryA2Poll];
        _IMKSwift_onAutoCommittingComposition((uintptr_t)self);
      }
      @finally {
        kRecoveryCallbackController=0;
        kRecoveryCallbackSender=0;
        kRecoveryCallbackDepth--;
      }
    }
  }
}

- (NSUInteger)recognizedEvents:(id)sender {
  NSUInteger mask = _IMKSwift_onProvidingRecognizedEvents
    ? _IMKSwift_onProvidingRecognizedEvents((uintptr_t)self) : 0;
  // Report first mask and changes, not every call; no host queries.
  if ([NSThread isMainThread]) {
    static NSUInteger lastMask = 0;
    static BOOL observed = NO;
    if (!observed || lastMask != mask) {
      observed = YES;
      lastMask = mask;
      os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 native recognized flags=%d keyDown=%d keyUp=%d",
        (mask & NSEventMaskFlagsChanged)!=0,(mask & NSEventMaskKeyDown)!=0,(mask & NSEventMaskKeyUp)!=0);
    }
  }
  return mask;
}

- (BOOL)handleEvent:(nullable NSEvent *)event client:(id)sender {
  // The first observation is before synthetic, lifecycle or Swift gates.
  // Modifier callbacks only; never log key codes, text or object addresses.
  BOOL d1Modifier = event && event.type == NSEventTypeFlagsChanged;
  if (d1Modifier)
    os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 native ingress main=%d sender=%d handler=%d",
      [NSThread isMainThread],sender!=nil,_IMKSwift_onHandlingGivenNullableEvent!=nil);
  if (_IMKSwift_syntheticReadProbeAllowed) {
    int isolated = K1R47Callback(self, event, sender);
    if (isolated >= 0) return isolated != 0;
    int native = K1NativeCallback(self, event, sender);
    if (native >= 0) return native != 0;
    K1CompareCallback(self, event, sender);
  }
  if (!_IMKSwift_onHandlingGivenNullableEvent) return NO;
  if (![NSThread isMainThread])
    return _IMKSwift_onHandlingGivenNullableEvent((uintptr_t)event, (uintptr_t)self);
  // Nested callbacks invalidate the outer evidence rather than inheriting it.
  kRecoveryCallbackDepth++;
  kRecoveryCallbackController = kRecoveryCallbackDepth == 1 ? (uintptr_t)self : 0;
  kRecoveryCallbackSender = kRecoveryCallbackDepth == 1 ? (uintptr_t)sender : 0;
  @try {
    if (kRecoveryCallbackDepth==1) [self recoveryA2Poll];
    BOOL result = _IMKSwift_onHandlingGivenNullableEvent((uintptr_t)event, (uintptr_t)self);
    if (d1Modifier) os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 native exit handled=%d",result);
    return result;
  } @finally {
    kRecoveryCallbackController = 0;
    kRecoveryCallbackSender = 0;
    kRecoveryCallbackDepth--;
  }
}

- (void)setValue:(nullable id)value forTag:(NSInteger)tag client:(id)sender {
  if (_IMKSwift_onSettingObjCValue) {
    @autoreleasepool {
      _IMKSwift_onSettingObjCValue((uintptr_t)value, (intptr_t)tag, (uintptr_t)self);
    }
  }
}

// MARK: - Private: Deferred Dealloc

/// Schedules a delayed dealloc of this controller after `delay` seconds.
/// The `performSelector:withObject:afterDelay:` API retains `self` for the
/// duration of the delay.  When the timer fires, the timer releases its retain.
/// If no other objects hold a reference, `-dealloc` is triggered by the system.
- (void)IMKSwift_scheduleDelayedDeallocAfterDelay:(NSTimeInterval)delay {
  [NSObject cancelPreviousPerformRequestsWithTarget:self
                                           selector:@selector(IMKSwift_delayedDealloc)
                                             object:nil];
  if (IMKSwiftIsDisabled(_IMKSwift_controllerDelayedDeallocationDisabled)) {
    IMKSwiftLog(@"DelayedDealloc: not scheduled (disableControllerDelayedDeallocation) addr=%p",
                (void *)self);
    return;
  }
  [self performSelector:@selector(IMKSwift_delayedDealloc) withObject:nil afterDelay:delay];
}

/// Cancels any pending delayed dealloc.
- (void)IMKSwift_cancelDelayedDealloc {
  [NSObject cancelPreviousPerformRequestsWithTarget:self
                                           selector:@selector(IMKSwift_delayedDealloc)
                                             object:nil];
}

/// Triggers the dealloc callback, then terminates the client wrapper to release
/// the underlying XPC connection.  Block ivars are class-level static — no
/// per-instance release needed.
- (void)IMKSwift_delayedDealloc {
  @autoreleasepool {
    // Re-checked here as well, so that a timer scheduled before the toggle was
    // flipped does not slip through.
    if (IMKSwiftIsDisabled(_IMKSwift_controllerDelayedDeallocationDisabled)) {
      IMKSwiftLog(@"DelayedDealloc: skipped (disableControllerDelayedDeallocation) addr=%p",
                  (void *)self);
      return;
    }
    objc_setAssociatedObject(self, &kIMKSwiftClientTerminatedKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self,&kRecoveryTerminationEpochKey,
      objc_getAssociatedObject(self,&kRecoveryActivationEpochKey),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    IMKSwiftLog(@"DelayedDealloc: addr=%p gen=%llu", (void *)self,
                (unsigned long long)[[IMKControllerLifetimeTracker shared]
                    generationForAddress:(uintptr_t)self]);
    if (_IMKSwift_onDealloc) _IMKSwift_onDealloc((uintptr_t)self);
    // Terminate the client wrapper so that IMK's global wrapper cache
    // and the underlying XPC connection are released promptly.  The controller
    // shell may persist in _controllers until the next prune cycle, but the
    // heavy XPC resources (~440 bytes per connection) are freed now.
    id<IMKTextInput> clientProxy = [self client];
    if (clientProxy) {
      if (IMKSwiftIsDisabled(_IMKSwift_clientWrapperTerminationDisabled)) {
        IMKSwiftLog(
            @"DelayedDealloc: client wrapper kept (disableClientWrapperTermination) addr=%p",
            (void *)self);
      } else {
        // macOS 15 Sequoia split IPMDServerClientWrapper into Modern / Legacy subclasses.
        // Try both variants, then fall back to the undecorated name for ≤10.15.
        Class wrapperClass = nil;
        for (NSString *name in @[
               @"_IPMDServerClientWrapperModern", @"_IPMDServerClientWrapperLegacy",
               @"IPMDServerClientWrapper"
             ]) {
          wrapperClass = NSClassFromString(name);
          if (wrapperClass) break;
        }
        if (wrapperClass) {
          if ([wrapperClass respondsToSelector:@selector(terminateForClientXPCConn:)]) {
            [wrapperClass terminateForClientXPCConn:clientProxy];
          } else if ([wrapperClass respondsToSelector:@selector(terminateForClientDOProxy:)]) {
            [wrapperClass terminateForClientDOProxy:clientProxy];
          } else if ([wrapperClass respondsToSelector:@selector(terminateForClient:)]) {
            [wrapperClass terminateForClient:clientProxy];
          }
        }
      }
    }
  }
}

// MARK: - Client Proxy Methods (safe forwarding, no Swift ARC on IMKTextInput)
///
/// Each proxy resolves the client from `[self client]`.
/// No-ops (or returns `nil`/`CGRectNull`) when `[self client]` is `NULL`.

- (BOOL)hasClient {
  id<IMKTextInput> client = [self client];
  return client != nil;
}

- (void)clientTextInsertionWith:(NSString *)text replacementRange:(NSRange)range {
  NSDictionary *lease=[[objc_getAssociatedObject(self,&kRecoveryA2LeaseKey) retain] autorelease];
  if (lease) {
    [self recoveryA2Commit:text lease:lease];
    return;
  }
  [self recoveryA2DropReceipt:@"ordinaryInsert"];
  id<IMKTextInput> client = [self client];
  if (!client) return;
  @autoreleasepool {
    [client insertText:text replacementRange:range];
  }
}

- (void)clientMarkedTextSetupWith:(NSAttributedString *)text
                   selectionRange:(NSRange)selRange
                 replacementRange:(NSRange)repRange {
  NSMutableDictionary *lease=[[objc_getAssociatedObject(self,&kRecoveryA2LeaseKey) retain] autorelease];
  if (lease) {
    [self recoveryA2Mark:text selection:selRange lease:lease];
    return;
  }
  [self recoveryA2DropReceipt:@"ordinaryMark"];
  id<IMKTextInput> client = [self client];
  if (![(id<NSObject>)client respondsToSelector:@selector(setMarkedText:selectionRange:replacementRange:)]) return;
  @autoreleasepool {
    [client setMarkedText:text selectionRange:selRange replacementRange:repRange];
  }
}

- (nullable NSString *)clientBundleIdentifier {
  id<IMKTextInput> client = [self client];
  if (!client) return nil;
  NSString *result = nil;
  @autoreleasepool {
    result = [[client bundleIdentifier] retain];
  }
  return [result autorelease];
}

- (void)clientSelectModeWithModeIdentifier:(NSString *)mode {
  id<IMKTextInput> client = [self client];
  if (!client) return;
  @autoreleasepool {
    [client selectInputMode:mode];
  }
}

- (void)clientOverrideKeyboardWithName:(NSString *)name {
  id<IMKTextInput> client = [self client];
  if (!client) return;
  @autoreleasepool {
    [client overrideKeyboardWithKeyboardNamed:name];
  }
}

- (nullable NSDictionary *)clientAttributesForCharacterIndexAtU16Pos:(NSUInteger)idx
                                                 lineHeightRectangle:(NSRect *)rect {
  id<IMKTextInput> client = [self client];
  if (!client) return nil;
  NSDictionary *result = nil;
  @autoreleasepool {
    result = [[client attributesForCharacterIndex:idx lineHeightRectangle:rect] retain];
  }
  return [result autorelease];
}

- (CGRect)clientLineHeightRectForU16CursorPos:(NSUInteger)u16Cursor {
  id<IMKTextInput> client = [self client];
  if (!client) return CGRectNull;
  CGRect result = CGRectMake(0, 0, 0.114, 0.514);
  @autoreleasepool {
    NSInteger cursor = (NSInteger)u16Cursor;
    while (result.origin.x == 0 && result.origin.y == 0 && cursor >= 0) {
      [client attributesForCharacterIndex:(NSUInteger)cursor lineHeightRectangle:&result];
      cursor--;
    }
  }
  return result;
}

// MARK: - Core IMKTextInput (remainder)

// R65: one callback-local native exact-read primitive for recovery and
// future context consumers. Never retain a client or read during secure input.
- (BOOL)recoverySimpleCallbackLive:(id<IMKTextInput>)client {
  return [NSThread isMainThread] && !IsSecureEventInputEnabled() &&
    kRecoveryCallbackDepth == 1 && kRecoveryCallbackController == (uintptr_t)self &&
    client && kRecoveryCallbackSender == (uintptr_t)client;
}

- (nullable NSString *)recoverySimpleExactRange:(NSRange)range client:(id<IMKTextInput>)client {
  if (![self recoverySimpleCallbackLive:client] || !range.length || range.length > 1024 ||
      range.location >= NSNotFound || range.location > NSNotFound-range.length ||
      ![(id)client respondsToSelector:@selector(stringFromRange:actualRange:)] ||
      ![(id)client respondsToSelector:@selector(attributedSubstringFromRange:)]) return nil;
  NSRange actual=NSMakeRange(NSNotFound,NSNotFound);
  NSString *plain=[[[client stringFromRange:range actualRange:&actual] copy] autorelease];
  if (!plain || !NSEqualRanges(actual,range) || plain.length!=range.length ||
      ![self recoverySimpleCallbackLive:client]) return nil;
  // The context window must not return a partial surrogate pair.
  for (NSUInteger i=0;i<plain.length;i++) {
    unichar c=[plain characterAtIndex:i];
    if (c>=0xD800 && c<=0xDBFF) {
      if (++i>=plain.length) return nil;
      unichar low=[plain characterAtIndex:i];
      if (low<0xDC00 || low>0xDFFF) return nil;
    } else if (c>=0xDC00 && c<=0xDFFF) return nil;
  }
  NSString *attributed=[[client attributedSubstringFromRange:range] string];
  return [self recoverySimpleCallbackLive:client] && [plain isEqualToString:attributed] ? plain : nil;
}

- (BOOL)recoverySimpleForeground:(id<IMKTextInput>)client pid:(pid_t)pid {
  if (![self recoverySimpleCallbackLive:client] || pid<=0) return NO;
  NSRunningApplication *front=NSWorkspace.sharedWorkspace.frontmostApplication;
  NSString *bundle=front.bundleIdentifier;
  if (front.processIdentifier!=pid || !bundle.length ||
      [@[@"com.microsoft.word",@"com.microsoft.excel",@"com.microsoft.powerpoint"] containsObject:bundle.lowercaseString] ||
      ![(id)client respondsToSelector:@selector(bundleIdentifier)]) return NO;
  return [[client bundleIdentifier] isEqualToString:bundle] && [self recoverySimpleCallbackLive:client];
}

- (nullable NSDictionary<NSString *, id> *)recoverySimplePrecedingText:(NSInteger)maximumLength
                                                       exactLength:(BOOL)exactLength {
  if (maximumLength<=0 || maximumLength>256 || ![NSThread isMainThread]) return nil;
  id<IMKTextInput> client=(id<IMKTextInput>)kRecoveryCallbackSender;
  @try {
    if (![self recoverySimpleCallbackLive:client]) return nil;
    pid_t pid=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    if (![self recoverySimpleForeground:client pid:pid] ||
        ![(id)client respondsToSelector:@selector(selectedRange)]) return nil;
    NSRange selected=[client selectedRange];
    if (selected.location>=NSNotFound || selected.length!=0 ||
        (exactLength && selected.location<(NSUInteger)maximumLength)) return nil;
    NSUInteger count=MIN(selected.location,(NSUInteger)maximumLength);
    if (!count) return nil;
    NSRange range=NSMakeRange(selected.location-count,count);
    NSString *text=[self recoverySimpleExactRange:range client:client];
    if (!text || ![self recoverySimpleForeground:client pid:pid] ||
        !NSEqualRanges([client selectedRange],selected) ||
        ![self recoverySimpleCallbackLive:client]) return nil;
    return @{@"text":text,@"location":@(range.location),@"length":@(range.length)};
  } @catch (NSException *e) { (void)e; return nil; }
}

// A2: the ordinary IMK display/insert adapters use one controller-local
// reconversion lease. The old document range is used ONLY on the first mark.
// Subsequent ordinary mark/insert use the host's current mark sentinel.
- (NSString *)recoveryA2Status {
  return objc_getAssociatedObject(self,&kRecoveryA2StatusKey) ?: @"idle";
}
- (void)recoveryA2SetStatus:(NSString *)status {
  objc_setAssociatedObject(self,&kRecoveryA2StatusKey,status,OBJC_ASSOCIATION_COPY_NONATOMIC);
  // Quarantine only future recovery attempts in this activation epoch.
  // Ordinary input is never blocked by this bit.
  if ([status hasSuffix:@"Uncertain"] || [status isEqualToString:@"commitRefused"] ||
      [status isEqualToString:@"markRefused"] || [status isEqualToString:@"cancelRefused"])
    objc_setAssociatedObject(self,&kRecoveryA2BlockedEpochKey,
      objc_getAssociatedObject(self,&kRecoveryActivationEpochKey),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  if (![status isEqualToString:@"editing"] && ![status isEqualToString:@"dispatching"])
    os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 result=%{public}@",status);
}
- (void)recoveryA2Discard {
  objc_setAssociatedObject(self,&kRecoveryA2LeaseKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  objc_setAssociatedObject(self,&kRecoveryA2StatusKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (BOOL)recoveryA2LeaseLive:(NSDictionary *)lease {
  return lease && [NSThread isMainThread] && !IsSecureEventInputEnabled() &&
    NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==[lease[@"pid"] intValue] &&
    [objc_getAssociatedObject(self,&kRecoveryActiveEpochKey) isEqual:lease[@"epoch"]] &&
    [objc_getAssociatedObject(self,&kRecoveryActivationEpochKey) isEqual:lease[@"epoch"]] &&
    [objc_getAssociatedObject(self,&kRecoveryTerminationEpochKey) unsignedLongLongValue] <
      [lease[@"epoch"] unsignedLongLongValue] &&
    [[IMKControllerLifetimeTracker shared] isAddressAlive:(uintptr_t)self];
}
// No host document reads or bundleIdentifier IPC on normal A2 writes.
- (BOOL)recoveryA2LocalLive:(id<IMKTextInput>)client lease:(NSDictionary *)lease {
  return [self recoverySimpleCallbackLive:client] && [self recoveryA2LeaseLive:lease];
}
- (BOOL)recoveryA2Live:(id<IMKTextInput>)client lease:(NSDictionary *)lease {
  return [self recoveryA2LocalLive:client lease:lease] &&
    [(id)client respondsToSelector:@selector(bundleIdentifier)] &&
    [[client bundleIdentifier] isEqualToString:lease[@"bundle"]] &&
    [self recoverySimpleCallbackLive:client];
}
// Observation is bounded and callback-local. No text or key sequence is logged.
// Diagnostic only: mode 1 = first mark, 2 = terminal; never authorizes writes.
- (BOOL)recoveryA2Observe:(NSString *)phase lease:(NSDictionary *)lease
                     text:(NSString *)text client:(id<IMKTextInput>)client mode:(NSInteger)mode {
  NSRange anchor=[lease[@"range"] rangeValue];
  NSRange requested=NSMakeRange(anchor.location,text.length);
  if (!SengenA2ValidRange(A2Range(requested),1024,NSNotFound)) return NO;
  NSRange sel=NSMakeRange(NSNotFound,NSNotFound), mark=sel, actual=sel, sel2=sel;
  NSUInteger plainLength=0, attrLength=0;
  BOOL plainPresent=NO,attrPresent=NO,plainMatch=NO,attrMatch=NO,capability=NO,hasMark=NO;
  BOOL sameSender=NO,stable=NO,ok=NO;
  @try {
    if (![self recoveryA2Live:client lease:lease]) {
      os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 phase=%{public}@ app=%{public}@ reason=scope",phase,lease[@"bundle"] ?: @"unknown");
      return NO;
    }
    sameSender=[self client]==client;
    if (![self recoverySimpleCallbackLive:client]) return NO;
    sel=[client selectedRange]; mark=[client markedRange];
    capability=[(id)client respondsToSelector:@selector(hasMarkedText)];
    hasMark=capability && [(id<NSTextInputClient>)client hasMarkedText];
    if ([self recoverySimpleCallbackLive:client] &&
        [(id)client respondsToSelector:@selector(stringFromRange:actualRange:)] &&
        [(id)client respondsToSelector:@selector(attributedSubstringFromRange:)]) {
      NSString *plain=[[[client stringFromRange:requested actualRange:&actual] copy] autorelease];
      plainPresent=plain!=nil; plainLength=plain.length;
      plainMatch=plainPresent && [plain isEqualToString:text];
      if ([self recoverySimpleCallbackLive:client]) {
        NSString *attr=[[client attributedSubstringFromRange:requested] string];
        attrPresent=attr!=nil; attrLength=attr.length;
        attrMatch=attrPresent && [attr isEqualToString:text];
      }
    }
    if ([self recoverySimpleCallbackLive:client]) {
      sel2=[client selectedRange]; stable=NSEqualRanges(sel,sel2);
      BOOL exact=plainMatch && attrMatch && NSEqualRanges(actual,requested);
      if (mode==1) {
        ok=anchor.length==0 ?
          SengenDeletedEmptyMarkEvidence(A2Range(anchor),A2Range(mark),A2Range(sel),
            text.length,capability,hasMark,exact,stable,NSNotFound) :
          SengenA2MarkEvidence(A2Range(anchor),A2Range(mark),A2Range(sel),
            text.length,capability,hasMark,exact,stable,NSNotFound);
      } else {
        ok=exact && stable && SengenA2EmptyMark(A2Range(mark),capability,hasMark,NSNotFound) &&
          mode==2;
      }
      ok=ok && [self recoveryA2LocalLive:client lease:lease];
    }
  } @catch (NSException *e) { (void)e; ok=NO; }
  os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 phase=%{public}@ app=%{public}@ senderSame=%d requested=%{public}@ sel=%{public}@ mark=%{public}@ actual=%{public}@ sel2=%{public}@ plainPresent=%d plainLength=%lu plainMatch=%d attrPresent=%d attrLength=%lu attrMatch=%d hasMarkCapability=%d hasMark=%d stable=%d accepted=%d",
    phase,lease[@"bundle"] ?: @"unknown",sameSender,NSStringFromRange(requested),
    NSStringFromRange(sel),NSStringFromRange(mark),NSStringFromRange(actual),NSStringFromRange(sel2),
    plainPresent,(unsigned long)plainLength,plainMatch,attrPresent,(unsigned long)attrLength,attrMatch,
    capability,hasMark,stable,ok);
  return ok;
}
- (BOOL)recoveryA2Arm:(NSRange)range original:(NSString *)original allowDeletedEmpty:(BOOL)allowEmpty {
  if (objc_getAssociatedObject(self,&kRecoveryA2LeaseKey) ||
      original.length!=range.length ||
      !(SengenA2ValidRange(A2Range(range),256,NSNotFound) ||
        (allowEmpty && range.length==0 && range.location<NSNotFound))) return NO;
  id<IMKTextInput> client=(id<IMKTextInput>)kRecoveryCallbackSender;
  @try {
    NSNumber *epoch=objc_getAssociatedObject(self,&kRecoveryActiveEpochKey);
    if (!epoch || [epoch isEqual:objc_getAssociatedObject(self,&kRecoveryA2BlockedEpochKey)]) {
      os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 armRefused reason=inactiveOrQuarantined");
      return NO;
    }
    NSRunningApplication *front=NSWorkspace.sharedWorkspace.frontmostApplication;
    NSMutableDictionary *lease=[NSMutableDictionary dictionaryWithDictionary:@{
      @"range":[NSValue valueWithRange:range],@"original":original,
      @"pid":@(front.processIdentifier),@"bundle":front.bundleIdentifier ?: @"unknown",@"epoch":epoch}];
    if (![self recoveryA2Live:client lease:lease] ||
        [@[@"com.microsoft.word",@"com.microsoft.excel",@"com.microsoft.powerpoint"] containsObject:[lease[@"bundle"] lowercaseString]] ||
        ![(id)client respondsToSelector:@selector(markedRange)] ||
        ![(id)client respondsToSelector:@selector(selectedRange)] ||
        ![(id)client respondsToSelector:@selector(stringFromRange:actualRange:)] ||
        ![(id)client respondsToSelector:@selector(setMarkedText:selectionRange:replacementRange:)] ||
        ![(id)client respondsToSelector:@selector(insertText:replacementRange:)]) return NO;
    // The earlier detached preview reads the tail independently. At arm,
    // one final exact read protects against edits during preview/import.
    NSRange caret=NSMakeRange(NSMaxRange(range),0);
    NSRange sel=[client selectedRange],mark=[client markedRange],actual=NSMakeRange(NSNotFound,NSNotFound);
    BOOL capability=[(id)client respondsToSelector:@selector(hasMarkedText)];
    BOOL hasMark=capability && [(id<NSTextInputClient>)client hasMarkedText];
    if (![self recoverySimpleCallbackLive:client]) return NO;
    NSString *plain=range.length ? [[[client stringFromRange:range actualRange:&actual] copy] autorelease] : @"";
    if (allowEmpty && range.length==0) actual=range;
    if (![self recoverySimpleCallbackLive:client]) return NO;
    NSRange sel2=[client selectedRange];
    BOOL sameSender=[self client]==client;
    BOOL exact=plain && plain.length==range.length && [plain isEqualToString:original] && NSEqualRanges(actual,range);
    BOOL ok=exact && NSEqualRanges(sel,caret) && NSEqualRanges(sel2,sel) &&
      (range.length==0 ? SengenA2EmptyMark(A2Range(mark),capability,hasMark,NSNotFound) :
        SengenA2ArmMarkCompatible(A2Range(mark),capability,hasMark,NSNotFound)) &&
      [self recoveryA2LocalLive:client lease:lease];
    os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 phase=arm app=%{public}@ senderSame=%d sel=%{public}@ mark=%{public}@ actual=%{public}@ sel2=%{public}@ plainLength=%lu plainMatch=%d hasMarkCapability=%d hasMark=%d accepted=%d",
      lease[@"bundle"],sameSender,NSStringFromRange(sel),NSStringFromRange(mark),NSStringFromRange(actual),
      NSStringFromRange(sel2),(unsigned long)plain.length,exact,capability,hasMark,ok);
    if (!ok) return NO;
    [self recoveryA2DropReceipt:@"newArm"];
    objc_setAssociatedObject(self,&kRecoveryA2LeaseKey,lease,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self recoveryA2SetStatus:@"armed"];
    return YES;
  } @catch (NSException *e) { (void)e; return NO; }
}
- (BOOL)recoveryA2Arm:(NSRange)range original:(NSString *)original {
  return [self recoveryA2Arm:range original:original allowDeletedEmpty:NO];
}

- (BOOL)recoveryArmDeletedInsertion:(NSRange)range {
  return range.length == 0 && range.location < NSNotFound &&
    [self recoveryA2Arm:range original:@"" allowDeletedEmpty:YES];
}

// Callback-scoped metadata for the existing independent AX field witness.
// The lane tag is not a field ID and cannot authorize a write by itself.
- (nullable NSDictionary<NSString *, id> *)recoveryIndependentDeletedTailEvidence {
  if (!AXIsProcessTrusted() || IsSecureEventInputEnabled()) return nil;
  @try {
    NSDictionary *local=[self recoverySimpleTransactionEvidenceForDeletedTail:YES];
    if (!local || [local[@"markedLength"] unsignedIntegerValue]!=0) return nil;
    id<IMKTextInput> client=(id<IMKTextInput>)kRecoveryCallbackSender;
    if (![self recoverySimpleCallbackLive:client] ||
        ![(id)client respondsToSelector:@selector(length)]) return nil;
    NSInteger length=[client length];
    if (length<0 || length>=NSNotFound ||
        [local[@"location"] unsignedIntegerValue]>(NSUInteger)length ||
        [client length]!=length ||
        ![[self recoverySimpleTransactionEvidenceForDeletedTail:YES] isEqualToDictionary:local] ||
        !AXIsProcessTrusted()) return nil;
    NSMutableDictionary *data=[[local mutableCopy] autorelease];
    data[@"identifier"]=@"sengen:deleted-tail-ax-v1";
    data[@"independentDeletedTail"]=@YES;
    data[@"length"]=@(length);
    return data;
  } @catch (NSException *exception) { (void)exception; return nil; }
}

- (BOOL)recoveryDeletedTailArm:(NSRange)range original:(NSString *)original
              expectedEvidence:(NSDictionary<NSString *, id> *)evidence
                      verified:(BOOL (^)(void))verified {
  if (![evidence[@"independentDeletedTail"] boolValue] || !verified || !evidence[@"length"] || !evidence[@"location"] ||
      !evidence[@"markedLength"] || [evidence[@"markedLength"] unsignedIntegerValue] != 0 ||
      [evidence[@"selectionLength"] unsignedIntegerValue] != 0 ||
      !SengenDeletedTailValidRange(A2Range(range),256,[evidence[@"length"] unsignedIntegerValue],NSNotFound) ||
      NSMaxRange(range) != [evidence[@"location"] unsignedIntegerValue] ||
      original.length != range.length || IsSecureEventInputEnabled()) return NO;
  @try {
    if (!verified() || ![[self recoveryIndependentDeletedTailEvidence] isEqualToDictionary:evidence]) return NO;
    if (range.length) {
      NSString *exact = [self recoveryReadTransactionRange:range expectedEvidence:evidence verified:verified];
      if (!exact || ![exact isEqualToString:original]) return NO;
    }
    if (![self recoveryA2Arm:range original:original allowDeletedEmpty:YES]) return NO;
    if (!verified() || ![[self recoveryIndependentDeletedTailEvidence] isEqualToDictionary:evidence]) {
      [self recoveryA2Discard]; return NO;
    }
    return YES;
  } @catch (NSException *e) {
    (void)e; [self recoveryA2Discard]; return NO;
  }
}
// The explicit deleted-tail gesture may use the current callback's native
// field ID and caret without AX. No cached proxy or whole-document text.
- (nullable NSDictionary<NSString *, id> *)recoveryDeletedTailLocalEvidence {
  @try {
    NSDictionary *local=[self recoverySimpleTransactionEvidenceForDeletedTail:YES];
    id<IMKTextInput> client=(id<IMKTextInput>)kRecoveryCallbackSender;
#define TAIL_REFUSE(code) do { os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 tailBindingRefused reason=%{public}s",code); return nil; } while (0)
    if (!local) TAIL_REFUSE("callbackEvidence");
    if ([local[@"markedLength"] unsignedIntegerValue]!=0) TAIL_REFUSE("markedText");
    if (![self recoverySimpleCallbackLive:client]) TAIL_REFUSE("callbackChanged");
    if (![(id)client respondsToSelector:@selector(uniqueClientIdentifierString)]) TAIL_REFUSE("identifierUnavailable");
    NSString *identifier=[[[client uniqueClientIdentifierString] copy] autorelease];
    if (!identifier.length || identifier.length>1024) TAIL_REFUSE("identifierInvalid");
    if (![self recoverySimpleCallbackLive:client]) TAIL_REFUSE("callbackChanged");
    NSMutableDictionary *evidence=[NSMutableDictionary dictionaryWithDictionary:local];
    evidence[@"identifier"]=identifier;
    if ([(id)client respondsToSelector:@selector(length)]) {
      @try {
        NSInteger first=[client length], second=[client length];
        if (first>=0 && first<NSNotFound && first==second &&
            [local[@"location"] unsignedIntegerValue]<=(NSUInteger)first)
          evidence[@"documentLength"]=@(first);
      } @catch (NSException *e) { (void)e; } // No empty target without reliable length.
    }
    if (![self recoverySimpleCallbackLive:client]) TAIL_REFUSE("callbackChanged");
    if (![[self recoverySimpleTransactionEvidenceForDeletedTail:YES] isEqualToDictionary:local]) TAIL_REFUSE("callbackEvidenceChanged");
    if (![[client uniqueClientIdentifierString] isEqualToString:identifier]) TAIL_REFUSE("identifierChanged");
    if (![self recoverySimpleCallbackLive:client]) TAIL_REFUSE("callbackChanged");
    return evidence;
  } @catch (NSException *e) { (void)e; TAIL_REFUSE("exception"); }
#undef TAIL_REFUSE
}
- (BOOL)recoveryDeletedTailLocalArm:(NSRange)range original:(NSString *)original
                   expectedEvidence:(NSDictionary<NSString *, id> *)evidence {
  if (!evidence[@"location"] || !evidence[@"identifier"] ||
      (!range.length && !evidence[@"documentLength"]) ||
      !SengenDeletedTailValidRange(A2Range(range),256,[evidence[@"location"] unsignedIntegerValue],NSNotFound) ||
      NSMaxRange(range)!=[evidence[@"location"] unsignedIntegerValue] || original.length!=range.length ||
      IsSecureEventInputEnabled()) return NO;
  @try {
    if (![[self recoveryDeletedTailLocalEvidence] isEqualToDictionary:evidence]) return NO;
    id<IMKTextInput> client=(id<IMKTextInput>)kRecoveryCallbackSender;
    if (range.length) {
      NSString *read=[self recoverySimpleExactRange:range client:client];
      if (!read || ![read isEqualToString:original]) return NO;
    }
    if (![self recoveryA2Arm:range original:original allowDeletedEmpty:YES]) return NO;
    if (![[self recoveryDeletedTailLocalEvidence] isEqualToDictionary:evidence]) {
      [self recoveryA2Discard]; return NO;
    }
    return YES;
  } @catch (NSException *e) { (void)e; [self recoveryA2Discard]; return NO; }
}
- (void)recoveryA2DropReceipt:(NSString *)reason {
  if (!objc_getAssociatedObject(self,&kRecoveryA2ReceiptKey)) return;
  objc_setAssociatedObject(self,&kRecoveryA2ReceiptKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 post=unverified reason=%{public}@",reason);
}
// A terminal write is never replayed. Its bounded read-only receipt is
// independent of the active composition; ordinary dispatch is never gated.
- (void)recoveryA2QueueReceipt:(NSString *)phase lease:(NSDictionary *)lease text:(NSString *)text {
  [self recoveryA2DropReceipt:@"newReceipt"];
  NSDictionary *receipt=@{@"phase":phase,@"lease":lease,@"text":text};
  objc_setAssociatedObject(self,&kRecoveryA2ReceiptKey,receipt,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)recoveryA2Poll {
  NSDictionary *receipt=[[objc_getAssociatedObject(self,&kRecoveryA2ReceiptKey) retain] autorelease];
  if (!receipt) return;
  // One diagnostic read only; no status transition or quarantine.
  objc_setAssociatedObject(self,&kRecoveryA2ReceiptKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  id<IMKTextInput> client=(id<IMKTextInput>)kRecoveryCallbackSender;
  NSString *phase=receipt[@"phase"];
  BOOL first=[phase isEqualToString:@"markNextCallback"];
  BOOL ok=[self recoveryA2Observe:phase lease:receipt[@"lease"] text:receipt[@"text"]
    client:client mode:first?1:2];
  os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 receipt=%{public}@ verified=%d",phase,ok);
}
- (void)recoveryA2Mark:(NSAttributedString *)text selection:(NSRange)selection lease:(NSMutableDictionary *)lease {
  id<IMKTextInput> client=(id<IMKTextInput>)kRecoveryCallbackSender;
  BOOL first=[[self recoveryA2Status] isEqualToString:@"armed"];
  @try {
    if (![self recoveryA2LocalLive:client lease:lease] ||
        !SengenA2ValidMarkSelection(A2Range(selection),text.length,first) ||
        (!first && ![[self recoveryA2Status] isEqualToString:@"editing"]) ||
        objc_getAssociatedObject(self,&kRecoveryA2LeaseKey)!=lease) {
      [self recoveryA2SetStatus:@"markRefused"]; return;
    }
    NSRange original=[lease[@"range"] rangeValue];
    NSRange range=A2NativeRange(SengenA2Replacement(A2Range(original),first,NSNotFound));
    // Single native dispatch. No firstBefore or continuation text/mark reads.
    BOOL empty=text.length==0;
    if (empty) [self recoveryA2DropReceipt:@"emptyMark"];
    [self recoveryA2SetStatus:@"dispatching"];
    if (first) os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 dispatch=firstMark app=%{public}@ range=%{public}@ length=%lu",
      lease[@"bundle"],NSStringFromRange(range),(unsigned long)text.length);
    [client setMarkedText:text selectionRange:selection replacementRange:range];
    if (objc_getAssociatedObject(self,&kRecoveryA2LeaseKey)!=lease) return;
    if (![self recoveryA2LocalLive:client lease:lease]) {
      [self recoveryA2SetStatus:@"markUncertain"]; return;
    }
    // Dispatch completion permits the normal composition; receipt is log only.
    if (first) [self recoveryA2QueueReceipt:@"markNextCallback" lease:lease text:text.string];
    // Empty marking ends the lease without invoking cancelComposition.
    [self recoveryA2SetStatus:empty ? @"emptyDispatched" : @"editing"];
  } @catch (NSException *e) {
    (void)e;
    if (objc_getAssociatedObject(self,&kRecoveryA2LeaseKey)==lease)
      [self recoveryA2SetStatus:@"markUncertain"];
  }
}
- (void)recoveryA2Commit:(NSString *)text lease:(NSDictionary *)lease {
  id<IMKTextInput> client=(id<IMKTextInput>)kRecoveryCallbackSender;
  @try {
    if (![[self recoveryA2Status] isEqualToString:@"editing"] ||
        !text.length || text.length>1024 ||
        ![self recoveryA2LocalLive:client lease:lease] ||
        objc_getAssociatedObject(self,&kRecoveryA2LeaseKey)!=lease) {
      [self recoveryA2SetStatus:@"commitRefused"]; return;
    }
    [self recoveryA2SetStatus:@"committing"];
    os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 dispatch=insertText app=%{public}@ range=sentinel length=%lu",
      lease[@"bundle"],(unsigned long)text.length);
    [client insertText:text replacementRange:NSMakeRange(NSNotFound,0)];
    if (objc_getAssociatedObject(self,&kRecoveryA2LeaseKey)!=lease) return;
    if (![self recoveryA2LocalLive:client lease:lease]) {
      [self recoveryA2SetStatus:@"commitUncertain"]; return;
    }
    [self recoveryA2QueueReceipt:@"commitNextCallback" lease:lease text:text];
    [self recoveryA2SetStatus:@"commitDispatched"];
  } @catch (NSException *e) {
    (void)e;
    if (objc_getAssociatedObject(self,&kRecoveryA2LeaseKey)==lease)
      [self recoveryA2SetStatus:@"commitUncertain"];
  }
}
- (BOOL)recoveryA2Cancel {
  NSDictionary *lease=[[objc_getAssociatedObject(self,&kRecoveryA2LeaseKey) retain] autorelease];
  id<IMKTextInput> client=(id<IMKTextInput>)kRecoveryCallbackSender;
  @try {
    if (![[self recoveryA2Status] isEqualToString:@"editing"] ||
        ![self recoveryA2LocalLive:client lease:lease] ||
        objc_getAssociatedObject(self,&kRecoveryA2LeaseKey)!=lease) {
      [self recoveryA2SetStatus:@"cancelRefused"]; return NO;
    }
    // Proxy equality is diagnostic only. Framework cancellation uses the
    // controller's originalString callback and the active lease.
    BOOL senderSame=[self client]==client;
    if (![self recoveryA2LocalLive:client lease:lease] ||
        objc_getAssociatedObject(self,&kRecoveryA2LeaseKey)!=lease) return NO;
    [self recoveryA2SetStatus:@"cancelling"];
    os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 A2 dispatch=cancelComposition app=%{public}@ senderSame=%d",
      lease[@"bundle"],senderSame);
    [self cancelComposition];
    if (objc_getAssociatedObject(self,&kRecoveryA2LeaseKey)!=lease) return NO;
    if (![self recoveryA2LocalLive:client lease:lease]) {
      [self recoveryA2SetStatus:@"cancelUncertain"]; return NO;
    }
    [self recoveryA2QueueReceipt:@"cancelNextCallback" lease:lease text:lease[@"original"]];
    [self recoveryA2SetStatus:@"cancelDispatched"];
    return YES;
  } @catch (NSException *e) {
    (void)e;
    if (objc_getAssociatedObject(self,&kRecoveryA2LeaseKey)==lease)
      [self recoveryA2SetStatus:@"cancelUncertain"];
    return NO;
  }
}

// This evidence is deliberately stricter than read-only context. A live
// callback, real active controller, same sender/proxy, exact mark geometry and
// stable selection/length are mandatory. The identifier below denotes the
// protocol lane, NOT a claim of document or field identity.
- (nullable NSDictionary<NSString *, id> *)recoverySimpleTransactionEvidence {
  return [self recoverySimpleTransactionEvidenceForDeletedTail:NO];
}

- (nullable NSDictionary<NSString *, id> *)recoverySimpleTransactionEvidenceForDeletedTail:(BOOL)deletedTail {
#define D2_REFUSE(code) do { os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 D2 writeEvidenceRefused reason=%{public}s",code); return nil; } while (0)
  if (![NSThread isMainThread]) D2_REFUSE("thread");
  id<IMKTextInput> client=(id<IMKTextInput>)kRecoveryCallbackSender;
  @try {
    if (![self recoverySimpleCallbackLive:client]) D2_REFUSE("callback");
    uintptr_t address=(uintptr_t)self;
    IMKControllerLifetimeTracker *tracker=[IMKControllerLifetimeTracker shared];
    uint64_t generation=[tracker generationForAddress:address];
    uint64_t epoch=[objc_getAssociatedObject(self,&kRecoveryActivationEpochKey) unsignedLongLongValue];
    uint64_t active=[objc_getAssociatedObject(self,&kRecoveryActiveEpochKey) unsignedLongLongValue];
    uint64_t terminated=[objc_getAssociatedObject(self,&kRecoveryTerminationEpochKey) unsignedLongLongValue];
    if (!generation || !epoch || active!=epoch || terminated>=epoch || ![tracker isAddressAlive:address]) D2_REFUSE("lifetime");
    pid_t pid=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    if (![self recoverySimpleForeground:client pid:pid]) D2_REFUSE("foreground");
    for (NSString *name in @[@"selectedRange",@"markedRange",@"stringFromRange:actualRange:",
                             @"attributedSubstringFromRange:",@"setMarkedText:selectionRange:replacementRange:",
                             @"insertText:replacementRange:"])
      if (![(id)client respondsToSelector:NSSelectorFromString(name)]) D2_REFUSE("selector");
    NSRange selected=[client selectedRange], marked=[client markedRange];
    if (selected.length!=0 || selected.location>=NSNotFound) D2_REFUSE("selection");
    // Only the deleted-tail route may normalize the exact IMK unavailable
    // sentinel, and only with a live sender's explicitly negative mark bit.
    // A finite nonempty mark, malformed range, or unavailable bit is unchanged.
    const NSRange rawMarked=marked;
    BOOL explicitNoMark=NO;
    if (deletedTail && marked.location==NSNotFound && marked.length==NSNotFound &&
        [(id)client respondsToSelector:@selector(hasMarkedText)] &&
        ![(id<NSTextInputClient>)client hasMarkedText]) {
      explicitNoMark=YES;
      marked=NSMakeRange(NSNotFound,0);
    }
    if (marked.length>1024) D2_REFUSE("markLength");
    // Only the local extent is needed; it is NOT the full document length.
    NSUInteger extent=selected.location;
    if (marked.length) {
      if (marked.location>=NSNotFound-marked.length ||
          selected.location<marked.location || selected.location>marked.location+marked.length) D2_REFUSE("markGeometry");
      extent=marked.location+marked.length;
    } else { marked=NSMakeRange(NSNotFound,0); }
    if (![self recoverySimpleForeground:client pid:pid] ||
        !NSEqualRanges([client selectedRange],selected)) D2_REFUSE("selectionChanged");
    NSRange fresh=[client markedRange];
    if (explicitNoMark) {
      if (!NSEqualRanges(rawMarked,fresh) ||
          ![(id)client respondsToSelector:@selector(hasMarkedText)] ||
          [(id<NSTextInputClient>)client hasMarkedText]) D2_REFUSE("markOrLifetimeChanged");
      fresh=NSMakeRange(NSNotFound,0);
    }
    if (!fresh.length) fresh=NSMakeRange(NSNotFound,0);
    if (!NSEqualRanges(fresh,marked) || ![self recoverySimpleCallbackLive:client] ||
        [tracker generationForAddress:address]!=generation || ![tracker isAddressAlive:address] ||
        [objc_getAssociatedObject(self,&kRecoveryActivationEpochKey) unsignedLongLongValue]!=epoch ||
        [objc_getAssociatedObject(self,&kRecoveryActiveEpochKey) unsignedLongLongValue]!=active ||
        [objc_getAssociatedObject(self,&kRecoveryTerminationEpochKey) unsignedLongLongValue]!=terminated) D2_REFUSE("markOrLifetimeChanged");
    return @{@"simple":@YES,@"pid":@(pid),@"generation":@(generation),@"epoch":@(epoch),
      @"identifier":@"callback-local-content",@"location":@(selected.location),@"extent":@(extent),
      @"markedLocation":@(marked.location),@"markedLength":@(marked.length)};
  } @catch (NSException *e) { (void)e; D2_REFUSE("exception"); }
#undef D2_REFUSE
}

// R63 D1: independent, read-only probe of the actual callback sender.
// Log only ranges, booleans, duration, app/class and fixed codes. No text,
// identifiers, key sequences, hash, AX, write or client retained across callbacks.
- (NSString *)recoveryD1Probe:(nullable NSString *)expected eventCount:(NSInteger)eventCount {
  os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 native probeEntry");
  if (IsSecureEventInputEnabled()) return @"secure";
  if (![NSThread isMainThread] || kRecoveryCallbackDepth != 1 ||
      kRecoveryCallbackController != (uintptr_t)self || !kRecoveryCallbackSender) return @"callback";
  const uintptr_t sender = kRecoveryCallbackSender;
  id<IMKTextInput> c = (id<IMKTextInput>)sender;
  @try {
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    NSString *bundle = front.bundleIdentifier;
    const pid_t pid = front.processIdentifier;
    if (!bundle.length || pid <= 0) return @"foreground";
    if ([@[@"com.microsoft.word",@"com.microsoft.excel",@"com.microsoft.powerpoint"]
          containsObject:bundle.lowercaseString]) return @"hostSkipped";
    BOOL (^live)(void) = ^BOOL{
      return !IsSecureEventInputEnabled() && kRecoveryCallbackDepth == 1 &&
        kRecoveryCallbackController == (uintptr_t)self && kRecoveryCallbackSender == sender &&
        NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == pid;
    };
    if (!live() || ![(id)c respondsToSelector:@selector(bundleIdentifier)] ||
        ![[c bundleIdentifier] isEqualToString:bundle]) return @"foreground";
    uint64_t epoch = [objc_getAssociatedObject(self,&kRecoveryActivationEpochKey) unsignedLongLongValue];
    uint64_t active = [objc_getAssociatedObject(self,&kRecoveryActiveEpochKey) unsignedLongLongValue];
    uint64_t terminated = [objc_getAssociatedObject(self,&kRecoveryTerminationEpochKey) unsignedLongLongValue];
    BOOL historical = [objc_getAssociatedObject(self,&kIMKSwiftClientTerminatedKey) boolValue];
    BOOL sameProxy = NO;
    @try { sameProxy = ([self client] == c); } @catch (NSException *e) { (void)e; }
    NSString *identifier = nil;
    @try {
      if (live() && [(id)c respondsToSelector:@selector(uniqueClientIdentifierString)])
        identifier = [[[c uniqueClientIdentifierString] copy] autorelease];
    } @catch (NSException *e) { (void)e; }
    NSRange sel = NSMakeRange(NSNotFound,NSNotFound), mark = sel;
    NSInteger length = -1;
    BOOL selOK = NO, markOK = NO, lengthOK = NO;
    NSTimeInterval t0 = NSProcessInfo.processInfo.systemUptime;
    @try {
      if (live() && [(id)c respondsToSelector:@selector(selectedRange)]) {
        sel = [c selectedRange]; selOK = YES;
      }
    } @catch (NSException *e) { (void)e; }
    @try {
      if (live() && [(id)c respondsToSelector:@selector(markedRange)]) {
        mark = [c markedRange]; markOK = YES;
      }
    } @catch (NSException *e) { (void)e; }
    @try {
      if (live() && [(id)c respondsToSelector:@selector(length)]) {
        length = [c length]; lengthOK = YES;
      }
    } @catch (NSException *e) { (void)e; }
    double metadataMS = (NSProcessInfo.processInfo.systemUptime-t0)*1000;
    os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 metadata app=%{public}@ class=%{public}@ events=%ld proxy=%d epoch=%llu active=%llu terminated=%llu historical=%d sel=%{public}@ selOK=%d mark=%{public}@ markOK=%d length=%ld lengthOK=%d ms=%.3f",
      bundle,NSStringFromClass([(id)c class]),(long)eventCount,sameProxy,
      (unsigned long long)epoch,(unsigned long long)active,(unsigned long long)terminated,historical,
      NSStringFromRange(sel),selOK,NSStringFromRange(mark),markOK,(long)length,lengthOK,metadataMS);
    NSUInteger n = expected.length;
    if (!n || n > 256) return eventCount > 256 ? @"overflow" : @"noCapture";
    if (!selOK || sel.location >= NSNotFound || sel.length != 0 || sel.location < n)
      return @"selectionUnavailable";
    if (!live()) return @"callbackChanged";
    NSRange tail = NSMakeRange(sel.location-n,n), actual = NSMakeRange(NSNotFound,NSNotFound);
    NSString *plain = nil, *attributed = nil, *again = nil;
    NSRange second = NSMakeRange(NSNotFound,NSNotFound), actual2 = second;
    BOOL sameID = NO;
    NSTimeInterval t1 = NSProcessInfo.processInfo.systemUptime;
    @try {
      if (live() && [(id)c respondsToSelector:@selector(stringFromRange:actualRange:)])
        plain = [[[c stringFromRange:tail actualRange:&actual] copy] autorelease];
    } @catch (NSException *e) { (void)e; }
    double plainMS = (NSProcessInfo.processInfo.systemUptime-t1)*1000;
    NSTimeInterval t2 = NSProcessInfo.processInfo.systemUptime;
    @try {
      if (live() && [(id)c respondsToSelector:@selector(attributedSubstringFromRange:)])
        attributed = [[[[c attributedSubstringFromRange:tail] string] copy] autorelease];
    } @catch (NSException *e) { (void)e; }
    double attributedMS = (NSProcessInfo.processInfo.systemUptime-t2)*1000;
    @try {
      if (live() && [(id)c respondsToSelector:@selector(stringFromRange:actualRange:)])
        again = [[[c stringFromRange:tail actualRange:&actual2] copy] autorelease];
      if (live() && [(id)c respondsToSelector:@selector(selectedRange)]) second = [c selectedRange];
      if (live() && identifier && [(id)c respondsToSelector:@selector(uniqueClientIdentifierString)])
        sameID = [[c uniqueClientIdentifierString] isEqualToString:identifier];
    } @catch (NSException *e) { (void)e; }
    BOOL stable = live() && NSEqualRanges(sel,second);
    BOOL exact = stable && plain && again && NSEqualRanges(tail,actual) &&
      NSEqualRanges(tail,actual2) && [plain isEqualToString:expected] &&
      [again isEqualToString:expected];
    os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 read app=%{public}@ requested=%{public}@ actual=%{public}@ actual2=%{public}@ plainPresent=%d plainLength=%lu plainMatch=%d attrPresent=%d attrLength=%lu attrMatch=%d repeatMatch=%d selectionStable=%d identifierStable=%d plainMS=%.3f attrMS=%.3f exact=%d",
      bundle,NSStringFromRange(tail),NSStringFromRange(actual),NSStringFromRange(actual2),
      plain!=nil,(unsigned long)plain.length,[plain isEqualToString:expected],
      attributed!=nil,(unsigned long)attributed.length,[attributed isEqualToString:expected],
      [again isEqualToString:expected],stable,sameID,plainMS,attributedMS,exact);
    if (live()) {
      NSDictionary *legacy = [self recoveryCallbackEvidence];
      os_log(OS_LOG_DEFAULT,"SengenRecoveryD1 legacy app=%{public}@ admitted=%d reason=%{public}@",
        bundle,legacy!=nil,legacy ? @"admitted" : [self recoveryCallbackFailureReason]);
    }
    return exact ? @"readExact" : stable ? @"readMismatch" : @"selectionChanged";
  } @catch (NSException *e) { (void)e; return @"exception"; }
}

// R54: strict callback-local *candidate* metadata. This is not a field
// authorization, and never reads document text or invokes a write method.
- (nullable NSDictionary<NSString *, id> *)recoveryCallbackEvidence {
  return [self recoveryEvidenceAllowingMark:NO allowSelection:NO readOnly:YES];
}

- (NSString *)recoveryCallbackFailureReason {
  return [NSThread isMainThread] ? kRecoveryReadRefusal : @"thread";
}

// Strict transaction evidence may describe the already-owned mark; its
// coordinates are the actual proxy coordinates, never a synthesized range.
- (nullable NSDictionary<NSString *, id> *)recoveryTransactionEvidence {
  return [self recoveryEvidenceAllowingMark:YES];
}

- (nullable NSDictionary<NSString *, id> *)recoveryEvidenceAllowingMark:(BOOL)allowMark {
  return [self recoveryEvidenceAllowingMark:allowMark allowSelection:NO];
}

// Explicit-selection lane: only the live IMK callback can supply the
// actual selection. This is not permission to write any other range.
- (nullable NSDictionary<NSString *, id> *)recoverySelectedTransactionEvidence {
  return [self recoveryEvidenceAllowingMark:YES allowSelection:YES];
}

- (nullable NSDictionary<NSString *, id> *)recoveryEvidenceAllowingMark:(BOOL)allowMark
                                                       allowSelection:(BOOL)allowSelection {
  return [self recoveryEvidenceAllowingMark:allowMark allowSelection:allowSelection readOnly:NO];
}

- (nullable NSDictionary<NSString *, id> *)recoveryEvidenceAllowingMark:(BOOL)allowMark
                                                       allowSelection:(BOOL)allowSelection
                                                             readOnly:(BOOL)readOnly {
  // Preview uses the actual callback sender; a separate controller proxy is
  // not evidence of write authority. Transaction callers retain exact equality.
  if (readOnly && [NSThread isMainThread]) kRecoveryReadRefusal = @"callback";
#define RECOVERY_REFUSE(reason) do { if (readOnly && [NSThread isMainThread]) kRecoveryReadRefusal = (reason); return nil; } while (0)
  if (![NSThread isMainThread] || IsSecureEventInputEnabled() ||
      kRecoveryCallbackDepth != 1 || kRecoveryCallbackController != (uintptr_t)self ||
      !kRecoveryCallbackSender) RECOVERY_REFUSE(@"callback");
  @try {
    IMKControllerLifetimeTracker *tracker = [IMKControllerLifetimeTracker shared];
    uintptr_t address = (uintptr_t)self;
    uint64_t generation = [tracker generationForAddress:address];
    uint64_t epoch = [objc_getAssociatedObject(self,&kRecoveryActivationEpochKey) unsignedLongLongValue];
    if (!generation || ![tracker isAddressAlive:address]) RECOVERY_REFUSE(@"controllerDead");
    if (!epoch) RECOVERY_REFUSE(@"epochMissing");
    const uint64_t activeEpoch = [objc_getAssociatedObject(self,&kRecoveryActiveEpochKey) unsignedLongLongValue];
    const uint64_t terminatedEpoch = [objc_getAssociatedObject(self,&kRecoveryTerminationEpochKey) unsignedLongLongValue];
    const BOOL historicallyTerminated = [objc_getAssociatedObject(self,&kIMKSwiftClientTerminatedKey) boolValue];
    // The historical flag is diagnostic, not a permanent death certificate.
    // Only a later real activation can supersede an actual teardown.
    if (historicallyTerminated && (!terminatedEpoch || terminatedEpoch >= epoch || activeEpoch != epoch))
      RECOVERY_REFUSE(@"clientTerminated");
    const BOOL constructionPreview = epoch == 1 && activeEpoch == 0 && !historicallyTerminated;
    if (activeEpoch != epoch && !(readOnly && constructionPreview))
      RECOVERY_REFUSE(@"notActivated");
    id<IMKTextInput> client = readOnly ? (id<IMKTextInput>)kRecoveryCallbackSender : [self client];
    if (!client || (uintptr_t)client != kRecoveryCallbackSender) RECOVERY_REFUSE(@"client");
    for (NSString *name in @[@"bundleIdentifier",@"uniqueClientIdentifierString",@"selectedRange",
                             @"markedRange",@"length",@"stringFromRange:actualRange:",
                             @"attributedSubstringFromRange:"]) {
      if (![(id)client respondsToSelector:NSSelectorFromString(name)]) RECOVERY_REFUSE(name);
    }
    if (!readOnly && ![(id)client respondsToSelector:@selector(setMarkedText:selectionRange:replacementRange:)]) return nil;
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    pid_t pid = front.processIdentifier;
    NSString *bundle = front.bundleIdentifier;
    if (pid <= 0 || !bundle.length || ![[client bundleIdentifier] isEqualToString:bundle]) RECOVERY_REFUSE(@"foreground");
    NSString *identifier = [[[client uniqueClientIdentifierString] copy] autorelease];
    if (!identifier.length || identifier.length > 1024) RECOVERY_REFUSE(@"identifier");
    NSRange selected = [client selectedRange], marked = [client markedRange];
    NSInteger length = [client length];
    const NSRange rawMarked = marked;
    const NSInteger rawLength = length;
    // An unavailable IMK range is not an empty range. A read-only
    // preview may use a second live proxy only when identity and the
    // exact collapsed caret agree. Never use this fallback to authorize a write.
    BOOL borrowedRange = NO;
    id<IMKTextInput> previewProxy = nil;
    NSRange proxyMarked = NSMakeRange(NSNotFound, NSNotFound);
    NSInteger proxyLength = -1;
    BOOL explicitNoMark = NO;
    if (readOnly && selected.location != NSNotFound && selected.length == 0) {
      if (marked.location == NSNotFound && marked.length == NSNotFound &&
          [(id)client respondsToSelector:@selector(hasMarkedText)] &&
          ![(id<NSTextInputClient>)client hasMarkedText]) {
        marked = NSMakeRange(NSNotFound, 0);
        explicitNoMark = YES;
      }
      if (length < 0 || length == NSNotFound || selected.location > (NSUInteger)length ||
          (marked.location == NSNotFound && marked.length == NSNotFound)) {
        id<IMKTextInput> proxy = [self client];
        if (proxy && proxy != client &&
            [(id)proxy respondsToSelector:@selector(bundleIdentifier)] &&
            [(id)proxy respondsToSelector:@selector(uniqueClientIdentifierString)] &&
            [(id)proxy respondsToSelector:@selector(selectedRange)] &&
            [(id)proxy respondsToSelector:@selector(markedRange)] &&
            [(id)proxy respondsToSelector:@selector(length)] &&
            [[proxy bundleIdentifier] isEqualToString:bundle] &&
            [[proxy uniqueClientIdentifierString] isEqualToString:identifier] &&
            NSEqualRanges([proxy selectedRange],selected)) {
          proxyMarked = [proxy markedRange];
          proxyLength = [proxy length];
          BOOL markAgrees = marked.length == 0 ||
            (marked.location == NSNotFound && marked.length == NSNotFound);
          BOOL lengthAgrees = length < 0 || length == NSNotFound || length == proxyLength;
          if (markAgrees && lengthAgrees && proxyMarked.length == 0 &&
              proxyLength >= 0 && proxyLength != NSNotFound &&
              selected.location <= (NSUInteger)proxyLength) {
            previewProxy = proxy;
            borrowedRange = YES;
            length = proxyLength;
            marked = proxyMarked;
          }
        }
      }
    }
    if (length < 0 || length == NSNotFound) RECOVERY_REFUSE(@"documentLength");
    if (selected.location == NSNotFound) RECOVERY_REFUSE(@"caretUnavailable");
    if (selected.location > (NSUInteger)length ||
        selected.length > (NSUInteger)length - selected.location) RECOVERY_REFUSE(@"selectionBounds");
    if (selected.length != 0 && (!allowSelection || marked.length != 0 || selected.length > 256))
      RECOVERY_REFUSE(@"selectionActive");
    if (marked.location == NSNotFound && marked.length == NSNotFound)
      RECOVERY_REFUSE(@"markUnavailable");
    if (!allowMark && marked.length != 0) RECOVERY_REFUSE(@"markActive");
    if (marked.length != 0 &&
        (marked.location == NSNotFound || marked.length > 1024 ||
         marked.length > (NSUInteger)length || marked.location > (NSUInteger)length - marked.length ||
         selected.location < marked.location || selected.location > marked.location + marked.length))
      RECOVERY_REFUSE(@"markBounds");
    // Recheck the same live field once, not an unbounded retry. A collapsed
    // zero-length mark can use different locations with identical semantics;
    // only read-only evidence canonicalizes that harmless variation.
    if (IsSecureEventInputEnabled() || kRecoveryCallbackDepth != 1 ||
        kRecoveryCallbackController != address || kRecoveryCallbackSender != (uintptr_t)client)
      RECOVERY_REFUSE(@"callbackChanged");
    if ((!readOnly && [self client] != client) || ![tracker isAddressAlive:address] ||
        [tracker generationForAddress:address] != generation ||
        [objc_getAssociatedObject(self,&kRecoveryActivationEpochKey) unsignedLongLongValue] != epoch ||
        [objc_getAssociatedObject(self,&kRecoveryActiveEpochKey) unsignedLongLongValue] != activeEpoch ||
        [objc_getAssociatedObject(self,&kRecoveryTerminationEpochKey) unsignedLongLongValue] != terminatedEpoch ||
        [objc_getAssociatedObject(self,&kIMKSwiftClientTerminatedKey) boolValue] != historicallyTerminated)
      RECOVERY_REFUSE(@"lifetimeChanged");
    if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != pid ||
        ![[client bundleIdentifier] isEqualToString:bundle] ||
        ![[client uniqueClientIdentifierString] isEqualToString:identifier])
      RECOVERY_REFUSE(@"identityChanged");
    if (!NSEqualRanges([client selectedRange],selected)) RECOVERY_REFUSE(@"caretChanged");
    NSRange freshMarked = [client markedRange];
    BOOL sameMark = NSEqualRanges(freshMarked,rawMarked);
    if (readOnly && !explicitNoMark && !borrowedRange &&
        rawMarked.length == 0 && freshMarked.length == 0 &&
        (rawMarked.location == NSNotFound || rawMarked.location <= (NSUInteger)length) &&
        (freshMarked.location == NSNotFound || freshMarked.location <= (NSUInteger)length))
      sameMark = YES;
    if (!sameMark ||
        (explicitNoMark && (![(id)client respondsToSelector:@selector(hasMarkedText)] ||
                           [(id<NSTextInputClient>)client hasMarkedText])))
      RECOVERY_REFUSE(@"markChanged");
    if ([client length] != rawLength) RECOVERY_REFUSE(@"lengthChanged");
    if (borrowedRange && ([self client] != previewProxy ||
          ![[previewProxy bundleIdentifier] isEqualToString:bundle] ||
          ![[previewProxy uniqueClientIdentifierString] isEqualToString:identifier] ||
          !NSEqualRanges([previewProxy selectedRange],selected) ||
          !NSEqualRanges([previewProxy markedRange],proxyMarked) ||
          [previewProxy length] != proxyLength))
      RECOVERY_REFUSE(@"proxyChanged");
    if (IsSecureEventInputEnabled() || kRecoveryCallbackDepth != 1 ||
        kRecoveryCallbackController != address || kRecoveryCallbackSender != (uintptr_t)client)
      RECOVERY_REFUSE(@"callbackChanged");
    if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != pid ||
        [tracker generationForAddress:address] != generation ||
        [objc_getAssociatedObject(self,&kRecoveryActivationEpochKey) unsignedLongLongValue] != epoch ||
        [objc_getAssociatedObject(self,&kRecoveryTerminationEpochKey) unsignedLongLongValue] != terminatedEpoch)
      RECOVERY_REFUSE(@"lifetimeChanged");
    if (readOnly && marked.length == 0) marked = NSMakeRange(NSNotFound,0);
    NSDictionary *result = @{@"pid":@(pid),@"generation":@(generation),@"epoch":@(epoch),
             @"identifier":identifier,@"location":@(selected.location),@"length":@(length),
             @"markedLocation":@(marked.location),@"markedLength":@(marked.length)};
    if (readOnly) {
      kRecoveryReadRefusal = @"proof";
      if (borrowedRange || explicitNoMark || constructionPreview) {
        NSMutableDictionary *preview = [[result mutableCopy] autorelease];
        preview[@"previewOnly"] = @YES;
        return preview;
      }
    }
    if (!allowSelection) return result;
    NSMutableDictionary *withSelection = [[result mutableCopy] autorelease];
    withSelection[@"selectionLength"] = @(selected.length);
    return withSelection;
  } @catch (NSException *exception) {
    (void)exception;
    RECOVERY_REFUSE(@"exception");
  }
#undef RECOVERY_REFUSE
}


- (nullable NSString *)recoveryReadCapturedRange:(NSRange)range
                                  expectedEvidence:(NSDictionary<NSString *, id> *)evidence {
  // Caller has already supplied independently verified field/work evidence.
  // Restrict reads to the bounded, captured ASCII span ending at the caret.
  if (range.location == NSNotFound || !range.length || range.length > 257 ||
      range.location > NSNotFound - range.length || IsSecureEventInputEnabled()) return nil;
  @try {
    NSDictionary *before = [self recoveryCallbackEvidence];
    if (!before || ![before isEqualToDictionary:evidence] ||
        range.location + range.length != [before[@"location"] unsignedIntegerValue]) return nil;
    id<IMKTextInput> client = (id<IMKTextInput>)kRecoveryCallbackSender;
    if ((uintptr_t)client != kRecoveryCallbackSender || IsSecureEventInputEnabled()) return nil;
    NSRange actual = NSMakeRange(NSNotFound, NSNotFound);
    NSString *plain = [[[client stringFromRange:range actualRange:&actual] copy] autorelease];
    if (!plain || !NSEqualRanges(actual,range) || plain.length != range.length ||
        IsSecureEventInputEnabled() || kRecoveryCallbackController != (uintptr_t)self) return nil;
    for (NSUInteger i = 0; i < plain.length; i++) {
      unichar c = [plain characterAtIndex:i];
      if (c < 32 || c > 126) return nil;
    }
    NSString *attributed = [[client attributedSubstringFromRange:range] string];
    if (![plain isEqualToString:attributed] ||
        ![[self recoveryCallbackEvidence] isEqualToDictionary:before]) return nil;
    return plain;
  } @catch (NSException *exception) {
    (void)exception;
    return nil;
  }
}


// R56: independent accessibility focus observation, metadata only.
// No request/prompt for permissions; no AXValue/selected text access, no
// observer or global keyboard monitoring. This is a point-in-time witness,
// NOT proof that no intervening focus change happened between callbacks.
- (nullable NSDictionary<NSString *, id> *)recoveryFocusedFieldWitness:
    (NSDictionary<NSString *, id> *)evidence {
  if (!AXIsProcessTrusted() || IsSecureEventInputEnabled() ||
      ![[self recoveryEvidenceForTransaction:evidence] isEqualToDictionary:evidence]) return nil;
  pid_t pid = [evidence[@"pid"] intValue];
  if (pid <= 0) return nil;
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  if (!app) return nil;
  CFTypeRef focused = NULL, again = NULL;
  CFArrayRef values = NULL;
  NSDictionary *result = nil;
  @try {
    if (AXUIElementSetMessagingTimeout(app, 0.02f) != kAXErrorSuccess ||
        AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute, &focused) != kAXErrorSuccess ||
        !focused || CFGetTypeID(focused) != AXUIElementGetTypeID()) return nil;
    AXUIElementRef field = (AXUIElementRef)focused;
    pid_t fieldPID = 0;
    if (AXUIElementGetPid(field, &fieldPID) != kAXErrorSuccess || fieldPID != pid ||
        AXUIElementSetMessagingTimeout(field, 0.02f) != kAXErrorSuccess) return nil;
    NSArray *attrs = @[(NSString *)kAXRoleAttribute, (NSString *)kAXSubroleAttribute,
                       (NSString *)kAXSelectedTextRangeAttribute, (NSString *)kAXNumberOfCharactersAttribute,
                       (NSString *)kAXFocusedAttribute, (NSString *)kAXEnabledAttribute];
    if (AXUIElementCopyMultipleAttributeValues(field, (CFArrayRef)attrs, 0, &values) != kAXErrorSuccess ||
        !values || CFArrayGetCount(values) != (CFIndex)attrs.count) return nil;
    NSArray *v = (NSArray *)values;
    id role = v[0], subrole = v[1], range = v[2], count = v[3];
    // Deliberately require a supported explicit non-secure subrole. An
    // unsupported/unknown AX attribute is not evidence of a safe field.
    if (![role isKindOfClass:NSString.class] || ![subrole isKindOfClass:NSString.class] ||
        (![(NSString *)role isEqualToString:(NSString *)kAXTextFieldRole] &&
         ![(NSString *)role isEqualToString:(NSString *)kAXTextAreaRole]) ||
        [(NSString *)subrole isEqualToString:(NSString *)kAXSecureTextFieldSubrole] ||
        !([v[4] isKindOfClass:NSNumber.class] && [v[4] boolValue]) ||
        !([v[5] isKindOfClass:NSNumber.class] && [v[5] boolValue]) ||
        ![count isKindOfClass:NSNumber.class] || [count longLongValue] < 0 ||
        CFGetTypeID((CFTypeRef)range) != AXValueGetTypeID()) return nil;
    CFRange selected;
    if (!AXValueGetValue((AXValueRef)range, kAXValueCFRangeType, &selected) ||
        selected.location < 0 || selected.length != 0 ||
        (NSUInteger)selected.location != [evidence[@"location"] unsignedIntegerValue] ||
        [count unsignedLongLongValue] != [evidence[@"length"] unsignedLongLongValue]) return nil;
    if (AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute, &again) != kAXErrorSuccess ||
        !again || !CFEqual(focused, again) || !AXIsProcessTrusted() || IsSecureEventInputEnabled() ||
        ![[self recoveryEvidenceForTransaction:evidence] isEqualToDictionary:evidence]) return nil;
    // The returned AX identity is transient. Do not log/serialize it.
    result = @{@"field":(id)focused, @"pid":@(pid)};
  } @catch (NSException *exception) {
    (void)exception;
    return nil;
  } @finally {
    if (again) CFRelease(again);
    if (values) CFRelease(values);
    if (focused) CFRelease(focused);
    CFRelease(app);
  }
  return result;
}

- (nullable NSDictionary<NSString *, id> *)recoveryEvidenceForTransaction:
    (NSDictionary<NSString *, id> *)expected {
  if ([expected[@"independentDeletedTail"] boolValue]) return [self recoveryIndependentDeletedTailEvidence];
  if ([expected[@"simple"] boolValue]) return [self recoverySimpleTransactionEvidence];
  return expected[@"selectionLength"] != nil
    ? [self recoverySelectedTransactionEvidence] : [self recoveryTransactionEvidence];
}

// Same exact bounded native read for original ASCII or the current mark.
// The independent field/work check is mandatory immediately around each IPC.
- (nullable NSString *)recoveryReadTransactionRange:(NSRange)range
                                     expectedEvidence:(NSDictionary<NSString *, id> *)evidence
                                             verified:(BOOL (^)(void))verified {
  if (!verified || range.location == NSNotFound || !range.length || range.length > 1024 ||
      range.location > NSNotFound - range.length || IsSecureEventInputEnabled()) return nil;
  @try {
    if (!verified() || ![[self recoveryEvidenceForTransaction:evidence] isEqualToDictionary:evidence]) return nil;
    NSUInteger markLength = [evidence[@"markedLength"] unsignedIntegerValue];
    if (markLength) {
      if (!NSEqualRanges(range,NSMakeRange([evidence[@"markedLocation"] unsignedIntegerValue],markLength))) return nil;
    } else if ([evidence[@"selectionLength"] unsignedIntegerValue] != 0) {
      NSRange selected = NSMakeRange([evidence[@"location"] unsignedIntegerValue],
                                     [evidence[@"selectionLength"] unsignedIntegerValue]);
      if (range.length > 256 || !NSEqualRanges(range,selected)) return nil;
    } else if (range.length > ([evidence[@"simple"] boolValue] ? 1024 : 256) ||
               range.location + range.length != [evidence[@"location"] unsignedIntegerValue]) return nil;
    id<IMKTextInput> client = [evidence[@"simple"] boolValue] ? (id<IMKTextInput>)kRecoveryCallbackSender : [self client];
    if (!client || (uintptr_t)client != kRecoveryCallbackSender || IsSecureEventInputEnabled()) return nil;
    NSString *plain = nil;
    if ([evidence[@"simple"] boolValue]) {
      plain = [self recoverySimpleExactRange:range client:client];
      if (!plain) return nil;
    } else {
      NSRange actual = NSMakeRange(NSNotFound, NSNotFound);
      plain = [[[client stringFromRange:range actualRange:&actual] copy] autorelease];
      if (!plain || !NSEqualRanges(actual,range) || plain.length != range.length ||
          IsSecureEventInputEnabled() || kRecoveryCallbackController != (uintptr_t)self) return nil;
    }
    if (!markLength && ![evidence[@"simple"] boolValue]) {
      for (NSUInteger i = 0; i < plain.length; i++) {
        unichar c = [plain characterAtIndex:i];
        if (c < 32 || c > 126) return nil;
      }
    }
    if (![evidence[@"simple"] boolValue]) {
      NSString *attributed = [[client attributedSubstringFromRange:range] string];
      if (![plain isEqualToString:attributed]) return nil;
    }
    if (!verified() || ![[self recoveryEvidenceForTransaction:evidence] isEqualToDictionary:evidence]) return nil;
    return plain;
  } @catch (NSException *exception) {
    (void)exception;
    return nil;
  }
}

// R56 transaction dispatch. The Swift one-shot transaction owns permission
// consumption and independent postconditions. YES only means dispatched,
// never verified completion; no fallback unmark/insert or sentinel ranges.
- (BOOL)recoveryDispatchMarkedText:(NSString *)text
                         selection:(NSRange)selection
                        replacing:(NSRange)range
                      expectedText:(NSString *)expectedText
                  expectedEvidence:(NSDictionary<NSString *, id> *)evidence
                          verified:(BOOL (^)(void))verified {
  // R70: historical D2 write entry deliberately inert in A2.
  (void)text; (void)selection; (void)range; (void)expectedText; (void)evidence; (void)verified;
  return NO;
}

- (BOOL)recoveryDispatchRestore:(NSString *)original
                       replacing:(NSRange)range
                     expectedText:(NSString *)expectedText
                 expectedEvidence:(NSDictionary<NSString *, id> *)evidence
                         verified:(BOOL (^)(void))verified {
  // R70: historical D2 write entry deliberately inert in A2.
  (void)original; (void)range; (void)expectedText; (void)evidence; (void)verified;
  return NO;
}

// R67: explicit final insertion on the same verified mark. Never fall
// back to another selector, sentinel range, unmark or duplicate insertion.
- (BOOL)recoveryDispatchCommittedText:(NSString *)text
                       replacing:(NSRange)range
                     expectedText:(NSString *)expectedText
                 expectedEvidence:(NSDictionary<NSString *, id> *)evidence
                         verified:(BOOL (^)(void))verified {
  // R70: historical D2 write entry deliberately inert in A2.
  (void)text; (void)range; (void)expectedText; (void)evidence; (void)verified;
  return NO;
}

- (CGRect)clientFirstRectForCharacterRange:(NSRange)range
                               actualRange:(nullable NSRange *)actualRangeOut {
  id<IMKTextInput> client = [self client];
  if (!client) return CGRectNull;
  return [client firstRectForCharacterRange:range actualRange:actualRangeOut];
}

- (nullable NSString *)clientStringFromRange:(NSRange)range
                                 actualRange:(nullable NSRange *)actualRangeOut {
  id<IMKTextInput> client = [self client];
  if (![(id<NSObject>)client respondsToSelector:@selector(stringFromRange:actualRange:)]) return nil;
  NSString *result = nil;
  @autoreleasepool {
    result = [[client stringFromRange:range actualRange:actualRangeOut] retain];
  }
  return [result autorelease];
}

- (nullable NSString *)clientUniqueIdentifierString {
  id<IMKTextInput> client = [self client];
  if (![(id<NSObject>)client respondsToSelector:@selector(uniqueClientIdentifierString)]) return nil;
  NSString *result = nil;
  @autoreleasepool {
    result = [[client uniqueClientIdentifierString] retain];
  }
  return [result autorelease];
}

- (BOOL)clientSupportsUnicode {
  id<IMKTextInput> client = [self client];
  if (!client) return NO;
  return [client supportsUnicode];
}

- (nullable NSArray *)clientValidAttributesForMarkedText {
  id<IMKTextInput> client = [self client];
  if (!client) return nil;
  NSArray *result = nil;
  @autoreleasepool {
    result = [[client validAttributesForMarkedText] retain];
  }
  return [result autorelease];
}

- (NSInteger)clientCharacterIndexForPoint:(CGPoint)point
                                 tracking:(NSInteger)tracking
                            inMarkedRange:(nullable BOOL *)inMarkedRange {
  id<IMKTextInput> client = [self client];
  if (!client) return NSNotFound;
  return [client characterIndexForPoint:point tracking:tracking inMarkedRange:inMarkedRange];
}

- (NSInteger)clientLength {
  id<IMKTextInput> client = [self client];
  if (!client) return 0;
  return [client length];
}

- (nullable NSAttributedString *)clientAttributedSubstringFromRange:(NSRange)range {
  id<IMKTextInput> client = [self client];
  if (![(id<NSObject>)client respondsToSelector:@selector(attributedSubstringFromRange:)]) return nil;
  NSAttributedString *result = nil;
  @autoreleasepool {
    result = [[client attributedSubstringFromRange:range] retain];
  }
  return [result autorelease];
}

- (NSRange)clientMarkedRange {
  id<IMKTextInput> client = [self client];
  if (![(id<NSObject>)client respondsToSelector:@selector(markedRange)]) return NSMakeRange(NSNotFound, 0);
  BOOL traceSynthetic = [[[NSBundle mainBundle] bundleIdentifier]
    isEqualToString:@"dev.yorkson99.inputmethod.SengenSTG"] &&
    [(id<NSObject>)client respondsToSelector:@selector(bundleIdentifier)] &&
    [[client bundleIdentifier] isEqualToString:@"dev.yorkson99.sengen.stg.acceptance"];
  uint64_t before = traceSynthetic ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0;
  NSRange range = [client markedRange];
  if (traceSynthetic) {
    uint64_t after = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    os_log_t logger = os_log_create("dev.yorkson99.inputmethod.SengenSTG", "K1Acceptance");
    os_log_with_type(logger, OS_LOG_TYPE_DEFAULT,
      "proxy_mark before=%{public}llu after=%{public}llu location=%{public}llu length=%{public}llu",
      (unsigned long long)before, (unsigned long long)after,
      (unsigned long long)range.location, (unsigned long long)range.length);
  }
  return range;
}

- (NSRange)clientSelectedRange {
  id<IMKTextInput> client = [self client];
  if (![(id<NSObject>)client respondsToSelector:@selector(selectedRange)]) return NSMakeRange(NSNotFound, 0);
  return [client selectedRange];
}

- (int32_t)clientWindowLevel {
  id<IMKTextInput> client = [self client];
  if (!client) return MAX(CGShieldingWindowLevel() - 3, 0);
  return (int32_t)[client windowLevel];
}

- (BOOL)clientSupportsProperty:(unsigned int)property {
  id<IMKTextInput> client = [self client];
  if (!client) return NO;
  return [client supportsProperty:property];
}

// MARK: - IMKTextInput_NSAppearance

- (BOOL)clientIsDarkMode {
  id client = [self client];
  if (!client) return NO;
  if (![client respondsToSelector:@selector(windowEffectiveAppearance)]) return NO;
  id appearance = [client performSelector:@selector(windowEffectiveAppearance)];
  if (!appearance) return NO;
  return [[appearance valueForKey:@"name"] containsString:@"Dark"];
}

@end

#pragma clang diagnostic pop

NS_ASSUME_NONNULL_END
