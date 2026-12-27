// SPDX-License-Identifier: MulanPSL-2.0
// R70: Pure UTF-16 range policy. NSNotFound is supplied by the adapter.
#ifndef SENGEN_A2_RANGE_POLICY_H
#define SENGEN_A2_RANGE_POLICY_H
#include <stdbool.h>
#include <stddef.h>

typedef struct { size_t location, length; } SengenA2Range;

static inline bool SengenA2ValidRange(SengenA2Range r, size_t cap, size_t notFound) {
  return r.length > 0 && r.length <= cap && r.length < notFound &&
    r.location < notFound - r.length;
}

// Deleted-tail insertion is separate from the ordinary A2 nonempty range.
static inline bool SengenDeletedTailValidRange(SengenA2Range r, size_t cap,
                                               size_t documentLength, size_t notFound) {
  if (documentLength >= notFound || r.location > documentLength ||
      r.length > documentLength - r.location) return false;
  return r.length == 0 || SengenA2ValidRange(r,cap,notFound);
}

static inline bool SengenA2EmptyMark(SengenA2Range r, bool hasCapability,
                                     bool hasMark, size_t notFound) {
  if (hasCapability && hasMark) return false;
  if (r.length == 0) return true;
  return hasCapability && !hasMark &&
    r.location == notFound && r.length == notFound;
}

// An unknown coordinate is not proof of an empty mark. Arm may proceed
// with exact anchored text, empty selection and an empty local composition,
// but never against affirmative evidence of another mark.
static inline bool SengenA2ArmMarkCompatible(SengenA2Range r, bool capability,
                                            bool hasMark, size_t notFound) {
  return !(capability && hasMark) &&
    (r.location == notFound || r.length == 0);
}

static inline bool SengenA2MatchesMark(SengenA2Range original, SengenA2Range mark,
                                       size_t textLength, size_t notFound) {
  return SengenA2ValidRange(original, 256, notFound) &&
    SengenA2ValidRange(mark, 1024, notFound) &&
    original.location == mark.location && textLength == mark.length;
}

// A discrepant proxy mark coordinate is not by itself a rejection.
static inline bool SengenA2MarkEvidence(SengenA2Range anchor, SengenA2Range mark,
                                       SengenA2Range selection, size_t textLength,
                                       bool capability, bool hasMark, bool exact,
                                       bool stable, size_t notFound) {
  SengenA2Range expected = {anchor.location, textLength};
  if (!exact || !stable || !SengenA2ValidRange(anchor,256,notFound) ||
      !SengenA2ValidRange(expected,1024,notFound) ||
      (capability && !hasMark)) return false;
  if (SengenA2MatchesMark(anchor,mark,textLength,notFound)) return true;
  if (selection.location < expected.location ||
      selection.location > expected.location + expected.length ||
      selection.length > expected.location + expected.length - selection.location) return false;
  return (capability && hasMark) ||
    (SengenA2ValidRange(mark,1024,notFound) && mark.length == textLength);
}

// A zero-length anchor is valid only for the separate deleted-tail lane.
static inline bool SengenDeletedEmptyMarkEvidence(SengenA2Range anchor, SengenA2Range mark,
    SengenA2Range selection, size_t textLength, bool capability, bool hasMark,
    bool exact, bool stable, size_t notFound) {
  SengenA2Range expected = {anchor.location,textLength};
  return anchor.length == 0 && exact && stable && !(capability && !hasMark) &&
    SengenA2ValidRange(expected,1024,notFound) &&
    mark.location == expected.location && mark.length == textLength &&
    selection.location >= expected.location &&
    selection.location <= expected.location + expected.length &&
    selection.length <= expected.location + expected.length - selection.location;
}

static inline bool SengenA2ValidSelection(SengenA2Range selection, size_t textLength) {
  return textLength > 0 && textLength <= 1024 &&
    selection.location <= textLength && selection.length <= textLength - selection.location;
}

// An established composition can be erased, but an arm must never erase
// the original English without a nonempty first composition.
static inline bool SengenA2ValidMarkSelection(SengenA2Range selection, size_t textLength,
                                              bool first) {
  if (textLength == 0) return !first && selection.location == 0 && selection.length == 0;
  return SengenA2ValidSelection(selection,textLength);
}

static inline SengenA2Range SengenA2Replacement(SengenA2Range original, bool first,
                                                size_t notFound) {
  return first ? original : (SengenA2Range){notFound, 0};
}
#endif
