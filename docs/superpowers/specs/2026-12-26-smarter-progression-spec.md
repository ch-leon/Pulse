# Smarter progression, part 1 — Spec

**Date:** 2026-12-26
**Status:** Approved
**Issue:** #122 (first of two parts)
**Replaces:** the suggestion rule in `2026-06-10-progressive-overload-suggestions-spec.md`

## Problem

Each set was judged alone against its planned reps. Two sets of 12 done as 60 kg × 12, 10 suggested
62.5 kg for the first set and 60 kg for the second. Logged effort, skipped sets, exercise order and the
workout the numbers came from were ignored. Bodyweight lifts were told to add 2.5 kg.

## Rule

It applies to an exercise's working sets together. It stays a suggestion: the lifter can change any number.

| Last time | Next time |
| --- | --- |
| Every set reached its planned reps | One step heavier on every set |
| Any set short, or done lighter than earlier sets planned alike | Same weight, one more rep on each set, up to the planned reps |
| Reps reached, but a set logged RIR 2 or more below plan | Same weight and reps |
| Fewer than two sets done, when two or more were planned | Same weight |
| Three weeks or more since the exercise was trained on this setup | Same weight |
| Bodyweight (0 kg) | One more rep, never weight |
| Already on the machine's heaviest setting | One more rep |

- A step is the next setting on a saved machine, otherwise 2.5 kg or 5 lb.
- A set logged without RIR is judged on reps alone.
- Sets skipped last time don't count as a miss. Optional sets (#104) will make this explicit.
- Sets are planned alike when they have the same reps and the same planned weight, if any.
- Pyramids, sets that work up in weight, and back-off sets with planned weights keep their own weight.
- A set with nothing like it last time gets no suggestion.
- Changing the weight on a set carries on to later sets planned alike. When the next set
  was due to step up anyway (50, then 60), only a change bigger than that step carries on.
- An exercise that appears twice in a workout is compared place by place.
- With "Auto-progress weight" off, each set repeats last time, as before.

## Which workout it compares with

Same exercise, variation, machine and load convention, as before. Among those:

1. The latest time the same workout was done in the past 28 days with the exercise at a similar point
   (within four logged sets).
2. Otherwise the most recent time. The set card then says why, such as "From Upper B".

The set card shows the date, sets and logged effort behind the suggestion.

## Not in this part

Rep ranges, stall messages, the extra reps before a big jump, and spotting a changed target need stored
ranges and a migration. They follow once #91 and #104 are done. No schema changes here.

The three weeks, 28 days and four sets are starting values, to adjust after use.
