-- Lets a tool outside the app save a finished workout with its sets in one go (#106).
-- An error anywhere saves nothing. It runs as the signed-in user, so the usual access
-- rules apply. The fields are described in docs/saving-workouts-from-other-tools.md.
--
-- Returns true if it saved the workout, and false if that id was saved before.
create or replace function public.save_finished_workout(workout jsonb)
returns boolean language plpgsql security invoker set search_path = '' as $$
declare
    owner uuid := (select auth.uid());
    session record;
    earlier record;
    template_name text;
    item jsonb;
    item_number bigint;
    logged record;
    usual_variation uuid;
    equipment text;
    machine_load text;
    problem text;
    with_offset constant text := '^\d{4}-\d\d-\d\d[T ]\d\d:\d\d(:\d\d(\.\d+)?)? ?(Z|[+-]\d\d(:?\d\d)?)$';
begin
    -- An admin role skips the access rules, so it could mix up two people's data.
    if owner is null or not row_security_active('public.sessions') then
        raise exception 'Run this as the person who trained, not as an admin role';
    end if;

    select string_agg(key, ', ') into problem from jsonb_object_keys(workout) key
    where key not in ('id', 'workout_id', 'workout_name', 'started_at', 'ended_at', 'counts_toward_rotation', 'sets');
    if problem is not null then raise exception 'Unknown field: %', problem; end if;
    select string_agg(field, ', ') into problem
    from unnest(array['id', 'started_at', 'ended_at', 'counts_toward_rotation', 'sets']) field
    where workout ->> field is null;
    if problem is not null then raise exception 'Missing field: %', problem; end if;
    -- Without an offset the time would be read as UTC and could land on another day.
    if workout ->> 'started_at' !~ with_offset or workout ->> 'ended_at' !~ with_offset then
        raise exception 'started_at and ended_at need a date, a time and a UTC offset, like 2026-01-31T18:00:00+10:00';
    end if;
    select * into session from jsonb_to_record(workout) as fields(
        id uuid, workout_id uuid, workout_name text, started_at timestamptz, ended_at timestamptz,
        counts_toward_rotation boolean);
    session.workout_name := nullif(btrim(session.workout_name, E' \t\r\n'), '');

    -- One save at a time for each person, so a retry sees what the first try saved.
    perform pg_advisory_xact_lock(hashtextextended('save_finished_workout ' || owner, 0));
    select s.started_at, exists (select 1 from public.session_sets ss where ss.session_id = s.id) as has_sets
    into earlier from public.sessions s where s.id = session.id;
    if found then
        if earlier.started_at <> session.started_at then
            raise exception 'This id belongs to a workout that started at %', earlier.started_at;
        elsif not earlier.has_sets then
            raise exception 'A workout with this id was saved without its sets. Use a new id';
        end if;
        return false;
    end if;

    if session.ended_at < session.started_at or session.ended_at > session.started_at + interval '24 hours' then
        raise exception 'ended_at must be within 24 hours after started_at';
    elsif session.ended_at > now() + interval '5 minutes' then
        raise exception 'ended_at is in the future';
    elsif session.started_at < '2000-01-01T00:00:00Z' then
        raise exception 'started_at is before the year 2000';
    end if;
    -- Leaves out workouts without sets, and ones left open for days before they were finished.
    select s.id, s.workout_name, s.started_at into earlier from public.sessions s
    where s.user_id = owner and exists (select 1 from public.session_sets ss where ss.session_id = s.id)
        and (s.started_at = session.started_at
            or (s.started_at < session.ended_at and s.ended_at > session.started_at
                and s.ended_at <= s.started_at + interval '24 hours'))
    limit 1;
    if found then
        raise exception 'This overlaps with a saved workout: %, started at %, id %',
            coalesce(earlier.workout_name, 'no name'), earlier.started_at, earlier.id;
    end if;

    if session.workout_id is not null then
        select w.name into template_name from public.workouts w where w.id = session.workout_id;
        if not found then raise exception 'You have no workout with the id %', session.workout_id; end if;
    elsif session.counts_toward_rotation then
        raise exception 'A workout needs a workout_id to count toward the rotation';
    elsif session.workout_name is null then
        raise exception 'A workout needs a workout_id or a workout_name';
    end if;
    if jsonb_typeof(workout -> 'sets') <> 'array' or workout -> 'sets' = '[]' then
        raise exception 'sets must list at least one set';
    end if;

    insert into public.sessions (id, user_id, workout_id, workout_name, started_at, ended_at, counts_toward_rotation)
    values (session.id, owner, session.workout_id, coalesce(session.workout_name, template_name),
            session.started_at, session.ended_at, session.counts_toward_rotation);

    for item, item_number in select * from jsonb_array_elements(workout -> 'sets') with ordinality loop
        begin
            select string_agg(key, ', ') into problem from jsonb_object_keys(item) key
            where key not in ('exercise_id', 'variation_id', 'machine_id', 'load_convention', 'type',
                              'reps', 'weight', 'rir', 'partial_reps', 'template_order');
            if problem is not null then raise exception 'Unknown field: %', problem; end if;
            select string_agg(field, ', ') into problem
            from unnest(array['exercise_id', 'type', 'reps', 'weight']) field where item ->> field is null;
            if problem is not null then raise exception 'Missing field: %', problem; end if;
            select * into logged from jsonb_to_record(item) as fields(
                exercise_id uuid, variation_id uuid, machine_id uuid, load_convention text, type public.set_type,
                reps integer, weight numeric, rir smallint, partial_reps integer, template_order integer);
            -- Also refuses "NaN" and "Infinity", which the app can't read back.
            if not logged.weight < 2000 then raise exception 'weight must be in kilograms, and under 2000'; end if;

            select e.default_variation_id into usual_variation from public.exercises e where e.id = logged.exercise_id;
            if not found then raise exception 'There is no exercise with the id %', logged.exercise_id; end if;
            -- The app always logs one, and looks for the same one to suggest the next weight.
            if logged.variation_id is null and usual_variation is not null then
                raise exception 'variation_id is needed, because this exercise has variations';
            end if;
            equipment := null;
            if logged.variation_id is not null then
                select lower(btrim(coalesce(v.equipment, v.name))) into equipment from public.variations v
                where v.id = logged.variation_id and v.exercise_id = logged.exercise_id;
                if not found then
                    raise exception 'This exercise has no variation with the id %', logged.variation_id;
                end if;
            end if;
            machine_load := null;
            if logged.machine_id is not null then
                -- Same rule as Variation.usesDumbbells: the app keeps these apart from machines.
                if equipment in ('dumbbell', 'dumbbells', 'db', 'dbs') then
                    raise exception 'Leave out machine_id, because this is a dumbbell variation';
                end if;
                select m.convention into machine_load from public.machines m
                where m.id = logged.machine_id and m.exercise_id = logged.exercise_id;
                if not found then
                    raise exception 'You have no machine for this exercise with the id %', logged.machine_id;
                elsif logged.load_convention <> machine_load then
                    raise exception 'load_convention must be % for this machine', machine_load;
                end if;
            end if;

            insert into public.session_sets (session_id, exercise_id, variation_id, machine_id, load_convention,
                                             type, reps, weight, rir, partial_reps, template_order, "order")
            values (session.id, logged.exercise_id, logged.variation_id, logged.machine_id,
                    coalesce(logged.load_convention, machine_load, 'total'), logged.type, logged.reps,
                    logged.weight, logged.rir, nullif(logged.partial_reps, 0), logged.template_order, item_number - 1);
        exception when others then
            raise exception using errcode = sqlstate, message = format('Set %s: %s', item_number, sqlerrm);
        end;
    end loop;
    return true;
end $$;
revoke all on function public.save_finished_workout(jsonb) from public, anon;
grant execute on function public.save_finished_workout(jsonb) to authenticated;
