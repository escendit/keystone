#!/usr/bin/env bash
# Prints the licence allow-list, and checks copies of it.
#
# licenses/allow-list.txt is the only definition of the list for every Escendit
# repository (see licenses/README.md). Licence checkers that can read it when
# they run take it from `--list`. Configuration that keeps its own copy is
# checked against it:
#   --markdown <file> <heading>   a "| Licence | Allowed for |" table under a heading
#   --deny-toml <file>            the [licenses] settings of a cargo deny config
#
# Requires: bash, awk, sort, comm, sed.
set -euo pipefail
export LC_ALL=C

usage() {
  cat << 'EOF'
Usage: scripts/check-license-list.sh [--list-file <file>] [--list]
       scripts/check-license-list.sh [--list-file <file>]
         [--markdown <file> <heading>]... [--deny-toml <file>]...

Without --list, checks that the list is valid and that every copy given
agrees with it.

Options:
  --list-file <file>          The list to use. Default: licenses/allow-list.txt
                              next to this script's directory.
  --list                      Print the list, one licence per line, and exit:
                                any <licence>                allowed for any dependency
                                unmodified <licence>         allowed for unmodified dependencies
                                data <licence> <package>...  allowed for the named data packages
  --markdown <file> <heading> Check the "| Licence | Allowed for |" table under the
                              line <heading> (for example "## Allow-list") in <file>.
                              The table ends at the next heading.
  --deny-toml <file>          Check the [licenses] settings of a cargo deny config:
                              allow holds exactly the any and unmodified licences,
                              and each [[licenses.exceptions]] only allows a data
                              licence for a package the list names for it.
  -h, --help                  Show this help.

Exit status: 0 the list is valid and every copy agrees, 1 the list is invalid
or a copy disagrees, 2 usage error or a missing file.
EOF
}

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
list_file="$ROOT/licenses/allow-list.txt"
list_name="licenses/allow-list.txt"
list_only=false
markdown_files=()
markdown_headings=()
deny_files=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --list) list_only=true ;;
    --list-file)
      [[ $# -ge 2 ]] || {
        usage >&2
        exit 2
      }
      list_file="$2"
      list_name="$2"
      shift
      ;;
    --markdown)
      [[ $# -ge 3 ]] || {
        usage >&2
        exit 2
      }
      markdown_files+=("$2")
      markdown_headings+=("$3")
      shift 2
      ;;
    --deny-toml)
      [[ $# -ge 2 ]] || {
        usage >&2
        exit 2
      }
      deny_files+=("$2")
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if [[ "$list_only" == true && (${#markdown_files[@]} -gt 0 || ${#deny_files[@]} -gt 0) ]]; then
  echo "error: --list doesn't take copies to check" >&2
  exit 2
fi

for file in "$list_file" ${markdown_files[@]+"${markdown_files[@]}"} ${deny_files[@]+"${deny_files[@]}"}; do
  if [[ ! -f "$file" ]]; then
    echo "error: $file not found" >&2
    exit 2
  fi
done

# Prints list file $1 (shown as $2 in errors) as normalised lines, without comments and blank lines.
# Exits 1 with a message when a line is invalid.
read_list() {
  awk -v name="$2" '
    function fail(msg) { print name ":" NR ": " msg > "/dev/stderr"; failed = 1; exit 1 }
    {
      sub(/#.*/, "")
      gsub(/^[ \t]+|[ \t]+$/, "")
    }
    $0 == "" { next }
    {
      kind = $1
      licence = $2
      if (kind != "any" && kind != "unmodified" && kind != "data")
        fail("unknown kind \"" kind "\", expected any, unmodified, or data")
      if (licence !~ /^[A-Za-z0-9][A-Za-z0-9.+-]*$/)
        fail("\"" licence "\" is not an SPDX licence identifier")
      if (kind != "data" && NF != 2) fail(licence ": " kind " takes no packages")
      if (kind == "data" && NF < 3) fail(licence ": a data licence names its packages")
      if (licence in seen) fail(licence " is listed more than once")
      seen[licence] = 1
      line = kind " " licence
      for (i = 3; i <= NF; i++) line = line " " $i
      print line
      count++
    }
    END {
      if (failed) exit 1
      if (!count) { print name ": the list is empty" > "/dev/stderr"; exit 1 }
    }
  ' "$1"
}

# Prints the licence table under heading $2 in file $1 (shown as $3 in errors)
# as normalised lines: "any <licence>", "unmodified <licence>", or
# "data <licence> <package>...". The section ends at the next heading. Exits 1
# with a message when the table is missing or a row is invalid.
read_table() {
  local file="$1" section="$2" name="$3"
  awk -v section="$section" -v name="$name" '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    function starts(s, prefix) { return index(s, prefix) == 1 }
    function fail(msg) { print name ": " msg > "/dev/stderr"; failed = 1; exit 1 }
    $0 == section { in_section = 1; next }
    in_section && /^#/ { in_section = 0 }
    !in_section { next }
    { line = trim($0) }
    !in_table && line == "| Licence | Allowed for |" { in_table = 1; found = 1; separator = 1; next }
    in_table && separator {
      separator = 0
      if (line ~ /^\|[ \t]*:?-+:?[ \t]*\|[ \t]*:?-+:?[ \t]*\|$/) next
      fail("the table has no separator row")
    }
    in_table && line !~ /^\|/ { in_table = 0; next }
    !in_table { next }
    {
      n = split(line, cells, "|")
      if (n != 4 || cells[1] != "" || cells[4] != "") fail("a row has two cells: " line)
      licence = trim(cells[2])
      condition = trim(cells[3])
      if (licence !~ /^`[^`]+`$/) fail("malformed licence cell: " licence)
      licence = substr(licence, 2, length(licence) - 2)
      if (licence in seen) fail(licence " is listed more than once")
      seen[licence] = 1
      # A condition is its kind, optionally followed by an explanation after
      # ". " (or ": " for unmodified). Anything else could change its meaning.
      if (condition == "Any dependency" || starts(condition, "Any dependency. ")) {
        print "any " licence
      } else if (condition == "Unmodified dependencies only" \
        || starts(condition, "Unmodified dependencies only: ") \
        || starts(condition, "Unmodified dependencies only. ")) {
        print "unmodified " licence
      } else if (starts(condition, "Data packages only:")) {
        rest = trim(substr(condition, length("Data packages only:") + 1))
        if (index(rest, "`") == 0) fail(licence ": a data licence names its packages")
        if (rest !~ /^`[^`]+`([ \t]*,[ \t]*`[^`]+`)*$/) fail(licence ": a data row lists only its packages")
        packages = ""
        while (match(rest, /`[^`]+`/)) {
          packages = packages " " substr(rest, RSTART + 1, RLENGTH - 2)
          rest = substr(rest, RSTART + RLENGTH)
        }
        print "data " licence packages
      } else {
        fail(licence ": unknown condition \"" condition "\"")
      }
    }
    END {
      if (failed) exit 1
      if (!found) { print "no licence table in " name " under \"" section "\"" > "/dev/stderr"; exit 1 }
    }
  ' "$file"
}

# Prints the licence settings of deny.toml $1 as lines:
#   has-allow                            when [licenses] allow is set, even to []
#   allow <licence>                      from [licenses] allow
#   exception <crate> <licence>          from each [[licenses.exceptions]]
#   error <message>                      for a key or shape this check can't vouch for
# Comments are dropped. Arrays may span several lines. Strings may be basic
# ("...") or literal ('...'). Dotted keys are resolved against their table, so
# `licenses.allow` at the root counts as [licenses] allow.
read_deny_toml() {
  awk -v q="'" '
    BEGIN { string = "\"[^\"]*\"|" q "[^" q "]*" q }
    function strings(s, out) {
      out = ""
      while (match(s, string)) {
        out = out " " substr(s, RSTART + 1, RLENGTH - 2)
        s = substr(s, RSTART + RLENGTH)
      }
      return out
    }
    function finish_exception(  n, ids, i) {
      if (!in_exception) return
      if (crate == "") { print "error an exception has no crate"; in_exception = 0; return }
      n = split(exception_allow, ids, " ")
      if (n == 0) print "error the exception for " crate " allows no licence"
      for (i = 1; i <= n; i++) print "exception " crate " " ids[i]
      in_exception = 0
    }
    # Keys under [licenses] that can only narrow what cargo deny allows, or
    # that only affect crates we publish ourselves. Any other key, such as
    # allow-osi-fsf-free, copyleft, or default, could allow licences outside
    # the list, so the check refuses to vouch for it.
    function safe_licenses_key(k) {
      return k == "licenses.version" || k == "licenses.confidence-threshold" \
        || k == "licenses.unused-allowed-license" \
        || index(k, "licenses.private.") == 1 || index(k, "licenses.clarify.") == 1
    }
    function store(k, v,  n, ids, i) {
      if (in_exception && (k == "licenses.exceptions.crate" || k == "licenses.exceptions.name")) {
        crate = strings(v)
        gsub(/^ /, "", crate)
      } else if (in_exception && k == "licenses.exceptions.allow") {
        exception_allow = strings(v)
      } else if (in_exception) {
        # Other exception fields, such as version, do not widen it.
      } else if (k == "licenses.allow") {
        have_allow = 1
        print "has-allow"
        n = split(strings(v), ids, " ")
        for (i = 1; i <= n; i++) print "allow " ids[i]
      } else if (k == "licenses.exceptions") {
        print "error inline exceptions"
      } else if (index(k, "licenses.") == 1 && !safe_licenses_key(k)) {
        print "error [licenses] key " substr(k, length("licenses.") + 1) " isn" q "t supported: it could allow licences outside the list"
      }
    }
    {
      sub(/#.*/, "")
      line = $0
      gsub(/^[ \t]+|[ \t]+$/, "", line)
    }
    line == "" { next }
    collecting {
      buffer = buffer " " line
      if (index(line, "]")) { collecting = 0; store(full, buffer) }
      next
    }
    line ~ /^\[/ {
      finish_exception()
      header = line
      gsub(/[\[\] \t"]/, "", header)
      gsub(q, "", header)
      section = header
      if (line ~ /^\[\[/ && section == "licenses.exceptions") {
        in_exception = 1; crate = ""; exception_allow = ""
      }
      next
    }
    {
      eq = index(line, "=")
      if (eq == 0) next
      key = substr(line, 1, eq - 1)
      gsub(/[ \t"]/, "", key)
      gsub(q, "", key)
      full = section == "" ? key : section "." key
      value = substr(line, eq + 1)
      if (index(value, "[") && !index(value, "]")) {
        collecting = 1
        buffer = value
        next
      }
      store(full, value)
    }
    END {
      finish_exception()
      if (!have_allow) print "error no allow"
    }
  ' "$1"
}

problems=0
problem() {
  echo "error: $1" >&2
  problems=$((problems + 1))
}

list="$(read_list "$list_file" "$list_name")" || exit 1

if [[ "$list_only" == true ]]; then
  printf '%s\n' "$list"
  exit 0
fi

echo "ok: $list_name is valid"

# --- Markdown tables ---------------------------------------------------------

for i in "${!markdown_files[@]}"; do
  file="${markdown_files[$i]}"
  heading="${markdown_headings[$i]}"
  if table="$(read_table "$file" "$heading" "$file")"; then
    if [[ "$table" == "$list" ]]; then
      echo "ok: $file matches the list"
    else
      problem "$file disagrees with the list (- only in the list, + only in the copy):"
      {
        comm -23 <(sort <<< "$list") <(sort <<< "$table") | sed 's/^/  - /'
        comm -13 <(sort <<< "$list") <(sort <<< "$table") | sed 's/^/  + /'
        if [[ "$(sort <<< "$list")" == "$(sort <<< "$table")" ]]; then
          echo "  (same licences, different order)"
        fi
      } >&2
    fi
  else
    problems=$((problems + 1))
  fi
done

# --- cargo deny --------------------------------------------------------------

# Licences cargo deny allows for every crate, and "<package> <licence>" pairs
# it may allow for named crates only.
expected_allow="$(awk '$1 == "any" || $1 == "unmodified" { print $2 }' <<< "$list" | sort)"
data_pairs="$(awk '$1 == "data" { for (i = 3; i <= NF; i++) print $i " " $2 }' <<< "$list" | sort)"

for deny in ${deny_files[@]+"${deny_files[@]}"}; do
  deny_problems=0
  deny_problem() {
    problem "$deny: $1"
    deny_problems=$((deny_problems + 1))
  }

  settings="$(read_deny_toml "$deny")"
  actual_allow="$(awk '$1 == "allow" { print $2 }' <<< "$settings" | sort -u)"

  while IFS= read -r message; do
    case "$message" in
      "") ;;
      "no allow") deny_problem "no [licenses] allow list" ;;
      "inline exceptions") deny_problem "write exceptions as [[licenses.exceptions]] tables, one per crate" ;;
      *) deny_problem "$message" ;;
    esac
  done < <(sed -n 's/^error //p' <<< "$settings")

  if grep -qx 'has-allow' <<< "$settings"; then
    while IFS= read -r licence; do
      [[ -n "$licence" ]] && deny_problem "[licenses] allow misses $licence"
    done < <(comm -23 <(printf '%s\n' "$expected_allow") <(printf '%s\n' "$actual_allow"))
    while IFS= read -r licence; do
      [[ -n "$licence" ]] && deny_problem "[licenses] allow has $licence, which isn't allowed for any dependency"
    done < <(comm -13 <(printf '%s\n' "$expected_allow") <(printf '%s\n' "$actual_allow"))
  fi

  while read -r _ crate licence; do
    [[ -n "${crate-}" ]] || continue
    # An exception may repeat a licence that every crate gets anyway.
    grep -qxF -- "$licence" <<< "$expected_allow" && continue
    grep -qxF -- "$crate $licence" <<< "$data_pairs" && continue
    deny_problem "exception for $crate allows $licence, which the list doesn't allow for it"
  done < <(grep '^exception ' <<< "$settings" || true)

  if [[ "$deny_problems" -eq 0 ]]; then
    echo "ok: $deny matches the list"
  fi
done

if [[ "$problems" -gt 0 ]]; then
  echo "$problems problem(s). Update the copies to match $list_name, or change the list" >&2
  echo "in keystone first (see licenses/README.md)." >&2
  exit 1
fi
