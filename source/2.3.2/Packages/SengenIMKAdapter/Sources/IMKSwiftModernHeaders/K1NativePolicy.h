// SPDX-License-Identifier: MulanPSL-2.0
// Research-only decision rules for the fixed STG single-editor fixture.
#ifndef SENGEN_K1_NATIVE_POLICY_H
#define SENGEN_K1_NATIVE_POLICY_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum { K1MarkUnknown, K1MarkEmpty, K1MarkPresent } K1MarkState;
typedef struct {
  bool scope, selection, stable, lengthExact, plainExact, attributedExact, conflict;
  K1MarkState mark;
} K1FixtureEvidence;

static inline bool K1FixtureVerified(K1FixtureEvidence e) {
  return e.scope && e.selection && e.stable && !e.conflict &&
    (e.plainExact || (e.lengthExact && e.attributedExact));
}
static inline bool K1SyntheticWriteAllowed(K1FixtureEvidence e, bool dedicatedHost) {
  return dedicatedHost && K1FixtureVerified(e) &&
    (e.mark == K1MarkEmpty || e.mark == K1MarkUnknown);
}
static inline bool K1SyntheticRestoreAllowed(K1FixtureEvidence e, bool dedicatedHost,
                                             bool sameTransaction, bool exactOwnMark) {
  return dedicatedHost && sameTransaction && exactOwnMark &&
    e.mark == K1MarkPresent && K1FixtureVerified(e);
}
// Classification is observation only; never normalize a remote range by subtraction.
typedef enum { K1CoordinateUnknown, K1CoordinateExact, K1CoordinateOldCaret,
               K1CoordinateOther } K1CoordinateClass;
static inline K1CoordinateClass K1ClassifyCoordinate(size_t location, size_t length,
    size_t start, size_t originalLength, size_t markedLength, size_t notFound) {
  if (location == notFound || length == notFound || markedLength == 0 ||
      start > SIZE_MAX - originalLength) return K1CoordinateUnknown;
  if (length != markedLength) return K1CoordinateOther;
  if (location == start) return K1CoordinateExact;
  if (location == start + originalLength) return K1CoordinateOldCaret;
  return K1CoordinateOther;
}
// Only the R47 disposable editor enforces an independent pre-mutation guard.
// This permits a *research request*, not a production write authorization.
// Neither unknown nor arbitrary contradictory ranges are accepted.
static inline bool K1GuardedResearchRequest(K1FixtureEvidence e, bool guardedEditor,
    bool sameTransaction, K1CoordinateClass coordinate) {
  return guardedEditor && sameTransaction && e.mark == K1MarkPresent &&
    K1FixtureVerified(e) && e.lengthExact && e.plainExact && e.attributedExact &&
    (coordinate == K1CoordinateExact || coordinate == K1CoordinateOldCaret);
}
// R52 controller-client contrast: sender and freshly resolved controller
// client must each independently meet the existing research write policy,
// with both exact string representations. No fallback or second dispatch.
static inline bool K1R52ProxyCommitAllowed(K1FixtureEvidence sender, K1FixtureEvidence proxy,
    bool dedicatedHost, bool sameScope, bool unusedAttempt) {
  return sameScope && unusedAttempt && K1SyntheticWriteAllowed(sender,dedicatedHost) &&
    K1SyntheticWriteAllowed(proxy,dedicatedHost) &&
    sender.plainExact && sender.attributedExact && proxy.plainExact && proxy.attributedExact;
}
#endif
