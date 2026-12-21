#!/usr/bin/env bash
# Tests for scripts/check-license-list.sh.
#
# Each test copies licenses/ and scripts/ into a fresh temporary root and runs
# the copied script there with bash, so the working tree is never modified. No
# network access.
#
# Usage: bash scripts/tests/check-license-list.test.sh [test-name...]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

passed=0
failed=0
ROOT=""
OUT=""
STATUS=0
LIST="licenses/allow-list.txt"
README="licenses/README.md"
HEADING="## Allow-list"

# Creates a fresh copy of the files the check reads in $ROOT.
setup() {
  ROOT="$(mktemp -d "$WORK/root.XXXXXX")"
  cp -R "$REPO_ROOT/licenses" "$ROOT/licenses"
  cp -R "$REPO_ROOT/scripts" "$ROOT/scripts"
}

# Runs the copied check from $ROOT with the given arguments; captures output and
# status.
run_check() {
  STATUS=0
  OUT="$(cd "$ROOT" && bash scripts/check-license-list.sh "$@" 2>&1)" || STATUS=$?
}

# Prints $1 as Markdown inline code. The backticks come from printf, so they are
# never literal in a quoted string.
code() {
  printf '\x60%s\x60' "$1"
}

# Deletes the table row for licence $2 from file $1 (relative to $ROOT).
delete_row() {
  local file="$ROOT/$1" row
  row="| $(code "$2") |"
  grep -qF -- "$row" "$file" || fail "no row for $2 in $1"
  grep -vF -- "$row" "$file" > "$file.tmp"
  mv "$file.tmp" "$file"
}

# Adds row $3 after the row for licence $2 in file $1 (relative to $ROOT).
add_row_after() {
  local file="$ROOT/$1" after
  after="| $(code "$2") |"
  grep -qF -- "$after" "$file" || fail "no row for $2 in $1"
  awk -v after="$after" -v row="$3" '{ print } index($0, after) { print row }' "$file" > "$file.tmp"
  mv "$file.tmp" "$file"
}

# Appends lines $@ to the list.
append_to_list() {
  printf '%s\n' "$@" >> "$ROOT/$LIST"
}

# Writes a deny.toml that matches the committed list, with extra lines $@ appended.
write_deny_toml() {
  {
    cat << 'EOF'
# Test fixture for the licence list check.
[graph]
all-features = true

[licenses]
version = 2
confidence-threshold = 0.93
allow = [
  "MIT",
  "Apache-2.0",
  "BSD-2-Clause",
  "BSD-3-Clause",
  "ISC",
  "Unicode-3.0",
  "0BSD",
  "BlueOak-1.0.0",
  "Zlib",
  "BSL-1.0", # the Boost licence
  "PostgreSQL",
  "MPL-2.0",
]

[[licenses.exceptions]]
name = "webpki-roots"
allow = ["CDLA-Permissive-2.0"]

[bans]
multiple-versions = "warn"
EOF
    local line
    for line in "$@"; do
      printf '%s\n' "$line"
    done
  } > "$ROOT/deny.toml"
}

# Prepends lines $@ to deny.toml, before its first table.
prepend_to_deny_toml() {
  local file="$ROOT/deny.toml"
  {
    printf '%s\n' "$@"
    cat "$file"
  } > "$file.tmp"
  mv "$file.tmp" "$file"
}

# Replaces the first line of deny.toml that contains $1 with $2.
replace_in_deny_toml() {
  local file="$ROOT/deny.toml"
  grep -qF -- "$1" "$file" || fail "'$1' not found in deny.toml"
  awk -v old="$1" -v new="$2" '!done && index($0, old) { print new; done = 1; next } { print }' \
    "$file" > "$file.tmp"
  mv "$file.tmp" "$file"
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

# --- The list ---------------------------------------------------------------

Given_CommittedList_When_Listing_Then_PrintsEveryLicenceWithItsCondition() {
  local expected
  expected="$(
    cat << 'EOF'
any MIT
any Apache-2.0
any BSD-2-Clause
any BSD-3-Clause
any ISC
any Unicode-3.0
any 0BSD
any BlueOak-1.0.0
any Zlib
any BSL-1.0
any PostgreSQL
unmodified MPL-2.0
data CC-BY-4.0 caniuse-lite
data CDLA-Permissive-2.0 webpki-roots
EOF
  )"
  run_check --list
  expect_status 0
  [[ "$OUT" == "$expected" ]] || fail "unexpected list"
}

