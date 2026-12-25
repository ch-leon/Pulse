# Saving workouts from other tools

A script or assistant can save a finished workout to Pulse with one database function,
`save_finished_workout`. The workout then shows in History, can move the rolling cycle on, and
feeds the next weight suggestion. It isn't added to Apple Health, because only the app can do that.

It saves the whole workout or nothing. If something is wrong, the error says what, and which set.

## What to send

```json
{
  "id": "5b0c2f5e-3f0a-4f0e-9a53-0d7a4c1f9b11",
  "workout_id": "…",
  "started_at": "2026-01-31T18:00:00+10:00",
  "ended_at": "2026-01-31T19:05:00+10:00",
  "counts_toward_rotation": true,
  "sets": [
    { "exercise_id": "…", "variation_id": "…", "machine_id": "…",
      "type": "working", "reps": 10, "weight": 42.5, "rir": 1 }
  ]
}
```

### Workout

| Field | Needed | Meaning |
|---|---|---|
| `id` | Yes | A new UUID that you choose. Use the same one if you try again |
| `workout_id` | To count toward the rotation | The workout in the library that was done |
| `workout_name` | If there is no `workout_id` | The name to show in History. Otherwise the workout's own name is used |
| `started_at`, `ended_at` | Yes | Date, time and UTC offset, at most 24 hours apart and not in the future |
| `counts_toward_rotation` | Yes | `true` ticks the workout off in the rolling cycle, if it's in the cycle and was done after the cycle began. `false` only records it |
| `sets` | Yes | Every set, in the order it was done |

### Each set

| Field | Needed | Meaning |
|---|---|---|
| `exercise_id` | Yes | The exercise |
| `variation_id` | If the exercise has a usual variation | The variation that was done |
| `machine_id` | If a machine was used | The machine, if it's saved in Pulse for this exercise. Not for dumbbell variations |
| `load_convention` | No | What the weight counts: `total`, `per_hand` or `per_leg`. Best left out: it then follows the machine, or is `total` without one |
| `type` | Yes | `working`, `warmup`, `dropset`, `failure` or `amrap` |
| `reps` | Yes | Full reps |
| `weight` | Yes | Kilograms, under 2000. Use 0 for none |
| `rir` | No | Reps left in reserve |
| `partial_reps` | No | Extra partial reps after the full ones. 0 is the same as leaving it out |
| `template_order` | No | The set's place in the planned workout, counting every set from 0. Supersets alternate between their exercises. Leave it out for unplanned sets |

The next weight suggestion comes from the latest `working` sets with the same exercise, variation,
machine and load type, so each combination has its own history. If the exercise has a saved machine,
the app starts with that one, so sets sent without it aren't suggested. Without a machine, it looks for
`total` unless the person picks another load type during the workout. Dumbbell weights sent as
`per_hand` therefore aren't suggested by default.

## Trying again

If you don't hear back, send the same workout with the same `id`. The function returns `true` when
it saved the workout, and `false` when that `id` was already saved, in which case nothing changes.

## Training that was also logged in the app

The function refuses a workout that overlaps with a saved one, and gives that one's name, time and id.
It skips saved workouts longer than 24 hours, because those were left open by mistake.
It can't see a workout that is still on the phone, and the app doesn't check for one saved by a tool.
If both save the same training, both are kept and both count. So log each workout in one place, and
let the app finish syncing before a tool saves anything.

If the saved workout is the wrong one, ask the person before deleting it. Its sets go with it:

```sql
delete from public.sessions where id = '<its id>';
```

## How to call it

The function runs as the person who trained, so it can only use their workouts and machines. It
refuses admin roles, which could mix up two people's data.

**Over the API**, with that person's access token:

```
POST https://<project>.supabase.co/rest/v1/rpc/save_finished_workout
apikey: <the project's public key>
Authorization: Bearer <the person's access token>
Content-Type: application/json

{ "workout": { … } }
```

**With direct database access**, become that person for one transaction:

```sql
begin;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "<their user id>", "role": "authenticated"}', true);
select public.save_finished_workout('{ … }'::jsonb);
commit;
```

## Finding the ids

Run these as the same person, in the same way:

```sql
select id, name from public.workouts order by name;
select id, name, default_variation_id from public.exercises where archived_at is null order by name;
select id, name, exercise_id from public.variations where archived_at is null order by name;
select id, name, exercise_id, convention from public.machines where archived_at is null order by name;
```
