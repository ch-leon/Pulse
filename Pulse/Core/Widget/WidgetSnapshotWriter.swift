import Foundation
import WidgetKit

/// App-side writer that maps the Today projection (`TodaySnapshot`) into a
/// `WidgetSnapshot`, persists it to the shared App Group, and asks WidgetKit to
/// reload (BAK-19). The widget extension only ever reads; this is the single
/// write path. `reload` is injected so tests don't touch the WidgetKit runtime.
struct WidgetSnapshotWriter {
    private let store: WidgetSnapshotStore
    private let reload: () -> Void

    init(store: WidgetSnapshotStore = WidgetSnapshotStore(),
         reload: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() }) {
        self.store = store
        self.reload = reload
    }

    /// Builds and persists a snapshot from the latest Today data + current palette.
    func update(from today: TodaySnapshot, palette: Palette, now: Date = .now) {
        store.write(map(today, palette: palette, now: now))
        reload()
    }

    /// Re-skins the stored snapshot for a palette change without re-fetching data.
    func repaint(palette: Palette) {
        var snapshot = store.read()
        snapshot.palette = palette.rawValue
        store.write(snapshot)
        reload()
    }

    func map(_ today: TodaySnapshot, palette: Palette, now: Date = .now) -> WidgetSnapshot {
        let card = today.today
        return WidgetSnapshot(
            palette: palette.rawValue,
            generatedAt: now,
            programLabel: card?.programLabel,
            dayLabel: card?.dayLabel,
            todayWorkoutName: card?.name,
            exerciseCount: card?.exerciseCount,
            week: cells(today.week),
            streak: today.streak,
            startRoute: (card == nil ? WidgetDeepLink.today : .startToday).url.absoluteString,
            dayKey: today.dayKey,
            upcoming: today.upcoming.map {
                WidgetDay(key: $0.dayKey, programLabel: $0.card?.programLabel, dayLabel: $0.card?.dayLabel,
                          workoutName: $0.card?.name, exerciseCount: $0.card?.exerciseCount,
                          week: cells($0.week), streak: $0.streak)
            })
    }

    private func cells(_ week: [WeekDayCell]) -> [WeekCellSnapshot] {
        week.map { WeekCellSnapshot(dayLetter: $0.dayLetter, state: $0.state.rawValue) }
    }
}