Given_CommittedFiles_When_CheckingTheReadme_Then_Succeeds() {
  run_check --markdown "$README" "$HEADING"
  expect_status 0
  expect_output "ok: $LIST is valid"
  expect_output "ok: $README matches the list"
}

Given_ListFileOption_When_Listing_Then_ReadsThatFile() {
  printf 'any MIT\n' > "$ROOT/other.txt"
  run_check --list-file other.txt --list
  expect_status 0
  [[ "$OUT" == "any MIT" ]] || fail "expected only 'any MIT'"
}

Given_UnknownKind_When_Checking_Then_Fails() {
  append_to_list "sometimes GPL-3.0-only"
  run_check
  expect_status 1
  expect_output "unknown kind \"sometimes\""
}

Given_InvalidIdentifier_When_Checking_Then_Fails() {
  append_to_list "any GPL/LGPL"
  run_check
  expect_status 1
  expect_output "\"GPL/LGPL\" is not an SPDX licence identifier"
}

Given_UnknownSpdxIdentifier_When_Checking_Then_Fails() {
  append_to_list "any Made-Up-License-1.0"
  run_check
  expect_status 1
  expect_output "\"Made-Up-License-1.0\" is not an SPDX licence identifier"
}

Given_DeprecatedSpdxIdentifier_When_Checking_Then_Fails() {
  append_to_list "any GPL-2.0"
  run_check
  expect_status 1
  expect_output "\"GPL-2.0\" is a deprecated SPDX licence identifier"
}

Given_SpdxIdsOption_When_Checking_Then_ReadsThatFile() {
  printf 'MIT\n' > "$ROOT/ids.txt"
  printf 'any MIT\n' > "$ROOT/$LIST"
  run_check --spdx-ids ids.txt
  expect_status 0
  expect_output "ok: $LIST is valid"
}

Given_EmptySpdxIds_When_Checking_Then_RejectsEveryLicence() {
  : > "$ROOT/ids.txt"
  run_check --spdx-ids ids.txt
  expect_status 1
  expect_output "\"MIT\" is not an SPDX licence identifier"
}

Given_MissingSpdxIds_When_Checking_Then_FailsWithUsageError() {
  mv "$ROOT/licenses/spdx-ids.txt" "$ROOT/spdx-ids.moved"
  run_check
  expect_status 2
  expect_output "spdx-ids.txt not found"
}

Given_DuplicateLicence_When_Checking_Then_Fails() {
  append_to_list "any MIT"
  run_check
  expect_status 1
  expect_output "MIT is listed more than once"
}

Given_DataLicenceWithoutPackage_When_Checking_Then_Fails() {
  append_to_list "data CC0-1.0 # no package yet"
  run_check
  expect_status 1
  expect_output "CC0-1.0: a data licence names its packages"
}

Given_AnyLicenceWithPackage_When_Checking_Then_Fails() {
  append_to_list "any Unlicense some-package"
  run_check
  expect_status 1
  expect_output "Unlicense: any takes no packages"
}

Given_EmptyList_When_Checking_Then_Fails() {
  printf '# nothing here\n\n' > "$ROOT/$LIST"
  run_check
  expect_status 1
  expect_output "the list is empty"
}

# --- Markdown tables --------------------------------------------------------

Given_ReadmeMissingALicence_When_Checking_Then_Fails() {
  delete_row "$README" Zlib
  run_check --markdown "$README" "$HEADING"
  expect_status 1
  expect_output "$README disagrees with the list"
  expect_output "- any Zlib"
}

Given_ReadmeWithExtraLicence_When_Checking_Then_Fails() {
  add_row_after "$README" ISC "| $(code Unlicense) | Any dependency |"
  run_check --markdown "$README" "$HEADING"
  expect_status 1
  expect_output "+ any Unlicense"
}

Given_ReadmeWithAnotherDataPackage_When_Checking_Then_Fails() {
  delete_row "$README" CC-BY-4.0
  add_row_after "$README" MPL-2.0 \
    "| $(code CC-BY-4.0) | Data packages only: $(code caniuse-lite), $(code spdx-license-ids) |"
  run_check --markdown "$README" "$HEADING"
  expect_status 1
  expect_output "+ data CC-BY-4.0 caniuse-lite spdx-license-ids"
}

