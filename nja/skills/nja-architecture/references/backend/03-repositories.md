---
id: backend-03-repositories
title: "Backend: Repositories"
applies_to: backend
layer: repository
depends_on:
  - backend-01-entity-basics
source_files:
  - "apps/api/src/features/*/repositories/*.ts"
  - "packages/nestjs-neo4jsonapi/src/core/AbstractRepository.ts"
related_docs:
  - backend-04-services
  - anti-patterns
  - backend-template
enforcement: critical
last_updated: "2026-12-31"
---

# Backend: Repositories

## Contents

- WHEN TO USE
- CRITICAL RULES
- ENFORCEMENT CHECKPOINT
- DECISION MATRIX
- COMMON MISTAKES
- RELATED FILES
- Repository Pattern
- WRONG vs RIGHT Examples
- List Order
- Error Handling
- Scoped RBAC paths
- Named method exceptions to CRITICAL RULE 4
- Exception: cross-tenant administrative read repository
- Exception: catalogue-driven multi-entity read repository
- Exception: catalogue-driven multi-entity write repository
- Scalar rows: `readScalars()`
- Scalar write results: `writeScalars()`

---

## WHEN TO USE
Read this file when:
- Creating a new repository
- Adding custom query methods
- Overriding `buildReturnStatement()` for computed data
- Understanding pagination and company filtering

---

## CRITICAL RULES

1. **ALWAYS use `readOne` or `readMany`** - They return typed objects, never raw Neo4j records. The only exceptions are the two documented file-level exceptions below ("Exception: cross-tenant administrative read repository" and "Exception: catalogue-driven multi-entity read repository").
2. **NEVER return raw Neo4j records** - No `result.records[0]`, except the documented exception below ("Exception: cross-tenant administrative read repository").
   A query that returns no node (counts, sums, distinct values, buckets) uses `readScalars()`, not `result.records`. See "Scalar rows: `readScalars()`" below.
   A write whose caller needs only a scalar back (did a guarded write land, the id it touched, a new counter value) uses `writeScalars()`. See "Scalar write results: `writeScalars()`" below.
3. **ALWAYS use `{CURSOR}`** for paginated queries. The one exception is the ordered-key page of "Exception: catalogue-driven multi-entity read repository" below; `SKIP` stays forbidden there too.
4. **Company filtering is automatic** via `buildDefaultMatch()`. For an `isCompanyScoped: false` descriptor the predicate comes from its `tenancy` declaration: `{ via }` walks the named relationship to the owning company (or to the company node itself), `"self"` matches the company node; `"global"` and `"internal"` emit none. Never re-add a company predicate by hand in a query. See [01-entity-basics.md](01-entity-basics.md) § "Company Scope and Tenancy".
   Two library methods write their company predicate by hand on purpose. They are listed in "Named method exceptions to CRITICAL RULE 4" below. No other method is covered.
   Hand-written Cypher that links client-supplied ids bypasses the generic writers' company check: call `Neo4jService.validateRelatedNodes()` before writing (`validateExistingNodes()` checks existence only). See [01-entity-basics.md](01-entity-basics.md) § "Relationship Writes: the Company Check".
5. **ALWAYS extend `AbstractRepository`** - Get company filtering and typed mapping for free. The two catalogue-driven exceptions below (read and write) are the only files that do not.
6. **NEVER put request text in an `ORDER BY`** — a list's order comes from `buildListOrderByClause()` (see "List Order" below). Interpolating `params.orderBy` / `?sort=` into Cypher is an injection.
7. **Custom Cypher writes to a `"date"` / `"datetime"` field MUST cast the value** — `date(left($v, 10))` or `datetime($v)`. The framework only auto-casts the standard `create`/`put`/`patch` path; ad-hoc `executeInTransaction` blocks bypass it. See [../date-handling.md](../date-handling.md).
8. **A path label keeps its path rule in every custom query.** When the app's `permissions.ts` gives a label a path for read, update or delete (`read("owner")`, `update("id")`), the API enforces it in the repository. Custom reads start from `buildDefaultMatch({ action })`, custom writes go through `withRecordAccess`, and system work runs in `securityService.runAsSystem()`. See "Scoped RBAC paths" below.
9. **A value in a return statement is a parameter, never a literal.** A `buildReturnStatement()` override that needs a value (a status list, a threshold) references `$name` and supplies it from `protected returnStatementParams(): Record<string, unknown>`. Every generic read binds those parameters. A custom read ends with `this.appendReturnStatement(query, tail?)` (`tail`: an `ORDER BY` / `LIMIT` that must follow the RETURN) instead of interpolating `${this.buildReturnStatement()}`, so the statement and its parameters always travel together. A parameter name that collides with one the query already binds, or one the framework reserves, throws when the query is built: rename it.

---

## ENFORCEMENT CHECKPOINT

> **STOP — Before committing repository code, verify:**
> 1. Does every query start from `buildDefaultMatch()`? A hand-written `-[:BELONGS_TO]->(company)`, `(:Company {id: $companyId})` or other company predicate is a security finding, never an alternative (CRITICAL RULE 4). If no, **STOP** — security vulnerability. Except the three documented exceptions below ("Exception: cross-tenant administrative read repository", "Exception: catalogue-driven multi-entity read repository" and "Exception: catalogue-driven multi-entity write repository"), and the two library methods in "Named method exceptions to CRITICAL RULE 4".
> 2. Are you returning typed objects via `readOne`/`readMany`? If returning `result.records`, **STOP**. Except the documented exception below ("Exception: cross-tenant administrative read repository").
> 3. Do paginated queries have `{CURSOR}` placeholder? If using manual SKIP/LIMIT, **STOP**. Except the ordered-key page of "Exception: catalogue-driven multi-entity read repository" below, which uses `LIMIT` and never `SKIP`.
> 4. Did you pass `serialiser` to `initQuery()`? If no, **STOP** — type mapping will fail.
> 5. Does every custom write to a date/datetime property cast with `date(left($v, 10))` or `datetime($v)`? If you wrote `SET n.foo = $foo` for a temporal field, **STOP**.
> 6. Does a return statement hold a literal value (a quoted status, a number to compare against)? Or does a custom read interpolate `${this.buildReturnStatement()}`? If yes, **STOP** — move the value to `returnStatementParams()` and finish the read with `appendReturnStatement()` (CRITICAL RULE 9).

