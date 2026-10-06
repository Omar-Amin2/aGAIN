#!/usr/bin/env bash
# The gate every phase must pass: static analysis, then the whole test suite.
# Extra arguments go to `flutter test`, e.g. `tool/check.sh test/screens`.
set -euo pipefail

cd "$(dirname "$0")/.."
flutter analyze
flutter test "$@"