Given_ReadmeInAnotherOrder_When_Checking_Then_FailsAndSaysSo() {
  delete_row "$README" MIT
  add_row_after "$README" Apache-2.0 "| $(code MIT) | Any dependency |"
  run_check --markdown "$README" "$HEADING"
  expect_status 1
  expect_output "(same licences, different order)"
}

Given_RowWithUnknownCondition_When_Checking_Then_Fails() {
  add_row_after "$README" ISC "| $(code GPL-3.0-only) | Whenever it seems fine |"
  run_check --markdown "$README" "$HEADING"
  expect_status 1
  expect_output "$README: GPL-3.0-only: unknown condition"
}

Given_ConditionThatChangesTheMeaning_When_Checking_Then_Fails() {
  delete_row "$README" ISC
  add_row_after "$README" BSD-3-Clause "| $(code ISC) | Any dependency except GPL ones |"
  run_check --markdown "$README" "$HEADING"
  expect_status 1
  expect_output "$README: ISC: unknown condition"
}

Given_DataRowWithMoreThanPackages_When_Checking_Then_Fails() {
  delete_row "$README" CC-BY-4.0
  add_row_after "$README" MPL-2.0 "| $(code CC-BY-4.0) | Data packages only: $(code caniuse-lite) and any code |"
  run_check --markdown "$README" "$HEADING"
  expect_status 1
  expect_output "$README: CC-BY-4.0: a data row lists only its packages"
}

Given_DataRowWithoutPackages_When_Checking_Then_Fails() {
  delete_row "$README" CC-BY-4.0
  add_row_after "$README" MPL-2.0 "| $(code CC-BY-4.0) | Data packages only: none yet |"
  run_check --markdown "$README" "$HEADING"
  expect_status 1
  expect_output "$README: CC-BY-4.0: a data licence names its packages"
}

Given_TableWithoutSeparatorRow_When_Checking_Then_Fails() {
  grep -v '^|---|---|$' "$ROOT/$README" > "$ROOT/$README.tmp"
  mv "$ROOT/$README.tmp" "$ROOT/$README"
  run_check --markdown "$README" "$HEADING"
  expect_status 1
  expect_output "$README: the table has no separator row"
}

Given_RowWithAnExtraCell_When_Checking_Then_Fails() {
  delete_row "$README" ISC
  add_row_after "$README" BSD-3-Clause "| $(code ISC) | Any dependency | GPL too |"
  run_check --markdown "$README" "$HEADING"
  expect_status 1
  expect_output "$README: a row has two cells"
}

Given_AlignedSeparatorRow_When_Checking_Then_Succeeds() {
  sed 's/^|---|---|$/|:---|:---:|/' "$ROOT/$README" > "$ROOT/$README.tmp"
  mv "$ROOT/$README.tmp" "$ROOT/$README"
  run_check --markdown "$README" "$HEADING"
  expect_status 0
  expect_output "ok: $README matches the list"
}

Given_WrongHeading_When_Checking_Then_FailsWithoutATable() {
  run_check --markdown "$README" "## Licences"
  expect_status 1
  expect_output "no licence table in $README under \"## Licences\""
}

# --- cargo deny -------------------------------------------------------------

Given_MatchingDenyToml_When_Checking_Then_Succeeds() {
  write_deny_toml
  run_check --deny-toml deny.toml
  expect_status 0
  expect_output "ok: deny.toml matches the list"
}

Given_DenyTomlExceptionWithCrateKey_When_Checking_Then_Succeeds() {
  write_deny_toml
  replace_in_deny_toml 'name = "webpki-roots"' 'crate = "webpki-roots"'
  run_check --deny-toml deny.toml
  expect_status 0
  expect_output "ok: deny.toml matches the list"
}

Given_DenyTomlMissingAnAllowedLicence_When_Checking_Then_Fails() {
  write_deny_toml
  replace_in_deny_toml '"Zlib",' ''
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: [licenses] allow misses Zlib"
}

Given_DenyTomlMissingMpl_When_Checking_Then_Fails() {
  write_deny_toml
  replace_in_deny_toml '"MPL-2.0",' ''
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: [licenses] allow misses MPL-2.0"
}