---

## DECISION MATRIX

### When to Override `buildReturnStatement()`

| Question | Answer |
|----------|--------|
| Need computed data (counts, sums, aggregations)? | **Override** |
| Need to collect sample/related nodes? | **Override** |
| Standard entity with fields and relationships only? | **Use inherited** |

### When to Add Custom Query Methods

| Question | Answer |
|----------|--------|
| Need specialized filtering (e.g., `/pending`, `/active`)? | **Add custom method** |
| Need complex joins not covered by inherited methods? | **Add custom method** |
| Standard CRUD operations? | **Use inherited methods** |

---

## COMMON MISTAKES

- Returning `result.records[0]` instead of using `readOne()`
- Manual company filtering with `WHERE company.id = $companyId`
- Manual pagination with `SKIP ${offset} LIMIT ${limit}`
- Missing `{CURSOR}` placeholder in paginated queries
- Forgetting to pass `cursor` parameter to `initQuery()`
- Treating a sibling file that maps `result.records` by hand as precedent. Only the documented exception below ("Exception: cross-tenant administrative read repository") allows it, and only when every one of its requirements holds
- Treating a `*.reader.repository.ts` as precedent for a request-path read. "Exception: catalogue-driven multi-entity read repository" below covers whole-tenant jobs only
- Returning a node's properties through `writeScalars()` and building the entity by hand. A caller that needs the entity gets it from `writeOne()` with `buildReturnStatement()`, or from a `readOne()` after the write
- Treating a `*.writer.repository.ts` as precedent for an ordinary write. "Exception: catalogue-driven multi-entity write repository" below covers whole-tenant jobs only; every other write goes through the entity's own repository

---

## RELATED FILES

| File | When to read |
|------|--------------|
| [01-entity-basics.md](01-entity-basics.md) | Entity descriptor for computed properties |
| [04-services.md](04-services.md) | Services expose repository methods |
| [../anti-patterns.md](../anti-patterns.md) | Common repository mistakes |

---

## Repository Pattern

```typescript
// gallery.repository.ts
import {
  AbstractRepository,
  companyMeta,
  JsonApiCursorInterface,
  Neo4jService,
  ownerMeta,
  SecurityService,
} from "@carlonicora/nestjs-neo4jsonapi";
import { Injectable } from "@nestjs/common";
import { ClsService } from "nestjs-cls";
import { Gallery, GalleryDescriptor } from "../entities/gallery";
import { galleryMeta } from "../entities/gallery.meta";
import { photographMeta } from "../../photograph/entities/photograph.meta";

@Injectable()
export class GalleryRepository extends AbstractRepository<Gallery, typeof GalleryDescriptor.relationships> {
  protected readonly descriptor = GalleryDescriptor;

  constructor(
    neo4j: Neo4jService,
    securityService: SecurityService,
    clsService: ClsService,
  ) {
    super(neo4j, securityService, clsService);
  }

  /**
   * Override to customize the RETURN statement for all queries
   * This adds computed fields like sample photos and counts
   */
  protected buildReturnStatement(): string {
    return `
      MATCH (${galleryMeta.nodeName}:${galleryMeta.labelName})-[:BELONGS_TO]->(${galleryMeta.nodeName}_${companyMeta.nodeName}:${companyMeta.labelName})
      MATCH (${galleryMeta.nodeName})<-[:CREATED]-(${galleryMeta.nodeName}_${ownerMeta.nodeName}:${ownerMeta.labelName})
      CALL {
        WITH ${galleryMeta.nodeName}
        OPTIONAL MATCH (${galleryMeta.nodeName})-[:CONTAINS]->(photo:${photographMeta.labelName})
        WITH ${galleryMeta.nodeName}, count(photo) as photoCount
        OPTIONAL MATCH (${galleryMeta.nodeName})-[:CONTAINS]->(topPhoto:${photographMeta.labelName})
        WITH ${galleryMeta.nodeName}, photoCount, topPhoto ORDER BY topPhoto.position
        WITH ${galleryMeta.nodeName}, photoCount, collect(topPhoto)[0..4] as samplePhotos
        RETURN samplePhotos, photoCount
      }
      RETURN ${galleryMeta.nodeName},
        ${galleryMeta.nodeName}_${companyMeta.nodeName},
        ${galleryMeta.nodeName}_${ownerMeta.nodeName},
        samplePhotos,
        photoCount
    `;
  }

  /**
   * Custom query: Find galleries with pending reviews
   */
  async findPendingReviews(params: { cursor: JsonApiCursorInterface }): Promise<Gallery[]> {
    const query = this.neo4j.initQuery({
      serialiser: GalleryDescriptor.model,
      cursor: params.cursor,
    });

    query.query = `
      ${this.buildDefaultMatch()}
      MATCH (${galleryMeta.nodeName})<-[access:HAS_ACCESS_TO]-(person:Person)
      WHERE access.completed = false
      ORDER BY ${galleryMeta.nodeName}.createdAt DESC
      {CURSOR}
    `;
    this.appendReturnStatement(query);

    return this.neo4j.readMany(query);  // Returns Gallery[], not Neo4j records!
  }
}
```

