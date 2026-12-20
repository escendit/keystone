#!/usr/bin/env bash
# Tests for scripts/sync-spdx-ids.sh.
#
# Each test copies licenses/ and scripts/ into a fresh temporary root and runs
# the copied script there with bash and --from-file, so no test needs the
# network and the working tree is never modified.
#
# Usage: bash scripts/tests/sync-spdx-ids.test.sh [test-name...]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT

passed=0
failed=0
ROOT=""
OUT=""
STATUS=0
LOCK="licenses/spdx.lock.json"
IDS="licenses/spdx-ids.txt"

# Creates a fresh copy of the files the sync reads in $ROOT, and a small
# licenses.json fixture for the pinned version.
setup() {
  ROOT="$(mktemp -d "$WORK/root.XXXXXX")"
  cp -R "$REPO_ROOT/licenses" "$ROOT/licenses"
  cp -R "$REPO_ROOT/scripts" "$ROOT/scripts"
  write_fixture "3.29.0"
}

# Writes $ROOT/licenses.json with licence list version $1 and three licences.
write_fixture() {
  cat > "$ROOT/licenses.json" << EOF
{
  "licenseListVersion": "$1",
  "licenses": [
    { "licenseId": "MIT", "isDeprecatedLicenseId": false },
    { "licenseId": "GPL-2.0", "isDeprecatedLicenseId": true },
    { "licenseId": "Apache-2.0", "isDeprecatedLicenseId": false }
  ]
}
EOF
}

# Runs the copied sync from $ROOT with the given arguments; captures output and
# status.
run_sync() {
  STATUS=0
  OUT="$(cd "$ROOT" && bash scripts/sync-spdx-ids.sh "$@" 2>&1)" || STATUS=$?
}

fail() {
  echo "    $1"
  echo "    exit status: $STATUS"
  printf '    output: %s\n' "${OUT//$'\n'/$'\n            '}"
  return 1
}

expect_status() {
  [[ "$STATUS" -eq "$1" ]] || fail "expected exit status $1"
}

expect_output() {
  grep -qF -- "$1" <<< "$OUT" || fail "expected output to contain: $1"
}

run_test() {
  local name="$1" rc=0
  # Not inside an `if`: errexit is ignored in conditions, and the first failed
  # assertion must stop the test.
  set +e
  (
    set -e
    setup
    "$name"
  )
  rc=$?
  set -e
  if [[ "$rc" -eq 0 ]]; then
    echo "PASS $name"
    passed=$((passed + 1))
  else
    echo "FAIL $name"
    failed=$((failed + 1))
  fi
}

Given_Fixture_When_Syncing_Then_WritesSortedIdentifiersWithDeprecatedMarked() {
  run_sync --from-file licenses.json
  expect_status 0
  local ids
  ids="$(grep -v '^#' "$ROOT/$IDS")"
  [[ "$ids" == $'Apache-2.0\nGPL-2.0 deprecated\nMIT' ]] || fail "unexpected identifiers: $ids"
}

Given_Fixture_When_Syncing_Then_NamesTheSourceInTheHeader() {
  run_sync --from-file licenses.json
  expect_status 0
  grep -qF "# Source: spdx/license-list-data v3.29.0 (31ba1a50e5397e00a304dbadc76531740e89ee48), json/licenses.json" \
    "$ROOT/$IDS" || fail "header doesn't name the pinned source"
}

Given_SyncedFile_When_Checking_Then_Succeeds() {
  run_sync --from-file licenses.json
  run_sync --check --from-file licenses.json
  expect_status 0
  expect_output "ok: $IDS matches spdx/license-list-data v3.29.0"
}

Given_EditedFile_When_Checking_Then_Fails() {
  run_sync --from-file licenses.json
  printf 'Made-Up-1.0\n' >> "$ROOT/$IDS"
  run_sync --check --from-file licenses.json
  expect_status 1
  expect_output "$IDS differs from spdx/license-list-data v3.29.0"
  expect_output "+Made-Up-1.0"
}

Given_CheckWithoutAFile_When_Checking_Then_FailsAndDoesNotWrite() {
  rm -f "${ROOT:?}/${IDS:?}"
  run_sync --check --from-file licenses.json
  expect_status 1
  [[ ! -e "$ROOT/$IDS" ]] || fail "--check wrote $IDS"
}

Given_OtherListVersion_When_Syncing_Then_Fails() {
  write_fixture "3.28.0"
  run_sync --from-file licenses.json
  expect_status 1
  expect_output "licenses.json is version 3.28.0, but the pin is v3.29.0"
}

Given_NoLicences_When_Syncing_Then_Fails() {
  printf '{ "licenseListVersion": "3.29.0", "licenses": [] }\n' > "$ROOT/licenses.json"
  run_sync --from-file licenses.json
  expect_status 1
  expect_output "licenses.json lists no licences"
}

Given_ShaThatIsNotAFullCommit_When_Syncing_Then_Fails() {
  sed 's/"sha": "[0-9a-f]*"/"sha": "31ba1a5"/' "$ROOT/$LOCK" > "$ROOT/$LOCK.tmp"
  mv "$ROOT/$LOCK.tmp" "$ROOT/$LOCK"
  run_sync --from-file licenses.json
  expect_status 2
  expect_output "$LOCK: sha must be a full 40-character commit SHA"
}

Given_CommittedFiles_When_Reading_Then_HeaderMatchesThePin() {
  local tag sha
  tag="$(sed -n 's/.*"tag": "\([^"]*\)".*/\1/p' "$REPO_ROOT/$LOCK")"
  sha="$(sed -n 's/.*"sha": "\([^"]*\)".*/\1/p' "$REPO_ROOT/$LOCK")"
  grep -qF "# Source: spdx/license-list-data $tag ($sha), json/licenses.json" "$REPO_ROOT/$IDS" \
    || fail "the committed $IDS wasn't generated from the pin in $LOCK"
}

Given_UnknownOption_When_Running_Then_PrintsUsage() {
  run_sync --bogus
  expect_status 2
  expect_output "Usage:"
}

tests=(
  Given_Fixture_When_Syncing_Then_WritesSortedIdentifiersWithDeprecatedMarked
  Given_Fixture_When_Syncing_Then_NamesTheSourceInTheHeader
  Given_SyncedFile_When_Checking_Then_Succeeds
  Given_EditedFile_When_Checking_Then_Fails
  Given_CheckWithoutAFile_When_Checking_Then_FailsAndDoesNotWrite
  Given_OtherListVersion_When_Syncing_Then_Fails
  Given_NoLicences_When_Syncing_Then_Fails
  Given_ShaThatIsNotAFullCommit_When_Syncing_Then_Fails
  Given_CommittedFiles_When_Reading_Then_HeaderMatchesThePin
  Given_UnknownOption_When_Running_Then_PrintsUsage
)

if [[ $# -gt 0 ]]; then
  tests=("$@")
fi

for t in "${tests[@]}"; do
  run_test "$t"
done

echo
echo "$passed passed, $failed failed"
[[ "$failed" -eq 0 ]]