Given_DenyTomlAllowingAnUnlistedLicence_When_Checking_Then_Fails() {
  write_deny_toml
  replace_in_deny_toml '"ISC",' '"ISC", "GPL-3.0-only",'
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: [licenses] allow has GPL-3.0-only, which isn't allowed for any dependency"
}

Given_DenyTomlAllowingADataLicenceForEveryCrate_When_Checking_Then_Fails() {
  write_deny_toml
  replace_in_deny_toml '"ISC",' '"ISC", "CDLA-Permissive-2.0",'
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: [licenses] allow has CDLA-Permissive-2.0, which isn't allowed for any dependency"
}

Given_DenyTomlExceptionForAnUnlistedCrate_When_Checking_Then_Fails() {
  write_deny_toml '' '[[licenses.exceptions]]' 'crate = "some-code-crate"' 'allow = ["CC-BY-4.0"]'
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: exception for some-code-crate allows CC-BY-4.0, which the list doesn't allow for it"
}

Given_DenyTomlWithInlineExceptions_When_Checking_Then_FailsAsUnsupported() {
  write_deny_toml
  replace_in_deny_toml 'confidence-threshold' 'exceptions = [{ crate = "webpki-roots", allow = ["CDLA-Permissive-2.0"] }]'
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: write exceptions as [[licenses.exceptions]] tables"
}

Given_DenyTomlWithoutLicensesAllow_When_Checking_Then_Fails() {
  printf '[bans]\nmultiple-versions = "warn"\n' > "$ROOT/deny.toml"
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: no [licenses] allow list"
}

Given_DenyTomlAllowingOsiLicences_When_Checking_Then_Fails() {
  write_deny_toml
  replace_in_deny_toml 'confidence-threshold' 'allow-osi-fsf-free = "osi"'
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: [licenses] key allow-osi-fsf-free isn't supported"
}

Given_DenyTomlWithDottedExceptionsAtTheRoot_When_Checking_Then_Fails() {
  write_deny_toml
  prepend_to_deny_toml 'licenses.exceptions = [{ crate = "some-code-crate", allow = ["CC-BY-4.0"] }]'
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: write exceptions as [[licenses.exceptions]] tables"
}

Given_DenyTomlWithDottedAllowAtTheRoot_When_Checking_Then_ChecksIt() {
  printf 'licenses.allow = ["MIT"]\n' > "$ROOT/deny.toml"
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: [licenses] allow misses Apache-2.0"
}

Given_DenyTomlWithEmptyAllow_When_Checking_Then_Fails() {
  printf '[licenses]\nallow = []\n' > "$ROOT/deny.toml"
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: [licenses] allow misses MIT"
}

Given_DenyTomlWithLiteralStrings_When_Checking_Then_Succeeds() {
  write_deny_toml
  sed "s/\"/'/g" "$ROOT/deny.toml" > "$ROOT/deny.toml.tmp"
  mv "$ROOT/deny.toml.tmp" "$ROOT/deny.toml"
  run_check --deny-toml deny.toml
  expect_status 0
  expect_output "ok: deny.toml matches the list"
}

Given_DenyTomlWithLiteralStringException_When_Checking_Then_ChecksIt() {
  write_deny_toml '' '[[licenses.exceptions]]' "crate = 'some-code-crate'" "allow = ['CC-BY-4.0']"
  run_check --deny-toml deny.toml
  expect_status 1
  expect_output "deny.toml: exception for some-code-crate allows CC-BY-4.0"
}

Given_DenyTomlWithPrivateAndClarify_When_Checking_Then_Succeeds() {
  write_deny_toml '' '[licenses.private]' 'ignore = true' '' '[[licenses.clarify]]' \
    'crate = "ring"' 'expression = "MIT AND ISC AND OpenSSL"' \
    'license-files = [{ path = "LICENSE", hash = 0xbd0eed23 }]'
  run_check --deny-toml deny.toml
  expect_status 0
  expect_output "ok: deny.toml matches the list"
}

# --- Usage ------------------------------------------------------------------

Given_MissingCopy_When_Checking_Then_FailsWithUsageError() {
  run_check --deny-toml deny.toml
  expect_status 2
  expect_output "deny.toml not found"
}

Given_ListWithCopies_When_Running_Then_FailsWithUsageError() {
  run_check --list --markdown "$README" "$HEADING"
  expect_status 2
  expect_output "--list doesn't take copies to check"
}

