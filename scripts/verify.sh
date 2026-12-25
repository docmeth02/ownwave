#!/bin/bash
# Checks a working tree before it is merged: the project against its folders,
# both test schemes, and the app built for the iPhone simulator and for the
# Mac, which neither test scheme compiles and which otherwise fail only in
# the release's archives. A warning in the app's builds fails it too.
#
#   scripts/verify.sh

set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck source=scripts/simulators.sh
source scripts/simulators.sh

fail() { echo "verify: $*" >&2; exit 1; }

work=$(mktemp -d)
finish() {
  xcrun simctl terminate "$simulator" de.m2-entertainment.ownwave.watchkitapp 2>/dev/null || true
  xcrun simctl shutdown "$iphone_simulator" 2>/dev/null || true
}
trap finish EXIT

ruby scripts/check-project.rb || fail "the project does not match its folders (above)"

# tests <scheme> <destination> <log name>
tests() {
  local log="$work/$3.log"
  xcodebuild test -project Ownwave.xcodeproj -scheme "$1" -destination "$2" >"$log" 2>&1 \
    || fail "$1 failed, see $log"
  echo "verify: $1:$(grep -E 'Executed [0-9]+ tests' "$log" | tail -1)"
}

# build <destination> <log name>
build() {
  local log="$work/$2.log"
  xcodebuild build -project Ownwave.xcodeproj -scheme Ownwave -destination "$1" >"$log" 2>&1 \
    || fail "the $2 build failed, see $log"
  # The intents metadata step and the linker's toolchain search paths warn
  # about every build; those are not ours.
  if grep 'warning: ' "$log" | grep -v -e appintentsmetadataprocessor -e 'ld: warning: search path' \
    | sort -u | grep .; then
    fail "the $2 build has warnings (above), see $log"
  fi
  echo "verify: $2 build without warnings"
}

tests "Ownwave EngineTests" "platform=iOS Simulator,id=$iphone_simulator" engine-tests
tests "Ownwave Watch App" "platform=watchOS Simulator,id=$simulator" watch-tests
build "platform=iOS Simulator,id=$iphone_simulator" ios
build "platform=macOS,variant=Mac Catalyst" mac
rm -rf "$work"
echo "verify: passed"