---

## WRONG vs RIGHT Examples

### Raw Records vs Typed Objects

```typescript
// ❌ WRONG - Returning raw Neo4j records
async findById(id: string) {
  const result = await this.neo4j.read(
    `MATCH (n:Gallery {id: $id}) RETURN n`,
    { id }
  );
  return result.records[0];  // RAW RECORD - WRONG!
}

// ✅ CORRECT - Using readOne with serialiser
async findById(params: { id: string }): Promise<Gallery> {
  const query = this.neo4j.initQuery({ serialiser: GalleryDescriptor.model });
  query.queryParams = { ...query.queryParams, searchValue: params.id };
  query.query = `
    ${this.buildDefaultMatch({ searchField: "id" })}
  `;
  this.appendReturnStatement(query);
  return this.neo4j.readOne(query);  // Returns typed Gallery object
}
```

### Manual vs Automatic Company Filtering

```typescript
// ❌ WRONG - Manual company filtering
async find() {
  const companyId = this.clsService.get("companyId");
  return this.neo4j.read(
    `MATCH (n:Gallery)-[:BELONGS_TO]->(c:Company {id: $companyId}) RETURN n`,
    { companyId }
  );
}

// ✅ CORRECT - buildDefaultMatch() auto-injects company
async find(params: { cursor: JsonApiCursorInterface }): Promise<Gallery[]> {
  const query = this.neo4j.initQuery({
    serialiser: GalleryDescriptor.model,
    cursor: params.cursor,
  });
  query.query = `
    ${this.buildDefaultMatch()}
    ORDER BY ${galleryMeta.nodeName}.name ASC
    {CURSOR}
  `;
  this.appendReturnStatement(query);
  return this.neo4j.readMany(query);  // Auto-filtered by company!
}
```

### Manual vs Automatic Pagination

```typescript
// ❌ WRONG - Manual pagination
query.query = `MATCH (n) RETURN n SKIP ${offset} LIMIT ${limit}`;

// ✅ CORRECT - Using {CURSOR} placeholder
query.query = `
  MATCH (n:Gallery)
  ORDER BY n.name, n.id
  {CURSOR}
  RETURN n
`;  // {CURSOR} replaced with SKIP/LIMIT automatically
```

---

## List Order

A custom list method takes `orderByFields?: SortCriterion[]` (validated by the service with
`this.parseSort(params.sort)`, or `await this.parseListSort(params.sort)` when it declares `listSorts`)
and builds its ORDER BY with `buildListOrderByClause`:

```typescript
import { buildListOrderByClause, codeOrderBy, SortCriterion } from "@carlonicora/nestjs-neo4jsonapi";

query.query += `
  ${this.buildDefaultMatch()}
  ${this.securityService.userHasAccess({ validator: () => this.buildUserHasAccess() })}
  MATCH (${galleryMeta.nodeName})<-[:PUBLISHED]-(:User {id: $ownerId})
  ${buildListOrderByClause({
    nodeAlias: galleryMeta.nodeName,
    sort: params.orderByFields,
    expressions: params.sortExpressions, // only when the service declares `listSorts`
    defaultOrderBy: codeOrderBy("gallery.updatedAt DESC"),
    scoreVariable: params.term ? "score" : undefined,
  })}
  {CURSOR}
`;
this.appendReturnStatement(query);
```

`buildUserHasAccess()` narrows the list on top of the path rule that `buildDefaultMatch()` adds; it never replaces it (see "Scoped RBAC paths" below).

- The clause goes **after the last filtering MATCH/WHERE and right before `{CURSOR}`**. An ORDER BY
  above a later MATCH is discarded, so the page comes out unordered.
- It always ends with `<alias>.id ASC`, so rows with equal values keep their place across pages.
- With a search, `scoreVariable` keeps relevance order when no sort is chosen, and puts the score
  after the chosen keys when one is. Carry `score` through every `WITH` between the fulltext call and the clause.
- `defaultOrderBy` takes only `codeOrderBy("<literal>")`: a code-written string, never request data.
- A sort field that is not a plain property (a rank, an override) goes in `expressions` as a
  `codeOrderBy(...)` and is admitted by the service through `parseSort(sort, ["fieldName"])`.
