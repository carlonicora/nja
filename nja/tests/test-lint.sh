# Suite for scripts/nja-lint.sh: the BLOCKING raw-records rule and
# documented file-level exceptions. Sourced by run.sh.
LINT="$NJA_SCRIPTS_DIR/nja-lint.sh"

lint_repo="$(t_mkrepo)"
lint_exc="$(cd "$(mktemp -d -t nja-exc)" && pwd -P)"
mkdir -p "$lint_exc/backend" "$lint_repo/apps/api/src/features/report/repositories"
cat > "$lint_exc/backend/03-repositories.md" <<'MD'
# Repositories
<!-- nja-lint-exception: "cross-tenant administrative read repository" files=*.admin.repository.ts rules=raw-neo4j-records,raw-neo4j-query,manual-query-no-company-scope -->
<!-- nja-lint-exception: "catalogue-driven multi-entity read repository" files=*.reader.repository.ts rules=raw-neo4j-query,manual-query-no-company-scope -->
<!-- nja-lint-exception: "catalogue-driven multi-entity write repository" files=*.writer.repository.ts rules=raw-neo4j-query,manual-query-no-company-scope -->
MD
export NJA_LINT_EXCEPTIONS_DIR="$lint_exc"
lint_dir="$lint_repo/apps/api/src/features/report/repositories"

# 1. raw records are BLOCKING in every shape; comment lines are ignored.
cat > "$lint_dir/report.repository.ts" <<'TS'
export class ReportRepository {
  async a() { const result = await this.neo4j.read(q); return result.records[0]; }
  async b() { return result.records; }
  async c() { return (result.records as any[]).map((r) => r); }
  async d() { return [...a.records, ...b.records]; }
  // result.records is never used like this
   * see result.records in the docs
}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/report.repository.ts 2>&1)"
t_assert_exit 2 "raw .records use exits 2" -- bash "$LINT" "$lint_dir/report.repository.ts"
t_assert_contains "$lint_out" "report.repository.ts:2 [BLOCKING] raw-neo4j-records" "records[0] is blocking"
t_assert_contains "$lint_out" "report.repository.ts:3 [BLOCKING] raw-neo4j-records" "return result.records is blocking"
t_assert_contains "$lint_out" "report.repository.ts:4 [BLOCKING] raw-neo4j-records" "(records as any[]).map is blocking"
t_assert_contains "$lint_out" "report.repository.ts:5 [BLOCKING] raw-neo4j-records" "spread records is blocking"
t_assert_not_contains "$lint_out" "report.repository.ts:6 " "// comment line is ignored"
t_assert_not_contains "$lint_out" "report.repository.ts:7 " "* comment line is ignored"
t_assert_contains "$lint_out" "references/backend/03-repositories.md" "doc pointer is the repositories reference"

# 2. a documented exception on a matching file skips the listed rules.
cat > "$lint_dir/report.admin.repository.ts" <<'TS'
// nja-lint-ignore-file: cross-tenant administrative read repository.
export class ReportAdminRepository {
  async a() { const result = await this.neo4j.read(`MATCH (c:Company) RETURN c`); return result.records; }
}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/report.admin.repository.ts 2>&1)"
t_assert_exit 0 "documented exception passes" -- bash "$LINT" "$lint_dir/report.admin.repository.ts"
t_assert_not_contains "$lint_out" "raw-neo4j-records" "listed rule raw-neo4j-records is skipped"
t_assert_not_contains "$lint_out" "manual-query-no-company-scope" "listed rule manual-query-no-company-scope is skipped"
t_assert_not_contains "$lint_out" "raw-neo4j-query" "listed rule raw-neo4j-query is skipped"

# 2b. the exception skips only the listed rules.
cat > "$lint_dir/other.admin.repository.ts" <<'TS'
// nja-lint-ignore-file: cross-tenant administrative read repository
export class OtherAdminRepository {
  q = `MATCH (n) RETURN n SKIP $skip`;
}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/other.admin.repository.ts 2>&1)"
t_assert_contains "$lint_out" "[BLOCKING] manual-pagination" "unlisted rules still fire under an exception"
t_assert_not_contains "$lint_out" "undocumented-file-exception" "header without trailing period is accepted"

# 3. an undocumented header blocks at the header line.
cat > "$lint_dir/clean.repository.ts" <<'TS'
// a clean file
// nja-lint-ignore-file: because I said so.
export class CleanRepository {}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/clean.repository.ts 2>&1)"
t_assert_exit 2 "undocumented header exits 2" -- bash "$LINT" "$lint_dir/clean.repository.ts"
t_assert_contains "$lint_out" "clean.repository.ts:2 [BLOCKING] undocumented-file-exception" "undocumented header is reported at its line"
t_assert_contains "$lint_out" "must be documented in the nja-architecture skill" "message names the skill"

