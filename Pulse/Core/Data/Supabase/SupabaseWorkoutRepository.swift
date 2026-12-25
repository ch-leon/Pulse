import Foundation
import Supabase

/// Workouts (routines). Reads hydrate the full exercise/set graph. A workout must
/// belong to a program (FK), so `saveWorkout` attaches a new one to the user's
/// active program (falling back to their first program, or a new one if they have
/// none), mirroring the mock.
struct SupabaseWorkoutRepository: WorkoutRepository {
    let client: SupabaseClient

    static let graphSelect = "*,workout_exercises(*,exercises(*,variations!variations_exercise_id_fkey(*),exercise_notes(text)),set_specs(*))"

    private struct ProgramIDRow: Decodable { let id: UUID; let isActive: Bool }
    private struct IDRow: Decodable { let id: UUID }

    func fetchWorkouts() async throws -> [Workout] {
        let rows: [WorkoutRow] = try await client
            .from("workouts").select(Self.graphSelect).order("order")
            .execute().value
        return rows.map { $0.toModel() }
    }

    func fetchWorkout(id: Workout.ID) async throws -> Workout? {
        let rows: [WorkoutRow] = try await client
            .from("workouts").select(Self.graphSelect).eq("id", value: id.uuidString).limit(1)
            .execute().value
        return rows.first?.toModel()
    }

    func todaysWorkout(on date: Date) async throws -> Workout? {
        let appWeekday = ScheduleResolver.appWeekday(of: date, calendar: .training)
        let rows: [WorkoutRow] = try await client
            .from("workouts").select(Self.graphSelect)
            .contains("weekdays", value: [appWeekday]).limit(1)
            .execute().value
        return rows.first?.toModel()
    }

    func saveWorkout(_ workout: Workout) async throws -> Workout {
        // Update the workout's OWN row in place. A delete+reinsert (the previous
        // approach) reset folder_id (not carried by WorkoutWriteRow) and tripped
        // plan_entries.workout_id's `on delete set null`, silently un-foldering the
        // workout and wiping its specific-date schedule (BAK-60). The update leaves
        // folder_id, program_id and plan_entries intact; only a new workout is given
        // a program.
        var row = WorkoutWriteRow(
            id: workout.id, name: workout.name,
            weekdays: workout.weekdays, order: workout.order,
            targets: workout.targets.map(\.rawValue),
            restSeconds: workout.restSeconds, notes: workout.notes)
        let updated: [IDRow] = try await client.from("workouts")
            .update(row).eq("id", value: workout.id.uuidString).select("id").execute().value
        if updated.isEmpty {
            row.programId = try await targetProgramID()
            try await client.from("workouts").insert(row).execute()
        }
        // Replace only the children: delete this workout's exercises (cascades
        // set_specs) then re-insert the exercise/set graph.
        try await client.from("workout_exercises")
            .delete().eq("workout_id", value: workout.id.uuidString).execute()
        try await WorkoutGraphWriter(client: client).insertChildren(of: workout)
        return try await fetchWorkout(id: workout.id) ?? workout
    }

    func saveSetting(_ setting: WorkoutSetting, for id: Workout.ID) async throws {
        let updated: [IDRow] = try await client.from("workouts")
            .update(WorkoutSettingRow(setting: setting)).eq("id", value: id.uuidString)
            .select("id").execute().value
        guard !updated.isEmpty else { throw RepositoryError.notFound }
    }

    func deleteWorkout(id: Workout.ID) async throws {
        try await client.from("workouts").delete().eq("id", value: id.uuidString).execute()
    }

    /// The active program's id, or the user's first program — where a standalone
    /// saved workout is parented (the schema requires a program_id). A new account has
    /// neither, so it gets a program here.
    private func targetProgramID() async throws -> Program.ID {
        let rows: [ProgramIDRow] = try await client
            .from("programs").select("id,is_active").order("created_at")
            .execute().value
        if let program = rows.first(where: \.isActive) ?? rows.first { return program.id }
        // Uses the person's own id, so two devices doing this at once still make one program.
        let userID = try await client.auth.session.user.id
        let starter = Program.starter(id: userID)
        try await client.from("programs").upsert(ProgramWriteRow(
            id: starter.id, userId: userID, name: starter.name, weeks: starter.weeks,
            isActive: starter.isActive), onConflict: "id", ignoreDuplicates: true).execute()
        return starter.id
    }
}