- A service that declares `listSorts` (a linked node's field, a rank) hands its keys over ready-made:
  the method also takes `sortExpressions?: Record<string, CodeOrderBy>`, and the service calls it with
  `{ orderByFields, ...this.declaredSortExpressions(orderByFields) }`. Never write those keys again in
  the repository. The inherited `find` and `findByRelated` take the same two parameters. See
  [04-services.md](04-services.md) § "List Filters and Sorts".

---

## Error Handling

Repositories should:
- Throw `NotFoundException` when `readOne()` returns null/undefined
- Let database errors propagate (framework handles them)
- Use transactions for multi-step operations

```typescript
async findById(params: { id: string }): Promise<Gallery> {
  const result = await this.neo4j.readOne(query);
  if (!result) {
    throw new NotFoundException(`Gallery with id ${params.id} not found`);
  }
  return result;
}
```

---

## Scoped RBAC paths

A path in the app's `permissions.ts` (`read("owner")`, `update("id")`, `delete("gallery.owner")`) is enforced by the API. Reads return only the records the path reaches from the caller. Writes on a record outside the path are refused with 403, and so is an update that moves the record out of it. A rule of `false` is not a path: the request gate refuses the route before the repository runs. Create paths (`create("owner")`) are web-only; the API never evaluates them.

A path label is a label whose module gives any role a path for read, update or delete. The inherited methods (`find`, `findById`, `findByIds`, `findByRelated`, `findByRelatedEdge`, `create`, `put`, `patch`, `delete`, `addToRelationship`, `removeFromRelationship`) already apply the rule. Custom code on a path label follows the rules below. Records linked in a return statement are not filtered.

### Custom reads

- Start from `buildDefaultMatch()`. It ends its `WHERE` with the read rule. When the read decides what the caller may change, pass the action: `this.buildDefaultMatch({ action: "update" })`.
- `blockCompanyAndUser: true` does not skip the rule.
- A read that matches another path label in a top-level `MATCH` adds that label's rule with `securityService.recordAccess()`:

```typescript
// Galleries that contain one photograph, filtered by both read rules.
query.query += `
  ${this.buildDefaultMatch()}
  MATCH (${galleryMeta.nodeName})-[:CONTAINS]->(photo:${photographMeta.labelName} {id: $photographId})
  WHERE ${this.securityService.recordAccess({ label: photographMeta.labelName, alias: "photo", action: "read" })}
  ORDER BY ${galleryMeta.nodeName}.name ASC
  {CURSOR}
`;
this.appendReturnStatement(query);
```

### Custom writes

- A write on existing records goes through `withRecordAccess`. It checks the ids before the write and, with `afterCheck: true` (updates only), after it, in one transaction. Pass every id the write touches. Pass `relatedIds` for the records it links: each must pass its own read rule (`assertLinkable`).
- The `write` callback holds only database work and runs its query through `this.runWrite(query, tx)`. `tx` is `null` when no check applies; the write then runs as before. The callback may run again on a retryable error.
- A service that does something before the write (adds a queue job, calls an outside service) calls `assertRecordAccess({ ids, action })` first. See [04-services.md](04-services.md) § "Check access before a side effect".
- A custom create calls `assertLinkable(relatedIds)`, then writes and reads the new record back with `buildDefaultMatch({ searchField: "id" })` in the same `neo4j.runInWriteTransaction()`. An empty read-back is a 403 and rolls back. Use the inherited `create` when it can do the job: it does all of this.

```typescript
// Publish a gallery: an update of that gallery.
async publish(params: { id: string }): Promise<void> {
  const query = this.neo4j.initQuery({ serialiser: GalleryDescriptor.model });
  query.queryParams = { ...query.queryParams, searchValue: params.id };
  query.query += `
    ${this.buildDefaultMatch({ searchField: "id" })}
    SET ${galleryMeta.nodeName}.publishedAt = datetime()
  `;
  await this.withRecordAccess({ ids: [params.id], action: "update", afterCheck: true }, (tx) => this.runWrite(query, tx));
}
```

### System work

- Work the system does for a user is not the user editing a record: a consequence of the caller's action on records they did not target, login and token work, queue workers and scheduled jobs. It runs in `securityService.runAsSystem(async () => { ... })`. That skips only the path rule. Company scope and `buildUserHasAccess()` still apply.
- `runAsSystem()` may also cover a write whose only check is an explicit `@Roles(...)` on its endpoint, when the role must reach records its path does not. Example: a role whose path lets it update only its own User record, on an endpoint built for it to edit a field of any user in the company. The `@Roles` gate is the check; the method's comment names it. Any other write under `@Roles` keeps the path rule.
- A system read that keeps its own `MATCH` (authentication, finding admins to notify) carries `/*rbac:exempt <reason>*/`, written with `rbacExempt("<reason>")`. Never on a read that answers the caller.

### Skipping the rule: `skipRule`

`buildDescriptorMatch({ ..., skipRule: { reason } })` keeps the company match and puts `/*rbac:exempt <reason>*/ true` where the path rule would be. Two reads may use it:

- an integrity check that must see records the caller's path hides. Example: counting every child of a parent before the parent is deleted. A count that saw only the caller's children would let the delete orphan the rest.
- a system read, such as who to notify.

Never for a read whose rows go back to the caller. The result of a `skipRule` read decides what the code does next; it is never returned in a response.

### Access checked before another repository's write

Two forms check access in the service, at entry, with `assertRecordAccess({ ids, action })` (see [04-services.md](04-services.md) § "Check access before a side effect"). Nothing else is covered.

- Another label's repository makes the write. Example: a comment edge on a photograph, written by the comment's repository, which has no `withRecordAccess` for the Photograph label. The service checks the records first.
- A system side effect of an action already checked. Example: an export job the caller starts; the service checks at entry, and the job's later status or result writes are the system finishing work the caller was allowed to start.

A write the caller asks for directly, made by the label's own repository, still goes through `withRecordAccess`.

### Overrides and the checks

- A repository of a path label that overrides `buildDefaultMatch`, `find`, `findById`, `findByIds`, `findByRelated`, `findByRelatedEdge`, `create`, `put`, `patch`, `delete`, `addToRelationship` or `removeFromRelationship` fails boot, naming the label, class and method.
- An override that calls the library's method or the helpers above marks itself `@RbacSafeOverride()`. Never mark one that does not.
- In development and test, a read with a top-level `MATCH (x:<PathLabel>` and no marker for that label throws, naming the label. The marker comes from `buildDefaultMatch()`, `recordAccess()` or `rbacExempt()`. The guard is off in production.

---

## Named method exceptions to CRITICAL RULE 4

Two library methods write their company predicate by hand on purpose. They are method-level exceptions: they lift CRITICAL RULE 4 for the named method only, not for its file and not for a method written like it. Nothing else is covered.

1. `RbacPermissionRepository.findRoleIdsForUser` (`packages/nestjs-neo4jsonapi/src/foundations/rbac/repositories/rbac-permission.repository.ts`). Role loading matches the membership's company by hand, `(ms)-[:IN_COMPANY]->(:Company {id: $companyId})`, or a platform membership with no company, and carries `/*rbac:exempt role loading*/`. It is the library's own permission resolution. It runs before the caller's roles exist, so `buildDefaultMatch()` has no rule to apply yet. It is not an entity read.
2. `UserRepository.findManyByCompany` (`packages/nestjs-neo4jsonapi/src/foundations/user/repositories/user.repository.ts`). The query starts from `MATCH (company:Company {id: $companyId})` with the company from the URL. A platform administrator lists the users of another company, and the standard `initQuery()` preamble requires the caller to belong to the company. The controller refuses any other company unless the caller is a platform administrator. The User read rule still applies through `UserCypherService.default()`.

---

## Exception: cross-tenant administrative read repository

<!-- nja-lint-exception: "cross-tenant administrative read repository" files=*.admin.repository.ts rules=raw-neo4j-records,raw-neo4j-query,manual-query-no-company-scope -->

This is one of the three allowed file-level exceptions. It lifts CRITICAL RULES 1, 2 and 4; "Exception: catalogue-driven multi-entity read repository" below lifts rules 1, 3 and 4 for a different kind of file, and "Exception: catalogue-driven multi-entity write repository" lifts rules 4 and 5 for a third. Nothing else lifts them for a whole file. Decided by the owner on 2026-10-24 (see [../decisions.md](../decisions.md) § "ADR-007: Cross-Tenant Administrative Read Repositories").

**Canonical example:** `packages/nestjs-neo4jsonapi/src/foundations/analytics/repositories/analytics.admin.repository.ts`. Its sibling `foundations/tokenusage/repositories/tokenusage.admin.repository.ts` has the same shape; in an app, `apps/api/src/features/activation/repositories/activation.admin.repository.ts` with `controllers/activation.admin.controller.ts` follows it.

### When it applies

All of these must be true:

- The repository serves a platform-wide administrative report that reads across every company at once (dashboards such as analytics, token usage, activation).
- Its queries `RETURN` scalar columns (counts, sums, buckets, labels), not graph nodes. `readOne()`/`readMany()` cannot map scalar rows, because the entity factory expects nodes.
- Any query that returns a node still goes through `readOne()`/`readMany()` with a serialiser. The exception covers scalar rows only.

It does not apply to anything a company user can reach, to writes, or to a report about the caller's own company. Those follow the normal rules above.

### Why the normal path is wrong here

- `buildDefaultMatch()` scopes to the caller's company through CLS. A platform report must not be scoped to the administrator's company.
- `initQuery()` prepends its own CLS-scoped company `MATCH` whenever the caller's CLS carries a `companyId`. An administrator who also belongs to a company does, so every aggregation shrinks to that one company. In the token-usage dashboard this returned zero rows and the page rendered as a successful, empty report.

### Requirements

1. The file is named `*.admin.repository.ts`.
2. The first line is exactly:

   ```typescript
   // nja-lint-ignore-file: cross-tenant administrative read repository.
   ```

   followed by a rationale comment that says why `buildDefaultMatch()` and `initQuery()` are skipped, why rows are scalar, and which controller gates access.
3. The class still extends `AbstractRepository` (the descriptor only satisfies the base class; nothing goes through the inherited CRUD).
4. Every controller route that reaches the repository is admin-only. In the library that is a class-level `@UseGuards(JwtAuthGuard)` plus `@Roles(SystemRoles.Administrator)` on each route (`analytics.admin.controller.ts`). In an app it is `@UseGuards(AdminJwtAuthGuard, JwtAuthGuard)` plus `@Roles(RoleId.Administrator)` (`activation.admin.controller.ts`).
5. Queries are seeded the way the canonical files do, not with `initQuery()`: a private `_adminQuery()` returns `{ query: "", queryParams: { ... } }` holding only the parameters the report needs. Never bind the caller's own `companyId`. A company filter the administrator picks is passed in explicitly as a request parameter.
6. Queries stay parameterized. Any value that changes the query text (a granularity, a dimension) comes from a lookup table in the file, never from the request string.
7. Rows from `this.neo4j.read(...)` are mapped by hand into a typed shape (an entity type from the feature's `entities/`), converting driver integers to numbers and temporal values with `convertFieldValue`.

```typescript
// activation.admin.repository.ts (shape only)
private _adminQuery(params: { asOf: string; excludeUserIds: string[] }): AdminQuery {
  return { query: "", queryParams: { asOf: params.asOf, excludeUserIds: params.excludeUserIds } };
}

async findSources(params: { excludeUserIds: string[] }): Promise<ActivationSourceEntity[]> {
  const seed = this._adminQuery({ asOf: new Date().toISOString(), excludeUserIds: params.excludeUserIds });
  seed.query = `
    ...
    RETURN gmSource AS label, count(*) AS letIn
  `;
  const result = await this.neo4j.read(seed.query, seed.queryParams);
  return (result.records as any[]).map((r) => ({
    id: String(r.get("label")),
    label: String(r.get("label")),
    letIn: int(r.get("letIn")),
  })) as ActivationSourceEntity[];
}
```

A repository that misses any requirement is not covered by this exception, and every rule above applies to it in full.

---

## Exception: catalogue-driven multi-entity read repository

<!-- nja-lint-exception: "catalogue-driven multi-entity read repository" files=*.reader.repository.ts rules=raw-neo4j-query,manual-query-no-company-scope -->

This is the second allowed file-level exception, next to "Exception: cross-tenant administrative read repository" above and "Exception: catalogue-driven multi-entity write repository" below. It lifts CRITICAL RULES 1, 3 and 4 for one kind of file. Nothing else lifts them for a whole file. Decided by the owner on 2026-11-22 (see [../decisions.md](../decisions.md) § "ADR-008: Catalogue-Driven Multi-Entity Read Repositories").

No canonical example exists yet. The first file written under this exception becomes it.

### When it applies

All of these must be true:

- One repository reads the records of many entity types for one company, for a whole-tenant job such as an export, a migration or an audit.
- A catalogue of entity types in code drives the reads: the job walks the catalogue and reads each type in turn.
- The job runs in a queue worker or a scheduled job, not on a request path.

It does not apply to:

- a read of one or two entity types. Use their repositories.
- anything on a request path.
- any read across companies. That is "Exception: cross-tenant administrative read repository" above.
- writes of any kind. Those go in a separate file under "Exception: catalogue-driven multi-entity write repository" below.

### Why the normal path is wrong here

- `readOne()`/`readMany()` need one serialiser and one descriptor per call. A job that reads every type in a catalogue would need a repository per type and still could not read the edges between them in one pass.
- The entity mapper truncates integers of 2^31 or more. A whole-tenant copy must keep every stored value as it is.
- The job runs in a worker, where CLS may not carry the company. `buildDefaultMatch()` and `initQuery()` take the company from CLS, so the scope must be passed in explicitly.

### Requirements

1. The file is named `*.reader.repository.ts`.
2. The first line is exactly:

   ```typescript
   // nja-lint-ignore-file: catalogue-driven multi-entity read repository.
   ```

   followed by a rationale comment that says which job uses the file, why the per-entity path cannot serve it, and which labels it reads through each of the other scope shapes of requirement 4 (shared reference rows, company id property, referenced user lookup, taken-id check), listed by label under each shape.
3. The file only reads. It never writes, not even a status or a timestamp.
4. Every query is scoped to one company by an explicit `companyId` parameter the caller passes, bound as `MATCH (company:Company {id: $companyId})`. Never read the company from CLS. The scope shapes come from the catalogue: a direct edge from the record to the company, the company node itself, or a path through a parent that has the direct edge. A query with no company scope is allowed only for shared reference rows (rows no company owns), and only for the labels the rationale comment lists by name.

   Three more scope shapes are allowed, each only for the labels the rationale comment lists by name under that shape (decided by the owner on 2026-11-22):

   - **Company id property.** A label that stores the company as a property and has no edge to it (an audit log, for example) is scoped by that property: `MATCH (n:AuditLog) WHERE n.company_id = $companyId`. The property name comes from the catalogue. Never use this shape for a label that has an edge to the company.
   - **Referenced user lookup.** A read of `User` rows by id, with no company scope, for users that the company's records point at but who are not members of the company (someone who left it, for example). The ids are a parameter and come only from rows this file already read under a company scope in the same job, never from request input. The read returns the display fields the job needs (name, email) and never a password, token or other credential.
   - **Taken-id check.** A job that writes records with ids it was given (an import, for example) must know whether an id, or a user email, is already used anywhere on the installation. That read has no company scope. It returns, for each id or email asked, only whether it is taken and by which kind of holder: the job's own company, another company, or a shared reference row. It never returns a property, a name or the id of the other company. The ids and emails are parameters.
5. Everything that changes the query text (a label, a relationship type, a property name, a direction) comes from a typed constant catalogue in code, never from request input. Values are always parameters.
6. Rows go through `Neo4jService.readScalars()` only. Never `this.neo4j.read(...)` with hand-mapped records, and never `.records`.
7. Pages use an ordered key, not `{CURSOR}`: `{CURSOR}` belongs to `initQuery()`, which this file does not use. The page is `WHERE n.id > $afterId ORDER BY n.id LIMIT $limit`, with `afterId` and `limit` as parameters. This is the one place a manual `LIMIT` is allowed. `SKIP` is still forbidden.
8. No controller reads through it. A job or engine service calls it, and the endpoints that start the job carry their own role checks.
9. The class does not need to extend `AbstractRepository` (CRITICAL RULE 5): the base class serves one descriptor and reads the company from CLS. It is an `@Injectable()` class that takes `Neo4jService`.

```typescript
// export.reader.repository.ts (shape only)
async readPage(params: { entry: CatalogueEntry; companyId: string; afterId: string | null; limit: number }) {
  return this.neo4j.readScalars({
    query: `
      MATCH (company:Company {id: $companyId})
      MATCH (n:${params.entry.label})-[:${params.entry.companyEdge}]->(company)
      WHERE $afterId IS NULL OR n.id > $afterId
      WITH n ORDER BY n.id LIMIT $limit
      RETURN n.id AS id, properties(n) AS properties
    `,
    queryParams: { companyId: params.companyId, afterId: params.afterId, limit: params.limit },
    map: (row) => ({ id: String(row.id), properties: row.properties }),
  });
}
```

`params.entry` is an entry of the catalogue constant, so the interpolated label and relationship type are code, not input.

The marker lifts two lint rules for these files: `manual-query-no-company-scope` (the file has an inline `MATCH (` and, by design, no `buildDefaultMatch()`) and `raw-neo4j-query` (every `.neo4j.readScalars(` call is one). `raw-neo4j-records` and `manual-pagination` stay on, so `.records` and `SKIP` still block.

A repository that misses any requirement is not covered by this exception, and every rule above applies to it in full.

---

## Exception: catalogue-driven multi-entity write repository

<!-- nja-lint-exception: "catalogue-driven multi-entity write repository" files=*.writer.repository.ts rules=raw-neo4j-query,manual-query-no-company-scope -->

This is the third allowed file-level exception, next to the two read exceptions above. It lifts CRITICAL RULES 4 and 5 for one kind of file. Nothing else lifts them for a whole file. Decided by the owner on 2026-11-22 (see [../decisions.md](../decisions.md) § "ADR-009: Catalogue-Driven Multi-Entity Write Repositories").

No canonical example exists yet. The first file written under this exception becomes it.

### When it applies

All of these must be true:

- One repository writes the records of many entity types into one company, for a whole-tenant job such as an import or a migration.
- A catalogue of entity types in code drives the writes: the job walks the catalogue and writes each type in turn.
- The job runs in a queue worker or a scheduled job, not on a request path.

It does not apply to:

- a write of one or two entity types. Use their repositories.
- anything on a request path.
- any write across companies, or to a row no company owns. The one exception is the id-only placeholder of requirement 15.
- reads. Those stay in the job's `*.reader.repository.ts`, under "Exception: catalogue-driven multi-entity read repository" above.

### Why the normal path is wrong here

- `create`/`put`/`patch` serve one descriptor per repository and run the entity's side effects around the write (default children, numbering, queued work, notifications). A whole-tenant copy must write the stored values as they are and start nothing.
- The generic writers set the dates and the author from the request. A copy keeps the dates and the authors it was given.
- The job runs in a worker, where CLS may not carry the company. `initQuery()` and the generic writers take the company from CLS, so the scope must be passed in explicitly.

### Requirements

1. The file is named `*.writer.repository.ts`.
2. The first line is exactly:

   ```typescript
   // nja-lint-ignore-file: catalogue-driven multi-entity write repository.
   ```

   followed by a rationale comment that says which job uses the file, why the per-entity path cannot serve it, and which labels it writes under requirement 4's company id property, links to under requirement 6's shared reference rows, creates under requirement 9, and creates as placeholders under requirement 15, listed by label under each.
3. Every query is bound to one company by an explicit `companyId` parameter the caller passes, bound as `MATCH (company:Company {id: $companyId})`. Never read the company from CLS.
4. Every node the file creates is tied to that company in the same query: by its edge to the company, by the edge to a parent that was matched inside the company in that query, or, only for the labels the rationale lists by name, by the company id property (set from `$companyId`, never from the data being written).
5. A node is updated only after the query matched it inside that company, through the scope shape the catalogue gives for its label. A node of another company and a shared reference row are never changed.
6. A link is written only when both ends were matched in the query: each end inside that company, or, for the other end only, a shared reference row of a label the rationale lists by name. An end that does not match writes nothing.
7. Everything that changes the query text (a label, a relationship type, a property name, a direction) comes from a typed constant catalogue in code, never from the data being written and never from request input. Values are always parameters. A `"date"` or `"datetime"` property is cast from the catalogue's type (CRITICAL RULE 7).
8. The file never deletes a node. It removes a link only for a to-one link the catalogue declares, in one of two cases: to replace it, in the same query that writes the new one; or to clear it, when the data being written says the link was cleared (decided by the owner on 2026-11-23). It never removes a to-many link.
9. It creates a `User` only as a deleted user with no password, no role and no membership, and never changes an existing `User`.
10. It reads nothing beyond what a write needs to match its own targets. Whether an id or an email is already taken on the installation is asked through the reader's taken-id check, before the write.
11. Writes go through `Neo4jService.writeOne()` with no serialiser, or through `Neo4jService.executeInTransaction()` when several statements must commit together. Records go in batches, as an `UNWIND` over a parameter. The file never reads `.records`; what the job must know about the result it reads through the reader.
12. No controller writes through it. A job or engine service calls it, and the endpoints that start the job carry their own role checks.
13. It triggers nothing: no service, queue, event or hook of the entities it writes. The job that calls it invalidates the response cache for every type it wrote when it stops writing.
14. The class does not extend `AbstractRepository` (CRITICAL RULE 5): the base class serves one descriptor and reads the company from CLS. It is an `@Injectable()` class that takes `Neo4jService`.
15. **Shared reference placeholders** (decided by the owner on 2026-11-23). When the application itself keeps id-only placeholders of rows that live in another system (a corpus record, for example), the file may create one so that a link of requirement 6 has its other end. Only for the labels the rationale comment lists by name under "placeholders". The write is a `MERGE` on the id, sets the marker label and the creation dates the application's own placeholder write sets, and no other property, except a text property when the application's own placeholder for that label holds one. It never changes a placeholder that exists. This is the only query of the file that is not bound to the company (requirement 3) and the only node it creates that no company owns (requirement 4).

```typescript
// import.writer.repository.ts (shape only)
async addRecords(params: { entry: CatalogueEntry; companyId: string; rows: { id: string; properties: Record<string, unknown> }[] }) {
  await this.neo4j.writeOne({
    query: `
      MATCH (company:Company {id: $companyId})
      UNWIND $rows AS row
      MERGE (n:${params.entry.label} {id: row.id})
        ON CREATE SET n += row.properties
      MERGE (n)-[:${params.entry.companyEdge}]->(company)
    `,
    queryParams: { companyId: params.companyId, rows: params.rows },
  });
}
```

`params.entry` is an entry of the catalogue constant, so the interpolated label and relationship type are code, not input. The job calls this only for ids the reader's taken-id check reported as free, so the `MERGE` never binds a node of another company. `row.properties` holds only the property names the catalogue lists for the label.

The marker lifts two lint rules for these files: `manual-query-no-company-scope` (the file has an inline `MATCH (` and, by design, no `buildDefaultMatch()`) and `raw-neo4j-query`. `raw-neo4j-records` and `manual-pagination` stay on, so `.records` and `SKIP` still block.

A repository that misses any requirement is not covered by this exception, and every rule above applies to it in full.

---

## Scalar rows: `readScalars()`

Use it when a query returns no node: counts, sums, distinct values, buckets. `readOne()`/`readMany()` cannot map those rows, because the entity factory expects nodes. Added by the owner on 2026-11-09 (see [../decisions.md](../decisions.md) § "ADR-007").

```typescript
export type Neo4jScalarRow = Record<string, string | number | boolean | null | string[] | number[] | Neo4jScalarRow>;

Neo4jService.readScalars<T>(params: {
  query: string;
  queryParams?: Record<string, unknown>;
  map: (row: Neo4jScalarRow) => T;
}): Promise<T[]>
```

- Each record becomes a plain object. Driver integers become `number`, temporal values become ISO strings (a date is `YYYY-MM-DD`), nested lists and maps are converted the same way.
- It never replaces `readOne()`/`readMany()`. A query that returns a node still goes through them with a serialiser.
- It applies no company scope and does not call `initQuery()`: the query runs exactly as given. A query on company-scoped labels is seeded with `initQuery()` and starts from `buildDefaultMatch()` (CRITICAL RULE 4); pass the seed's `query` and `queryParams` to `readScalars()`. `buildDefaultMatch()` needs the `$companyId` parameter and the `company` alias that `initQuery()` binds. Without them the query fails on the missing parameter, or the company predicate matches any company. The linter treats `.neo4j.readScalars(` like any raw query: a file with an inline `MATCH (` and no `buildDefaultMatch()` is `manual-query-no-company-scope`.
- Cross-tenant admin reports still follow "Exception: cross-tenant administrative read repository" above.
- A whole-tenant job that reads many entity types for one company follows "Exception: catalogue-driven multi-entity read repository" above. There `readScalars()` also reads rows that stand for nodes, as property maps, and the company scope is an explicit `$companyId` match instead of `buildDefaultMatch()`.

```typescript
// Count the caller's galleries by status.
async countByStatus(): Promise<{ status: string; total: number }[]> {
  const query = this.neo4j.initQuery({ serialiser: GalleryDescriptor.model });
  query.query += `
    ${this.buildDefaultMatch()}
    RETURN ${galleryMeta.nodeName}.status AS status, count(${galleryMeta.nodeName}) AS total
  `;
  return this.neo4j.readScalars({
    query: query.query,
    queryParams: query.queryParams,
    map: (row) => ({ status: String(row.status), total: Number(row.total) }),
  });
}
```

---

## Scalar write results: `writeScalars()`

Use it for a write whose caller needs only a scalar back: whether a guarded write landed, the id it touched, a new counter value. It is the write twin of `readScalars()`. Added by the owner on 2026-12-02 (see [../decisions.md](../decisions.md) § "ADR-010").

```typescript
Neo4jService.writeScalars<T>(params: {
  query: string;
  queryParams?: Record<string, unknown>;
  map: (row: Neo4jScalarRow) => T;
}): Promise<T[]>
```

Why not `writeOne()`: it needs a serialiser and a full `buildReturnStatement()`. The return statement's required matches (the author, the owning company, a to-one link) can match nothing for a node the write just changed, so the row is dropped and the caller reads "nothing written" for a write that committed. A guarded write (the queue worker's failure write, a status move that only fires from given statuses) must know for certain whether it landed.

- The rows are converted exactly as in `readScalars()`: driver integers become `number`, temporal values become ISO strings.
- Same scope rule as `readScalars()`: it applies no company scope and does not call `initQuery()`. Seed with `initQuery({ serialiser })`, start from `buildDefaultMatch()` (CRITICAL RULE 4), append the write, and pass the seed's `query` and `queryParams`. The linter treats `.neo4j.writeScalars(` like any raw query.
- Return scalars only: the node id, a count, a flag. Never return a node or its property map to stand in for the entity. A caller that needs the entity uses `writeOne()` with `buildReturnStatement()`, or reads it with `readOne()` after the write.
- Every other write rule holds: parameters only, date and datetime casts (CRITICAL RULE 7), and in a queue worker the run token and lock-then-check order of [07-queue-workers.md](07-queue-workers.md) § "The guarded transition".
- An empty result means the write matched nothing and changed nothing. The caller decides from it (skip the broadcast, report "not claimed").

```typescript
// Fail the session's recap only while it is still in progress. Returns whether the write landed.
async markFailedIfInProgress(params: { id: string; from: string[]; reason: string }): Promise<boolean> {
  const query = this.neo4j.initQuery({ serialiser: SessionDescriptor.model });
  query.queryParams = { ...query.queryParams, searchValue: params.id, from: params.from, failed: "failed", reason: params.reason };
  query.query += `
    ${this.buildDefaultMatch({ searchField: "id" })}
    SET ${sessionMeta.nodeName}.failLock = datetime()
    WITH ${sessionMeta.nodeName}
    WHERE ${sessionMeta.nodeName}.recapStatus IN $from
    SET ${sessionMeta.nodeName}.recapStatus = $failed, ${sessionMeta.nodeName}.recapFailureReason = $reason
    RETURN ${sessionMeta.nodeName}.id AS id
  `;
  const rows = await this.neo4j.writeScalars({
    query: query.query,
    queryParams: query.queryParams,
    map: (row) => String(row.id),
  });
  return rows.length > 0;
}
```

---

**Next**: See [04-services.md](./04-services.md) for business logic patterns
