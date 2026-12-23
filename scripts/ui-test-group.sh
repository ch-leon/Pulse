#!/usr/bin/env bash
#
# ui-test-group.sh: the xcodebuild arguments for one of the three UI test groups
# that CI runs side by side. Groups 1 and 2 name their classes. Group 3 is
# everything else, so a new or renamed class always runs without editing this file.
#
#   xcodebuild ... test-without-building $(scripts/ui-test-group.sh 1)
#
# Measured on 23 December 2026, groups 1 and 2 take about 12.5 minutes and group 3
# about 11, plus 2 for the unit tests that run with it. If one gets much slower than
# the others, move a class between the lists.
#
set -euo pipefail

group1="ActiveWorkoutFlowTests ExerciseDetailUITests DesignSystemUITests StatsTests WorkoutScheduleUITests"
group2="CustomExerciseFlowUITests HistorySessionDetailUITests TempoUITests PlanTabTests CreateWizardUITests
  WorkoutSettingsUITests"

case "${1:-}" in
  1) printf -- '-only-testing:PulseUITests/%s\n' $group1 ;;
  2) printf -- '-only-testing:PulseUITests/%s\n' $group2 ;;
  3)
    # Only skips here: mixing them with -only-testing depends on which one wins.
    echo "-skip-testing:PulseTests"
    printf -- '-skip-testing:PulseUITests/%s\n' $group1 $group2
    ;;
  *)
    echo "usage: $0 1|2|3" >&2
    exit 2
    ;;
esac
