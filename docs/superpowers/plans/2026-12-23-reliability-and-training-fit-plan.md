# Reliability and training-fit plan

**Date:** 2026-12-23
**Status:** In progress
**Source:** Code review of `4041e2e` (main), compared with how the app is used in the gym.

## Goal

A lifter can trust Pulse with every workout: nothing logged is lost, days and records are right, and logging never waits on the network. Then the app supports the training style it is used for: a rolling rotation, two sets with an optional third, and double progression for each machine.

## Order of work

There are four steps, each a GitHub milestone. Issues hold the problem, the suggested fix and the checks for done. Dependencies are set on the issues, so GitHub shows what is blocked.

### Step 1: Stop losing data

| Issue | Work | Size | Blocked by | Migration |
| --- | --- | --- | --- | --- |
| #91 | Confirm which migrations are applied to the live database | Small | Nothing | No |
| #92 | Bring CI well under its 60-minute limit | Medium | Nothing | No |
| #93 | Never replace a running or recoverable workout when starting another | Small | Nothing | No |
| #94 | Stop a deleted workout from coming back | Small | Nothing | No |
| #95 | Don't allow Save until the workout editor has loaded | Small | Nothing | No |
| #96 | Use the typed weight and reps when Log is tapped | Small | Nothing | No |
| #97 | Ask before discarding a workout with logged sets | Small | Nothing | No |
| #98 | Stop one settings toggle from resetting all settings | Small | Nothing | No |
| #99 | Make Repeat workout work, and hide Duplicate until it does | Small | #93 | No |
| #100 | Fix unreadable text in light mode and on the Today card | Small | Nothing | No |

### Step 2: Fix what happens every session

| Issue | Work | Size | Blocked by | Migration |
| --- | --- | --- | --- | --- |
| #101 | Make Log available straight away on every set | Medium | Nothing | No |
| #102 | Use the phone's calendar for stats, records and schedules | Medium | Nothing | No |
| #103 | Correct the streak for rolling and weekday plans | Medium | #102 | No |
| #104 | Add optional sets that don't hold up the rotation | Medium | #91 | Yes |
| #105 | Set rest time per exercise | Medium | #91, #98 | Yes |
| #106 | Support workouts written by tools outside the app | Medium | #91 | Yes |

### Step 3: Safe saves and shared data

| Issue | Work | Size | Blocked by | Migration |
| --- | --- | --- | --- | --- |
| #107 | Stop saves from moving a workout to another program | Medium | #94 | No |
| #108 | Save workouts and programs all or nothing | Medium | #91, #107 | Yes |
| #109 | Show everything a folder delete will remove | Medium | Nothing | No |
| #110 | Keep unsaved edits when the workout settings sheet closes | Medium | #95, #107 | No |
| #111 | Use one saved settings store across the app | Medium | #98 | No |
| #112 | Share one saved copy of training history | Large | #102 | No |
| #113 | Make Today and Start work offline | Medium | #112, #111 | No |
| #114 | Use one rule for personal records | Medium | #112 | No |
| #115 | Mark planned days as done after a workout | Medium | #112 | No |

### Step 4: Split the engine and build on it

| Issue | Work | Size | Blocked by | Migration |
| --- | --- | --- | --- | --- |
| #116 | Split ActiveWorkoutModel into smaller parts | Large | #93, #96, #97, #101 | No |
| #117 | Record workout length from the last set | Medium | #91 | Yes |
| #118 | Fix Skip rest and leftover timers on the lock screen | Small | Nothing | No |
| #119 | Stop the widget showing yesterday's workout | Small | #93 | No |
| #120 | Make watch actions apply to the right set | Medium | #116 | No |
| #121 | Stop workouts appearing twice in Apple Health | Small | Nothing | No |
| #122 | Add double progression with rep ranges and effort | Large | #116, #104, #91 | Yes |
| #123 | Plan training blocks with deload weeks | Large | #122 | Yes |
| #124 | Log lengthened partials as part of the set | Small | #116 | No |
| #125 | Show weekly sets per muscle | Medium | #112 | No |
| #126 | Log sets with typed shorthand | Medium | #116 | No |
| #127 | Do a first accessibility and haptics pass | Medium | Nothing | No |

### Any time

| Issue | Work | Size | Blocked by | Migration |
| --- | --- | --- | --- | --- |
| #128 | Check six reported bugs before fixing them | Small | Nothing | No |
| #129 | Tidy up shared code and logging | Small | Nothing | No |

## Dependencies

```mermaid
graph LR
  start["#93 start"] --> repeat["#99 repeat"]
  days["#102 days"] --> streak["#103 streak"]
  db["#91 db"] --> optional["#104 optional"]
  db["#91 db"] --> rest["#105 rest"]
  prefs["#98 prefs"] --> rest["#105 rest"]
  db["#91 db"] --> external["#106 external"]
  deleted["#94 deleted"] --> program["#107 program"]
  db["#91 db"] --> atomic["#108 atomic"]
  program["#107 program"] --> atomic["#108 atomic"]
  editor["#95 editor"] --> unsaved["#110 unsaved"]
  program["#107 program"] --> unsaved["#110 unsaved"]
  prefs["#98 prefs"] --> settings["#111 settings"]
  days["#102 days"] --> history["#112 history"]
  history["#112 history"] --> offline["#113 offline"]
  settings["#111 settings"] --> offline["#113 offline"]
  history["#112 history"] --> records["#114 records"]
  history["#112 history"] --> done["#115 done"]
  start["#93 start"] --> split["#116 split"]
  typed["#96 typed"] --> split["#116 split"]
  discard["#97 discard"] --> split["#116 split"]
  lognet["#101 lognet"] --> split["#116 split"]
  db["#91 db"] --> length["#117 length"]
  start["#93 start"] --> widget["#119 widget"]
  split["#116 split"] --> watch["#120 watch"]
  split["#116 split"] --> progress["#122 progress"]
  optional["#104 optional"] --> progress["#122 progress"]
  db["#91 db"] --> progress["#122 progress"]
  progress["#122 progress"] --> deload["#123 deload"]
  split["#116 split"] --> partials["#124 partials"]
  history["#112 history"] --> weekly["#125 weekly"]
  split["#116 split"] --> quick["#126 quick"]
```

Issues without a line can be done in any order within their step.

## How each issue is done

1. Check open issues and pull requests for work on the same files.
2. Write a test that fails because of the bug. Prefer unit tests over UI tests until #92 is done, because the simulator job is close to its time limit.
3. Make the smallest fix that passes, using `Theme` tokens and going through repositories for data.
4. Open a pull request that closes the issue, with CI green. No test is skipped to get there.
5. For lock screen, widget, watch and Health work, also check on a real device.

## Decisions

- **Records** use best estimated one-rep max, and **days** use the phone's local time with Monday-start weeks, as in `2026-05-31-product-decisions.md`.
- **Optional sets** never make a workout shortened. Skipping a required set still asks, as it does now.
- **Weight suggestions** stay as suggestions. The lifter can always change the number.
- **Tools outside the app** should save finished workouts through one checked database function (#106), not by writing to tables.
- **Missed-day suggestions** stay in their trial. #125 only shows the counts.

## Needs the owner

- #91: confirm which migrations are on the live database. Every issue marked Migration waits for this.
- Applying each new migration to the live database, one approval at a time.
- #123: decide how weeks advance in a rolling cycle, since a missed day never skips a workout.

## Not in this plan

Share-to-import, sign-up and onboarding, a plate calculator, warm-up sets, Siri and Control Centre actions, and data export. They can be added later without changing this order.
