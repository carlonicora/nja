#!/usr/bin/env bash
# nja-lint — deterministic architecture checker for nestjs-neo4jsonapi + nextjs-jsonapi.
#
# Scans TypeScript/TSX files for the greppable anti-patterns catalogued in
# skills/nja-architecture/references/anti-patterns.md. This is the mechanical
# half of architecture enforcement — it catches what regex can catch with high
# confidence, so the skill/audit can focus on judgment calls.
#
# Usage:
#   nja-lint.sh [file ...]   # check the given files
#   nja-lint.sh              # check files reported by `git status --porcelain`
#
# Exit code:
#   2  at least one BLOCKING violation   (used by the SubagentStop gate to block)
#   0  no blocking violations (warnings allowed)
#
# Escape hatches:
#   • per line: a comment containing `nja-lint-ignore` on a line skips that line.
#   • per file: `// nja-lint-ignore-file: <name>` within the first 5 lines skips
#     the rules of a DOCUMENTED exception. Exceptions are documented in the
#     nja-architecture skill references with a marker line:
#       <!-- nja-lint-exception: "<name>" files=<glob> rules=<rule-id>,<rule-id> -->
#     The name must match a marker and the file's basename must match its glob;
#     otherwise the header itself is a BLOCKING `undocumented-file-exception`.
#     NJA_LINT_EXCEPTIONS_DIR overrides the directory scanned for markers.
#
# Bash 3.2 compatible (macOS /bin/bash): no associative arrays, no mapfile.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXCEPTIONS_DIR="${NJA_LINT_EXCEPTIONS_DIR:-$SCRIPT_DIR/../skills/nja-architecture/references}"

BLOCKING=0
WARNINGS=0

# ── collect files ────────────────────────────────────────────────────────────
files=()
if [ "$#" -gt 0 ]; then
  files=("$@")
elif git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    path="${line:3}"                              # strip the XY status prefix
    case "$path" in *" -> "*) path="${path##* -> }";; esac   # rename → new path
    files+=("$path")
  done < <(git status --porcelain | grep -vE '^ ?D ')        # ignore deletions
fi

# ── documented file-level exceptions ─────────────────────────────────────────
# One "name<TAB>glob<TAB>rules" row per marker found under EXCEPTIONS_DIR.
EXCEPTIONS=""
if [ -d "$EXCEPTIONS_DIR" ]; then
  EXCEPTIONS=$(grep -rhoE --include='*.md' \
      '<!--[[:space:]]*nja-lint-exception:[[:space:]]*"[^"]+"[[:space:]]+files=[^[:space:]]+[[:space:]]+rules=[A-Za-z0-9_,-]+[[:space:]]*-->' \
      "$EXCEPTIONS_DIR" 2>/dev/null |
    sed -E 's/^<!--[[:space:]]*nja-lint-exception:[[:space:]]*"([^"]+)"[[:space:]]+files=([^[:space:]]+)[[:space:]]+rules=([A-Za-z0-9_,-]+)[[:space:]]*-->$/\1	\2	\3/')
fi

# Rules skipped for the file being checked, as ",rule,rule," ("" = none).
SKIP_RULES=""

# resolve_file_exception <file>: set SKIP_RULES from a documented header, or
# report the header as BLOCKING when it names no documented exception.
resolve_file_exception() {
  local f="$1" hdr hln name base row ename eglob erules matched_name=""
  SKIP_RULES=""
  hdr=$(head -n 5 "$f" 2>/dev/null | grep -nE 'nja-lint-ignore-file:' | head -1)
  [ -n "$hdr" ] || return 0
  hln="${hdr%%:*}"
  name=$(printf '%s' "${hdr#*:}" | sed -E 's/.*nja-lint-ignore-file:[[:space:]]*//; s/[[:space:]]+$//; s/\.$//; s/[[:space:]]+$//')
  base=$(basename "$f")
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    ename="${row%%	*}"; row="${row#*	}"
    eglob="${row%%	*}"; erules="${row#*	}"
    [ "$ename" = "$name" ] || continue
    matched_name=1
    # shellcheck disable=SC2254
    case "$base" in
      $eglob) SKIP_RULES=",${erules},"; return 0 ;;
    esac
  done <<EOF_EXC
$EXCEPTIONS
EOF_EXC
  if [ -n "$matched_name" ]; then
    report "$f" "$hln" BLOCKING undocumented-file-exception \
      "File-level skip \"$name\" is documented for other files only (glob does not match $base); file-level skips must be documented in the nja-architecture skill" "references/backend/03-repositories.md"
  else
    report "$f" "$hln" BLOCKING undocumented-file-exception \
      "File-level skip \"$name\" is not documented; file-level skips must be documented in the nja-architecture skill" "references/backend/03-repositories.md"
  fi
}

# ── reporting ────────────────────────────────────────────────────────────────
report() { # file line severity rule message doc
  case "$SKIP_RULES" in *",$4,"*) return 0 ;; esac
  printf '%s:%s [%s] %s — %s\n        → %s\n' "$1" "$2" "$3" "$4" "$5" "$6"
  if [ "$3" = "BLOCKING" ]; then BLOCKING=$((BLOCKING + 1)); else WARNINGS=$((WARNINGS + 1)); fi
}

# grep helper: "line:content" for matches, minus suppressed lines
scan() { grep -nE "$1" "$2" 2>/dev/null | grep -v 'nja-lint-ignore'; }

flag() { # file pattern severity rule message doc
  local f="$1" pat="$2" sev="$3" rule="$4" msg="$5" doc="$6" ln
  while IFS=: read -r ln _; do
    [ -n "$ln" ] && report "$f" "$ln" "$sev" "$rule" "$msg" "$doc"
  done < <(scan "$pat" "$f")
}