Given_MarkdownWithoutHeading_When_Running_Then_PrintsUsage() {
  run_check --markdown "$README"
  expect_status 2
  expect_output "Usage:"
}

Given_HelpOption_When_Running_Then_PrintsUsage() {
  run_check --help
  expect_status 0
  expect_output "Usage:"
}

Given_UnknownOption_When_Running_Then_PrintsUsage() {
  run_check --bogus
  expect_status 2
  expect_output "Usage:"
}

tests=(
  Given_CommittedList_When_Listing_Then_PrintsEveryLicenceWithItsCondition
  Given_CommittedFiles_When_CheckingTheReadme_Then_Succeeds
  Given_ListFileOption_When_Listing_Then_ReadsThatFile
  Given_UnknownKind_When_Checking_Then_Fails
  Given_InvalidIdentifier_When_Checking_Then_Fails
  Given_UnknownSpdxIdentifier_When_Checking_Then_Fails
  Given_DeprecatedSpdxIdentifier_When_Checking_Then_Fails
  Given_SpdxIdsOption_When_Checking_Then_ReadsThatFile
  Given_EmptySpdxIds_When_Checking_Then_RejectsEveryLicence
  Given_MissingSpdxIds_When_Checking_Then_FailsWithUsageError
  Given_DuplicateLicence_When_Checking_Then_Fails
  Given_DataLicenceWithoutPackage_When_Checking_Then_Fails
  Given_AnyLicenceWithPackage_When_Checking_Then_Fails
  Given_EmptyList_When_Checking_Then_Fails
  Given_ReadmeMissingALicence_When_Checking_Then_Fails
  Given_ReadmeWithExtraLicence_When_Checking_Then_Fails
  Given_ReadmeWithAnotherDataPackage_When_Checking_Then_Fails
  Given_ReadmeInAnotherOrder_When_Checking_Then_FailsAndSaysSo
  Given_RowWithUnknownCondition_When_Checking_Then_Fails
  Given_ConditionThatChangesTheMeaning_When_Checking_Then_Fails
  Given_DataRowWithMoreThanPackages_When_Checking_Then_Fails
  Given_DataRowWithoutPackages_When_Checking_Then_Fails
  Given_TableWithoutSeparatorRow_When_Checking_Then_Fails
  Given_RowWithAnExtraCell_When_Checking_Then_Fails
  Given_AlignedSeparatorRow_When_Checking_Then_Succeeds
  Given_WrongHeading_When_Checking_Then_FailsWithoutATable
  Given_MatchingDenyToml_When_Checking_Then_Succeeds
  Given_DenyTomlExceptionWithCrateKey_When_Checking_Then_Succeeds
  Given_DenyTomlMissingAnAllowedLicence_When_Checking_Then_Fails
  Given_DenyTomlMissingMpl_When_Checking_Then_Fails
  Given_DenyTomlAllowingAnUnlistedLicence_When_Checking_Then_Fails
  Given_DenyTomlAllowingADataLicenceForEveryCrate_When_Checking_Then_Fails
  Given_DenyTomlExceptionForAnUnlistedCrate_When_Checking_Then_Fails
  Given_DenyTomlWithInlineExceptions_When_Checking_Then_FailsAsUnsupported
  Given_DenyTomlWithoutLicensesAllow_When_Checking_Then_Fails
  Given_DenyTomlAllowingOsiLicences_When_Checking_Then_Fails
  Given_DenyTomlWithDottedExceptionsAtTheRoot_When_Checking_Then_Fails
  Given_DenyTomlWithDottedAllowAtTheRoot_When_Checking_Then_ChecksIt
  Given_DenyTomlWithEmptyAllow_When_Checking_Then_Fails
  Given_DenyTomlWithLiteralStrings_When_Checking_Then_Succeeds
  Given_DenyTomlWithLiteralStringException_When_Checking_Then_ChecksIt
  Given_DenyTomlWithPrivateAndClarify_When_Checking_Then_Succeeds
  Given_MissingCopy_When_Checking_Then_FailsWithUsageError
  Given_ListWithCopies_When_Running_Then_FailsWithUsageError
  Given_MarkdownWithoutHeading_When_Running_Then_PrintsUsage
  Given_HelpOption_When_Running_Then_PrintsUsage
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
