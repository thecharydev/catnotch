#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT_DIR"

if [ -z "${DEVELOPER_DIR:-}" ] && [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

PROJECT="macos/CatNotch.xcodeproj"
SCHEME="CatNotch"
DEST="${CATNOTCH_TEST_DESTINATION:-platform=macOS,arch=arm64}"
DD="${CATNOTCH_DERIVED_DATA:-macos/build/dd}"
REPORTS_DIR="${CATNOTCH_REPORTS_DIR:-macos/build/reports}"
mkdir -p "$REPORTS_DIR"
export TEST_RUNNER_CATNOTCH_SNAPSHOT_ARTIFACTS_DIR="${CATNOTCH_SNAPSHOT_ARTIFACTS_DIR:-$ROOT_DIR/$REPORTS_DIR/snapshot-artifacts}"

MODE="${1:-}"
FEATURE_ARG="${2:-}"

if [ -z "$MODE" ]; then
  echo "Usage: $0 <unit|integration|regression|ui|visual|performance|smoke|feature|quick|all|release> [feature]" >&2
  exit 1
fi

ONLY_ARGS=()
COVERAGE_FLAG="-enableCodeCoverage YES"
EXTRA_ACTION="test"

add_unit_suites() {
  local suites=(
    "CatNotchCoreTests/AgendaUnitTests"
    "CatNotchCoreTests/AgentCompletionCoordinatorTests"
    "CatNotchCoreTests/AiLimitsUnitTests"
    "CatNotchCoreTests/AppInstallUnitTests"
    "CatNotchCoreTests/BalancedGlanceUnitTests"
    "CatNotchCoreTests/CatNotchStoreUnitTests"
    "CatNotchCoreTests/ClaudeHookServer"
    "CatNotchCoreTests/ClaudeSessionStates"
    "CatNotchCoreTests/ClaudeInterrupts"
    "CatNotchCoreTests/ClaudeLastMessage"
    "CatNotchCoreTests/ClaudeArchiveAndFocus"
    "CatNotchCoreTests/ClaudeTitleAndActivity"
    "CatNotchCoreTests/ClaudeActivityText"
    "CatNotchCoreTests/ClaudeProviderSessionsUnitTests"
    "CatNotchCoreTests/CompanionUnitTests"
    "CatNotchCoreTests/DisplaySelectionUnitTests"
    "CatNotchCoreTests/FocusTimerUnitTests"
    "CatNotchCoreTests/ForegroundStateUnitTests"
    "CatNotchCoreTests/GlanceUnitTests"
    "CatNotchCoreTests/HomeTilesUnitTests"
    "CatNotchCoreTests/LaunchExperienceUnitTests"
    "CatNotchCoreTests/MultiDisplayCoordinatorUnitTests"
    "CatNotchCoreTests/NotchHoverUnitTests"
    "CatNotchCoreTests/NotchKeysUnitTests"
    "CatNotchCoreTests/NotchLayoutUnitTests"
    "CatNotchCoreTests/NotchLookUnitTests"
    "CatNotchCoreTests/NotchPagesUnitTests"
    "CatNotchCoreTests/NotchSizeUnitTests"
    "CatNotchCoreTests/NowPlayingUnitTests"
    "CatNotchCoreTests/OnboardingUnitTests"
    "CatNotchCoreTests/ReloadMotionUnitTests"
    "CatNotchCoreTests/SettingsSearchUnitTests"
    "CatNotchCoreTests/ShelfUnitTests"
    "CatNotchCoreTests/TasksUnitTests"
    "CatNotchCoreTests/UpdateSchedulerUnitTests"
    "CatNotchCoreTests/UpdateUnitTests"
  )
  for s in "${suites[@]}"; do
    ONLY_ARGS+=("-only-testing:$s")
  done
}

case "$MODE" in
  unit)
    add_unit_suites
    ;;
  integration)
    ONLY_ARGS+=("-only-testing:CatNotchCoreTests/CoreIntegrationTests")
    ONLY_ARGS+=("-only-testing:CatNotchAppTests/AppIntegrationTests")
    ;;
  regression)
    ONLY_ARGS+=("-only-testing:CatNotchCoreTests/CoreRegressionTests")
    ONLY_ARGS+=("-only-testing:CatNotchAppTests/AppRegressionTests")
    ;;
  ui)
    ONLY_ARGS+=("-only-testing:CatNotchUITests")
    ;;
  visual)
    ONLY_ARGS+=("-only-testing:CatNotchAppTests/VisualRegressionTests")
    ;;
  performance)
    ONLY_ARGS+=("-only-testing:CatNotchAppTests/PerformanceTests")
    ;;
  smoke)
    ONLY_ARGS+=("-only-testing:CatNotchCoreTests/CoreSmokeTests")
    ONLY_ARGS+=("-only-testing:CatNotchAppTests/AppSmokeTests")
    ;;
  quick)
    ONLY_ARGS+=("-only-testing:CatNotchCoreTests/CoreSmokeTests")
    ONLY_ARGS+=("-only-testing:CatNotchAppTests/AppSmokeTests")
    ONLY_ARGS+=("-only-testing:CatNotchCoreTests/CoreRegressionTests")
    ONLY_ARGS+=("-only-testing:CatNotchAppTests/AppRegressionTests")
    ;;
  all)
    ONLY_ARGS+=("-only-testing:CatNotchCoreTests")
    ONLY_ARGS+=("-only-testing:CatNotchAppTests")
    if [ "${CATNOTCH_INCLUDE_UI_TESTS:-0}" = "1" ]; then
      ONLY_ARGS+=("-only-testing:CatNotchUITests")
    fi
    ;;
  release)
    macos/scripts/release-native.check.sh
    ONLY_ARGS+=("-only-testing:CatNotchCoreTests")
    ONLY_ARGS+=("-only-testing:CatNotchAppTests/AppSmokeTests")
    ONLY_ARGS+=("-only-testing:CatNotchAppTests/AppIntegrationTests")
    ONLY_ARGS+=("-only-testing:CatNotchAppTests/AppRegressionTests")
    ONLY_ARGS+=("-only-testing:CatNotchAppTests/VisualRegressionTests")
    ;;
  feature)
    if [ -z "$FEATURE_ARG" ]; then
      echo "Error: FEATURE is required. Example: make test-feature FEATURE=files" >&2
      echo "Valid features: notch, keyboard, displays, ai, subagents, files, media, focus, calendar, companion, settings, onboarding, updates, system, animations" >&2
      exit 1
    fi
    case "$FEATURE_ARG" in
      notch|lifecycle)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/NotchHoverUnitTests" "-only-testing:CatNotchCoreTests/NotchLayoutUnitTests" "-only-testing:CatNotchCoreTests/NotchSizeUnitTests")
        ;;
      keyboard|keys|focus-management)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/NotchKeysUnitTests" "-only-testing:CatNotchCoreTests/ForegroundStateUnitTests")
        ;;
      displays|multidisplay|multi-display|glance)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/MultiDisplayCoordinatorUnitTests" "-only-testing:CatNotchCoreTests/DisplaySelectionUnitTests" "-only-testing:CatNotchCoreTests/BalancedGlanceUnitTests")
        ;;
      ai|agents|claude|codex)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/ClaudeHookServer" "-only-testing:CatNotchCoreTests/ClaudeSessionStates" "-only-testing:CatNotchCoreTests/ClaudeInterrupts" "-only-testing:CatNotchCoreTests/ClaudeLastMessage" "-only-testing:CatNotchCoreTests/ClaudeArchiveAndFocus" "-only-testing:CatNotchCoreTests/ClaudeTitleAndActivity" "-only-testing:CatNotchCoreTests/ClaudeActivityText" "-only-testing:CatNotchCoreTests/ClaudeProviderSessionsUnitTests" "-only-testing:CatNotchCoreTests/AiLimitsUnitTests")
        ;;
      subagents|subagent)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/AgentCompletionCoordinatorTests")
        ;;
      files|shelf|screenshots)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/ShelfUnitTests")
        ;;
      media|music|nowplaying)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/NowPlayingUnitTests")
        ;;
      focus|tasks|timer)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/FocusTimerUnitTests" "-only-testing:CatNotchCoreTests/TasksUnitTests")
        ;;
      calendar|reminders|agenda)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/AgendaUnitTests")
        ;;
      companion|appearance|themes|tiles)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/CompanionUnitTests" "-only-testing:CatNotchCoreTests/NotchLookUnitTests" "-only-testing:CatNotchCoreTests/HomeTilesUnitTests")
        ;;
      settings|store|persistence)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/CatNotchStoreUnitTests" "-only-testing:CatNotchCoreTests/SettingsSearchUnitTests")
        ;;
      onboarding|welcome)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/OnboardingUnitTests" "-only-testing:CatNotchCoreTests/LaunchExperienceUnitTests")
        ;;
      updates|install|update)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/UpdateUnitTests" "-only-testing:CatNotchCoreTests/UpdateSchedulerUnitTests" "-only-testing:CatNotchCoreTests/AppInstallUnitTests")
        ;;
      system|integrations)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/GlanceUnitTests")
        ;;
      animations|motion)
        ONLY_ARGS+=("-only-testing:CatNotchCoreTests/ReloadMotionUnitTests")
        ;;
      *)
        echo "Error: Unknown FEATURE '$FEATURE_ARG'." >&2
        echo "Valid features: notch, keyboard, displays, ai, subagents, files, media, focus, calendar, companion, settings, onboarding, updates, system, animations" >&2
        exit 1
        ;;
    esac
    ;;
  *)
    echo "Error: Unknown test mode '$MODE'." >&2
    exit 1
    ;;