# 4. a documented name on a file outside its glob blocks.
cat > "$lint_dir/report2.repository.ts" <<'TS'
// nja-lint-ignore-file: cross-tenant administrative read repository.
export class Report2Repository { async a() { return result.records; } }
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/report2.repository.ts 2>&1)"
t_assert_contains "$lint_out" "report2.repository.ts:1 [BLOCKING] undocumented-file-exception" "glob mismatch blocks at the header"
t_assert_contains "$lint_out" "report2.repository.ts:2 [BLOCKING] raw-neo4j-records" "glob mismatch skips nothing"

# 4b. without any marker directory, the real header blocks.
lint_empty="$(cd "$(mktemp -d -t nja-exc-empty)" && pwd -P)"
lint_out="$(cd "$lint_repo" && NJA_LINT_EXCEPTIONS_DIR="$lint_empty" bash "$LINT" apps/api/src/features/report/repositories/report.admin.repository.ts 2>&1)"
t_assert_contains "$lint_out" "[BLOCKING] undocumented-file-exception" "no marker means the header blocks"

# 5. the per-line ignore still works.
cat > "$lint_dir/ignored.repository.ts" <<'TS'
export class IgnoredRepository {
  async a() { return result.records; } // nja-lint-ignore
}
TS
t_assert_exit 0 "per-line nja-lint-ignore still skips the line" -- bash "$LINT" "$lint_dir/ignored.repository.ts"

# 6. readScalars() is a raw query: without buildDefaultMatch() it has no company scope.
cat > "$lint_dir/scalars.repository.ts" <<'TS'
export class ScalarsRepository {
  async counts() {
    return this.neo4j.readScalars({
      query: `MATCH (n:Report) RETURN n.status AS status, count(n) AS total`,
      map: (row) => ({ status: String(row.status), total: Number(row.total) }),
    });
  }
}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/scalars.repository.ts 2>&1)"
t_assert_contains "$lint_out" "scalars.repository.ts:4 [BLOCKING] manual-query-no-company-scope" "readScalars with MATCH and no buildDefaultMatch is blocking"
t_assert_contains "$lint_out" "scalars.repository.ts:3 [WARN] raw-neo4j-query" "readScalars is a raw-neo4j-query warning"

# 6b. the same query scoped with buildDefaultMatch() passes the company-scope check.
cat > "$lint_dir/scoped.repository.ts" <<'TS'
export class ScopedRepository {
  async counts() {
    return this.neo4j.readScalars({
      query: `${this.buildDefaultMatch()} MATCH (n)-[:HAS]->(m:Item) RETURN m.status AS status, count(m) AS total`,
      map: (row) => ({ status: String(row.status), total: Number(row.total) }),
    });
  }
}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/scoped.repository.ts 2>&1)"
t_assert_not_contains "$lint_out" "manual-query-no-company-scope" "readScalars with buildDefaultMatch is not flagged"

# 6c. writeScalars() is a raw query too: without buildDefaultMatch() it has no company scope.
cat > "$lint_dir/scalarwrite.repository.ts" <<'TS'
export class ScalarWriteRepository {
  async fail() {
    return this.neo4j.writeScalars({
      query: `MATCH (n:Report) SET n.status = $failed RETURN n.id AS id`,
      map: (row) => String(row.id),
    });
  }
}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/scalarwrite.repository.ts 2>&1)"
t_assert_contains "$lint_out" "scalarwrite.repository.ts:4 [BLOCKING] manual-query-no-company-scope" "writeScalars with MATCH and no buildDefaultMatch is blocking"
t_assert_contains "$lint_out" "scalarwrite.repository.ts:3 [WARN] raw-neo4j-query" "writeScalars is a raw-neo4j-query warning"