# ── per-file checks ──────────────────────────────────────────────────────────
check_file() {
  local f="$1"
  [ -f "$f" ] || return 0
  case "$f" in
    *.ts | *.tsx) ;;
    *) return 0 ;;
  esac
  case "$f" in
    *node_modules/* | */dist/* | */.next/* | *.test.ts | *.test.tsx | *.spec.ts | *.spec.tsx) return 0 ;;
  esac

  resolve_file_exception "$f"

  # ── BLOCKING: patterns that are never correct in feature code ──────────────

  case "$f" in
  *apps/web/*)
    # Only flag fetch() to the app's OWN API (literal absolute path). External
    # fetches (S3 presigned uploads) and local functions named fetch() are fine.
    while IFS=: read -r ln _; do
      [ -n "$ln" ] && report "$f" "$ln" BLOCKING fetch-in-frontend \
        "Use callApi(), never fetch() the app's own API" "references/frontend/03-services.md"
    done < <(grep -nE "fetch\\([[:space:]]*['\"\`]/" "$f" 2>/dev/null | grep -v 'nja-lint-ignore')
    flag "$f" '\basChild\b' BLOCKING radix-aschild \
      "Base UI: use the render prop, never asChild" "references/frontend/04-components.md"
    ;;
  esac

  case "$f" in
  *apps/api/src/features/*)
    # Any `.records` access on a query result (result.records[0], (r.records as any[]).map(),
    # [...a.records, ...b.records]). Comment lines are ignored.
    while IFS=: read -r ln _; do
      [ -n "$ln" ] && report "$f" "$ln" BLOCKING raw-neo4j-records \
        "Raw Neo4j records — use readOne()/readMany() to return typed models, never .records" "references/backend/03-repositories.md"
    done < <(grep -nE '\.records([^A-Za-z0-9_$]|$)' "$f" 2>/dev/null | grep -v 'nja-lint-ignore' \
               | grep -vE '^[0-9]+:[[:space:]]*(//|/\*|\*)')
    flag "$f" '\bSKIP\b[[:space:]]+(\$|\{|[0-9])' BLOCKING manual-pagination \
      "Use the {CURSOR} placeholder, never manual SKIP/LIMIT" "references/backend/03-repositories.md"
    flag "$f" '\.neo4j\.(read|write|run|readScalars|writeScalars)\(' WARN raw-neo4j-query \
      "Raw Neo4j query — prefer readOne()/readMany() and confirm buildDefaultMatch() is scoping by company" "references/backend/03-repositories.md"
    # Hand-written Cypher with no company scoping anywhere in the file (security guardrail).
    # High precision: a feature file that runs a raw query and has an inline MATCH but never
    # calls buildDefaultMatch() is almost certainly leaking cross-company data.
    if grep -qE '\.neo4j\.(read|write|run|readScalars|writeScalars)\(' "$f" && grep -qE 'MATCH[[:space:]]*\(' "$f" && ! grep -q 'buildDefaultMatch' "$f"; then
      mln=$(grep -nE 'MATCH[[:space:]]*\(' "$f" | grep -v 'nja-lint-ignore' | head -1 | cut -d: -f1)
      [ -n "$mln" ] && report "$f" "$mln" BLOCKING manual-query-no-company-scope \
        "Hand-written Cypher with no buildDefaultMatch() in this file — company filtering is missing (cross-tenant data leak)" "references/backend/03-repositories.md"
    fi
    ;;
  esac

  flag "$f" '@radix-ui/' BLOCKING radix-import \
    "This project uses Base UI, not Radix" "references/frontend/04-components.md"

  case "$f" in
  *.controller.ts)
    flag "$f" '(^|[[:space:]])import.*Repository|from.*\.repository' BLOCKING controller-imports-repository \
      "Controllers call services, never repositories directly" "references/backend/05-controllers.md"
    ;;
  esac

  # ── WARN: heuristics that are usually wrong but need a human/judgment look ──

  flag "$f" 'overridesJsonApiCreation' WARN overrides-jsonapi \
    "overridesJsonApiCreation is only valid alongside a dedicated model method" "references/anti-patterns.md"

  case "$f" in
  *apps/web/*)
    flag "$f" '\.data\.attributes\b|\.jsonApi\.data\b' WARN direct-jsonapi-access \
      "Use typed getters after rehydrate(), not raw .data.attributes / .jsonApi.data" "references/frontend/01-models.md"
    ;;
  esac

  case "$f" in
  *.dto.ts)
    # @IsString() decorator on the line above a date-ish property
    local ln
    while IFS= read -r ln; do
      [ -n "$ln" ] && report "$f" "$ln" WARN dto-isstring-on-date \
        "Date/datetime DTO attributes must use @IsDateString(), not @IsString()" "references/date-handling.md"
    done < <(awk '
      prev ~ /@IsString\(\)/ && $0 ~ /(_at|_date|[Dd]ate|[Dd]atetime)[[:space:]]*[?:]/ && $0 !~ /nja-lint-ignore/ { print prevno }
      { prev = $0; prevno = NR }
    ' "$f")
    ;;
  esac
}

for f in "${files[@]:-}"; do
  [ -n "$f" ] && check_file "$f"
  SKIP_RULES=""
done

echo ""
echo "nja-lint: ${BLOCKING} blocking, ${WARNINGS} warning(s) across ${#files[@]} file(s)"
[ "$BLOCKING" -gt 0 ] && exit 2
exit 0