esac

REPORT_NAME="$MODE"
if [ -n "$FEATURE_ARG" ]; then
  REPORT_NAME="${MODE}-${FEATURE_ARG}"
fi
XCRESULT="$REPORTS_DIR/${REPORT_NAME}.xcresult"
LOG_FILE="$REPORTS_DIR/${REPORT_NAME}.log"
rm -rf "$XCRESULT"

echo "==> Running CatNotch tests: $REPORT_NAME"
set +e
xcodebuild "$EXTRA_ACTION" \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -destination "$DEST" \
  -derivedDataPath "$DD" \
  $COVERAGE_FLAG \
  -resultBundlePath "$XCRESULT" \
  "${ONLY_ARGS[@]}" \
  2>&1 | tee "$LOG_FILE"
STATUS=${PIPESTATUS[0]}
set -e

if [ "$STATUS" -ne 0 ]; then
  echo "FAIL: xcodebuild exited with status $STATUS for suite '$REPORT_NAME'." >&2
  exit "$STATUS"
fi

# Verify that at least 1 test actually ran (prevent silent 0-test false greens).
TOTAL_TESTS=$(python3 - "$XCRESULT" "$LOG_FILE" <<'PY'
import json, re, subprocess, sys
xcresult, log_path = sys.argv[1], sys.argv[2]
try:
    out = subprocess.check_output(
        ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", xcresult],
        stderr=subprocess.DEVNULL, text=True
    )
    data = json.loads(out)
    total = int(data.get("totalTestCount", 0))
    if total == 0:
        total = (
            int(data.get("passedTests", 0))
            + int(data.get("failedTests", 0))
            + int(data.get("skippedTests", 0))
            + int(data.get("expectedFailures", 0))
        )
    if total > 0:
        print(total)
        sys.exit(0)
except Exception:
    pass
# Fallback to log parsing
with open(log_path, "r", errors="ignore") as f:
    text = f.read()
matches = re.findall(r"(?:Executed|Test run with)\s+(\d+)\s+test", text)
print(sum(int(m) for m in matches))
PY
)

if [ "${TOTAL_TESTS:-0}" -le 0 ]; then
  echo "FAIL: Suite '$REPORT_NAME' selected 0 tests. Refusing to report success." >&2
  exit 1
fi

echo "==> Suite '$REPORT_NAME' passed ($TOTAL_TESTS tests). Result: $XCRESULT"