# 7. the catalogue-driven reader exception skips its listed rules on a matching file.
cat > "$lint_dir/export.reader.repository.ts" <<'TS'
// nja-lint-ignore-file: catalogue-driven multi-entity read repository.
export class ExportReaderRepository {
  async readPage() {
    return this.neo4j.readScalars({
      query: `MATCH (company:Company {id: $companyId}) MATCH (n:Item)-[:BELONGS_TO]->(company) WHERE n.id > $afterId WITH n ORDER BY n.id LIMIT $limit RETURN n.id AS id`,
      map: (row) => ({ id: String(row.id) }),
    });
  }
}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/export.reader.repository.ts 2>&1)"
t_assert_exit 0 "reader exception passes" -- bash "$LINT" "$lint_dir/export.reader.repository.ts"
t_assert_not_contains "$lint_out" "manual-query-no-company-scope" "reader exception skips manual-query-no-company-scope"
t_assert_not_contains "$lint_out" "raw-neo4j-query" "reader exception skips raw-neo4j-query"
t_assert_not_contains "$lint_out" "undocumented-file-exception" "reader header is documented"

# 7b. the reader exception does not lift raw records or SKIP.
cat > "$lint_dir/bad.reader.repository.ts" <<'TS'
// nja-lint-ignore-file: catalogue-driven multi-entity read repository.
export class BadReaderRepository {
  async a() { const result = await this.neo4j.read(`MATCH (n:Item) RETURN n SKIP $skip`); return result.records; }
}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/bad.reader.repository.ts 2>&1)"
t_assert_exit 2 "reader exception with .records exits 2" -- bash "$LINT" "$lint_dir/bad.reader.repository.ts"
t_assert_contains "$lint_out" "bad.reader.repository.ts:3 [BLOCKING] raw-neo4j-records" "reader exception keeps raw-neo4j-records"
t_assert_contains "$lint_out" "bad.reader.repository.ts:3 [BLOCKING] manual-pagination" "reader exception keeps manual-pagination"

# 7c. the reader name on a file outside its glob blocks.
cat > "$lint_dir/export-reader.repository.ts" <<'TS'
// nja-lint-ignore-file: catalogue-driven multi-entity read repository.
export class ExportReaderRepository {}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/export-reader.repository.ts 2>&1)"
t_assert_contains "$lint_out" "export-reader.repository.ts:1 [BLOCKING] undocumented-file-exception" "reader glob mismatch blocks at the header"

# 7d. the catalogue-driven writer exception skips its listed rules on a matching file.
cat > "$lint_dir/import.writer.repository.ts" <<'TS'
// nja-lint-ignore-file: catalogue-driven multi-entity write repository.
export class ImportWriterRepository {
  async addRecords() {
    await this.neo4j.writeOne({
      query: `MATCH (company:Company {id: $companyId}) UNWIND $rows AS row MERGE (n:Item {id: row.id}) MERGE (n)-[:BELONGS_TO]->(company)`,
    });
  }
}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/import.writer.repository.ts 2>&1)"
t_assert_exit 0 "writer exception passes" -- bash "$LINT" "$lint_dir/import.writer.repository.ts"
t_assert_not_contains "$lint_out" "manual-query-no-company-scope" "writer exception skips manual-query-no-company-scope"
t_assert_not_contains "$lint_out" "undocumented-file-exception" "writer header is documented"

# 7e. the writer exception does not lift raw records.
cat > "$lint_dir/bad.writer.repository.ts" <<'TS'
// nja-lint-ignore-file: catalogue-driven multi-entity write repository.
export class BadWriterRepository {
  async a() { const result = await this.neo4j.write(`MATCH (n:Item) SET n.x = 1 RETURN n`); return result.records; }
}
TS
lint_out="$(cd "$lint_repo" && bash "$LINT" apps/api/src/features/report/repositories/bad.writer.repository.ts 2>&1)"
t_assert_exit 2 "writer exception with .records exits 2" -- bash "$LINT" "$lint_dir/bad.writer.repository.ts"
t_assert_contains "$lint_out" "bad.writer.repository.ts:3 [BLOCKING] raw-neo4j-records" "writer exception keeps raw-neo4j-records"

# 8. the markers shipped in the skill references parse: the real headers pass.
lint_out="$(cd "$lint_repo" && env -u NJA_LINT_EXCEPTIONS_DIR bash "$LINT" apps/api/src/features/report/repositories/report.admin.repository.ts apps/api/src/features/report/repositories/export.reader.repository.ts apps/api/src/features/report/repositories/import.writer.repository.ts 2>&1)"
t_assert_not_contains "$lint_out" "undocumented-file-exception" "shipped markers document every file-level exception"
t_assert_contains "$lint_out" "nja-lint: 0 blocking" "the real exception files pass against the shipped markers"

# 9. rules added from the anti-pattern catalogue. Each has the wrong form and
#    the right form next to it: the first must fire, the second must not.
# lint_case <path> <rule> <severity> <wrong line> <right line> [<label>]
lint_case() {
  local rel="$1" rule="$2" sev="$3" wrong="$4" right="$5" out
  mkdir -p "$lint_repo/$(dirname "$rel")"
  printf '%s\n' "$wrong" > "$lint_repo/$rel"
  out="$(cd "$lint_repo" && bash "$LINT" "$rel" 2>&1)"
  t_assert_contains "$out" "$rel:1 [$sev] $rule" "$rule fires: $wrong"
  printf '%s\n' "$right" > "$lint_repo/$rel"
  out="$(cd "$lint_repo" && bash "$LINT" "$rel" 2>&1)"
  t_assert_not_contains "$out" "$rule" "$rule is quiet: $right"
  rm -f "$lint_repo/$rel"
}
LA=apps/api/src/features/report; LW=apps/web/src
lint_case "$LA/services/r.service.spec.ts" jest-api BLOCKING 'const f = jest.fn();' 'const f = vi.fn();'
lint_case "$LA/services/r.service.spec.ts" jest-api BLOCKING 'import { expect } from "@jest/globals";' '// jest.fn() is not used here'
lint_case "$LA/services/r.service.spec.ts" spec-global-write WARN '  process.env.X = "1";' '  vi.stubEnv("X", "1");'
lint_case "$LA/services/r.service.spec.ts" spec-global-write WARN '  delete process.env.X;' '  expect(process.env.X).toBe("1");'
lint_case "$LA/services/r.service.spec.ts" spec-global-write WARN '  global.fetch = mock;' '  if (global.fetch === mock) return;'
lint_case "apps/api/vitest.config.ts" vitest-pass-with-no-tests WARN '  passWithNoTests: true,' '  passWithNoTests: false,'
lint_case "$LW/app/[locale]/(main)/x/page.tsx" route-segment-config BLOCKING 'export const dynamic = "force-dynamic";' 'export const dynamicTitle = "x";'
lint_case "$LW/app/[locale]/(main)/layout.tsx" ssr-false-layout BLOCKING 'const L = dynamic(() => import("./L"), { ssr: false });' '// never ssr: false here'
lint_case "$LW/app/[locale]/(admin)/x/page.tsx" admin-page-no-guard BLOCKING 'export default async function Page() { return null; }' 'export default async function Page() { await requireAdministrator(locale); return null; }'
lint_case "$LW/features/x/components/X.tsx" hand-built-locale-path WARN '<Link href={`/${locale}/x`}>' '<Link href={url}>'
lint_case "$LW/features/x/components/X.tsx" hand-built-locale-path WARN 'router.push("/en/x");' 'const u = new URL(`/${locale}/x`, base);'
lint_case "$LW/features/x/data/XInterface.ts" date-getter-string WARN '  get dueDate(): string | undefined;' '  get dueDate(): Date | undefined;'
lint_case "$LA/repositories/r.repository.ts" request-text-order-by BLOCKING 'q = `ORDER BY n.${params.orderBy}`;' 'q = `ORDER BY n.date ${params.past ? "DESC" : "ASC"}`;'
lint_case "$LA/repositories/r.repository.ts" request-text-order-by BLOCKING 'q = `ORDER BY n.${params.orderBy ?? "name"}`;' '  // ORDER BY n.${params.orderBy}'
lint_case "$LA/repositories/r.repository.ts" uncast-date-write WARN 'q = `SET n.due_date = $due_date`;' 'q = `SET n.due_date = date(left($due_date, 10))`;'
lint_case "$LA/services/r.service.ts" service-document-type BLOCKING 'async a(): Promise<JsonApiDataInterface> {' 'async a(): Promise<JsonApiSingleDocument> {'

# 9b. a *.test.ts file is never collected, so its name alone is the violation.
mkdir -p "$lint_repo/$LA/services"; echo 'const a = 1;' > "$lint_repo/$LA/services/r.test.ts"
lint_out="$(cd "$lint_repo" && bash "$LINT" "$LA/services/r.test.ts" 2>&1)"
t_assert_contains "$lint_out" "r.test.ts:1 [BLOCKING] test-file-name" "a *.test.ts file is blocking"

# 9c. specs are still exempt from the feature-code rules.
echo 'const r = result.records[0];' > "$lint_repo/$LA/services/r.spec.ts"
t_assert_exit 0 "feature-code rules do not apply to specs" -- bash "$LINT" "$lint_repo/$LA/services/r.spec.ts"

unset NJA_LINT_EXCEPTIONS_DIR
rm -rf "$lint_repo" "$lint_exc" "$lint_empty"
