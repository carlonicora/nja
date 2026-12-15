---
id: decisions
title: "Architecture Decision Records"
applies_to: both
layer: meta
depends_on:
  - core-principles
source_files: []
related_docs:
  - core-principles
  - anti-patterns
enforcement: recommended
last_updated: "2026-12-15"
---

# Architecture Decision Records

## Contents

- Decision Template
- ADR-011: Exceptions to the Scoped RBAC Path Rules
- ADR-010: Scalar Write Results
- ADR-009: Catalogue-Driven Multi-Entity Write Repositories
- ADR-008: Catalogue-Driven Multi-Entity Read Repositories
- ADR-007: Cross-Tenant Administrative Read Repositories
- ADR-006: Tenancy Declaration for Unscoped Entities
- ADR-005: RBAC via Neo4j Relationship Patterns
- ADR-004: JSON:API as API Protocol
- ADR-003: Neo4j as Primary Database
- ADR-002: pnpm Monorepo with Shared Libraries
- ADR-001: NestJS + Next.js Stack

> Record WHY you chose X over Y. Future-you (and future-Claude) will thank you.
> New decisions are added at the top. Use the template below.

---

## Decision Template

```markdown
## ADR-XXX: [Title]

**Date:** YYYY-MM-DD
**Status:** Accepted | Superseded by ADR-XXX | Deprecated

### Context
What is the issue or situation that motivated this decision?

### Decision
What is the change we're making?

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| Option A | ... | ... |
| Option B | ... | ... |

### Consequences
What are the positive and negative results of this decision?
```

---

## ADR-011: Exceptions to the Scoped RBAC Path Rules

**Date:** 2026-12-15
**Status:** Accepted

### Context
Five kinds of code break a written path rule on purpose. Without a written exception, every audit flags them.

### Decision
Each is a narrow exception with its reason. Nothing else is covered.

1. `RbacPermissionRepository.findRoleIdsForUser` writes its company predicate by hand. Role loading runs before roles exist and is not an entity read. See [backend/03-repositories.md](backend/03-repositories.md) § "Named method exceptions to CRITICAL RULE 4".
2. `UserRepository.findManyByCompany` starts from the URL's company, so a platform administrator can list another company. The controller refuses other companies to anyone else, and the User read rule still applies. Same section.
3. `skipRule` on `buildDescriptorMatch` is allowed for integrity checks that must see records the caller's path hides and for system reads. Never for a read returned to the caller. See [backend/03-repositories.md](backend/03-repositories.md) § "Skipping the rule: `skipRule`".
4. A write whose only check is an explicit `@Roles(...)` may run under `runAsSystem()` when the role must reach records its path does not. See [backend/03-repositories.md](backend/03-repositories.md) § "System work".
5. `assertRecordAccess` at service entry is the whole check when another label's repository makes the write, or when the write is a system side effect of an action already checked. See [backend/03-repositories.md](backend/03-repositories.md) § "Access checked before another repository's write".

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| Narrow written exceptions (chosen) | Audits stop flagging deliberate code; the limits are written down | Five more cases an auditor must know |
| Rewrite each to the standard form | No exceptions | Role loading has no rules yet; an admin listing and an integrity count need records the path hides; a gated role would lose an ability; another label's repository has no `withRecordAccess` for the record |
| Leave them unlisted | Nothing to write | Every audit flags them again |

### Consequences
- An audit does not flag code that meets one of the five
- Code that only looks like them is not covered and is a finding

---

## ADR-010: Scalar Write Results

**Date:** 2026-12-02
**Status:** Accepted

### Context
Guarded writes (a queue worker's failure write, a status move allowed only from given statuses) must know whether they landed: the caller skips its broadcast or reports "not claimed" when nothing changed. `writeOne()` needs a serialiser and a full `buildReturnStatement()`, whose required matches can match nothing for the node just written, so the row is dropped and a committed write reads as "nothing written". The library already exposed `Neo4jService.writeScalars()` for this, used in several repositories, but the skill did not document it, so audits flagged every use.

### Decision
`Neo4jService.writeScalars()` is the documented way to run a write whose caller needs only scalars back (the id touched, a count, a flag). It is the write twin of `readScalars()` (ADR-007's scalar rows): the query is seeded with `initQuery({ serialiser })` and starts from `buildDefaultMatch()`, it returns scalars only, never a node standing in for the entity. The rules live in [backend/03-repositories.md](backend/03-repositories.md) § "Scalar write results: `writeScalars()`".

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| `writeScalars()` with the `readScalars()` scope rules (chosen) | The caller learns exactly whether the write landed; same scope and lint rules as reads | One more raw-query entry point to watch |
| `writeOne()` with `buildReturnStatement()` | Typed entity back | A required match in the return statement can drop the row of a committed write |
| `write()` and `result.records` | Works | Raw records, forbidden by CRITICAL RULE 2 |

### Consequences
- A repository may call `writeScalars()` for a write that needs only scalars back; an audit does not flag it
- The linter treats `.neo4j.writeScalars(` as a raw query, like `readScalars()`
- A caller that needs the entity still uses `writeOne()` or a `readOne()` after the write

---

## ADR-009: Catalogue-Driven Multi-Entity Write Repositories

**Date:** 2026-11-22
**Status:** Accepted (decided by the owner)

### Context
A whole-tenant job that writes (an import, a migration) puts the records of many entity types into one company, driven by the same catalogue that ADR-008's reader walks. The per-entity writers cannot serve it. They serve one descriptor each, run the entity's side effects around the write (default children, numbering, queued work, notifications), set dates and author from the request, and take the company from CLS, which a worker may not carry. ADR-008 covers reads only, so without a named rule every such job would be blocked by the plan audit or would write around the framework with no stated limits.

### Decision
A third documented file-level exception: a `*.writer.repository.ts` that opens with `// nja-lint-ignore-file: catalogue-driven multi-entity write repository.` and a rationale. Every query is bound to one company by an explicit `$companyId` parameter the caller passes. Every node it creates is tied to that company in the same query; a node is updated only after it was matched inside that company; a link is written only when both ends matched, inside the company or, for the other end, as a shared reference row of a label the rationale lists. Labels, relationship types, property names and directions come from the typed catalogue; values are parameters. It never deletes a node; it removes a link only for a to-one link the catalogue declares, to replace it or to clear it when the data says so (added on 2026-11-23). It may create id-only placeholders of rows that live in another system, for labels the rationale lists, the way the application itself does (added on 2026-11-23). It creates a `User` only as a deleted user without credentials, role or membership, triggers no service, queue, event or hook, and is never called by a controller. Reads stay in the reader; ADR-008's reader gains a third extra scope shape, the taken-id check, which answers only whether an id or a user email is used on the installation and by which kind of holder. The requirements live in [backend/03-repositories.md](backend/03-repositories.md) § "Exception: catalogue-driven multi-entity write repository". With ADR-007 and ADR-008 there are three file-level lint exceptions; no other is allowed.

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| One named write exception with fixed requirements (chosen) | One file holds every raw write of the job; the limits are written down and a linter checks the marker; plans can cite it | The writes skip the per-entity services, so the job must restate each side effect it deliberately leaves out |
| Write each entity type through its own repository and service | No exception needed | One code path per type; every create path fires side effects the job must not trigger; dates and authors are overwritten; the company still comes from CLS |
| Widen ADR-008 to cover writes | One exception instead of two | Read and write limits differ; a file that may write needs stricter rules than one that only reads |

### Consequences
- A plan or audit may cite the exception only for files that meet every requirement
- A job's reads and writes live in two files: `*.reader.repository.ts` and `*.writer.repository.ts`
- A write of one or two entity types, a request-path write and a write across companies are not covered

---

## ADR-008: Catalogue-Driven Multi-Entity Read Repositories

**Date:** 2026-11-22
**Status:** Accepted (decided by the owner)

### Context
Whole-tenant jobs (an export, a migration, an audit) read the records of many entity types for one company, driven by a catalogue of entity types. The per-entity path cannot serve them. `readOne()`/`readMany()` need one serialiser and one descriptor per call. The entity mapper truncates integers of 2^31 or more, so a copy would not keep stored values as they are. The job runs in a worker, where CLS may not carry the company that `buildDefaultMatch()` and `initQuery()` read. Without a named exception, each such job would either break the rules silently or invent its own header, which the linter rejects.

### Decision
A second documented file-level exception: a `*.reader.repository.ts` that opens with `// nja-lint-ignore-file: catalogue-driven multi-entity read repository.` and a rationale. It only reads. Every query is scoped by an explicit `$companyId` parameter the caller passes; reads of shared reference rows without a company scope are allowed only for labels the rationale lists by name. Two more scope shapes, added on 2026-11-22, are allowed for labels the rationale lists under them: a company id property on a label with no edge to the company, and a lookup of `User` rows by ids taken from rows already read under a company scope. Labels, relationship types, property names and directions come from a typed constant catalogue in code; values are parameters. Rows go through `Neo4jService.readScalars()` only. Pages use an ordered key with `LIMIT`, never `SKIP`. A job or engine service calls it; no controller reads through it. The requirements live in [backend/03-repositories.md](backend/03-repositories.md) § "Exception: catalogue-driven multi-entity read repository". With ADR-007 there were two file-level lint exceptions; ADR-009 added a third, for writes, on 2026-11-22. No other is allowed.

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| One named exception with fixed requirements (chosen) | One file holds every raw read of the job; a linter can check the marker; plans can cite it | Rows lose the serialiser's type mapping; the file is checked by review, not by the framework |
| One repository per entity type through `readMany()` | No exception needed | Dozens of repositories for one job; integers of 2^31 or more are truncated; the company still comes from CLS |
| A per-plan header naming the job | No skill change | The linter blocks an undocumented header; every job would argue its own exception |

### Consequences
- A plan or audit may cite the exception only for files that meet every requirement
- `.records` stays forbidden in these files: `raw-neo4j-records` and `manual-pagination` stay on
- A read of one or two entity types, a request-path read and a cross-company read are not covered

---

## ADR-007: Cross-Tenant Administrative Read Repositories

**Date:** 2026-10-24
**Status:** Accepted (decided by the owner)

### Context
Platform-wide admin reports (analytics, token usage, activation) aggregate across every company and return scalar columns such as counts and sums. `buildDefaultMatch()` and `initQuery()` both scope to the caller's company through CLS, so an administrator who also belongs to a company sees only that company; in the token-usage dashboard this produced empty pages with no error. `readOne()`/`readMany()` cannot map scalar rows. Plans kept copying these files as precedent for ordinary repositories, because no rule said where the exception starts and ends.

### Decision
One documented file-level exception: a `*.admin.repository.ts` that opens with `// nja-lint-ignore-file: cross-tenant administrative read repository.` and a rationale, seeds its queries with a private `_adminQuery()` instead of `initQuery()`, maps scalar rows by hand into typed shapes, and is reached only through routes guarded by `@UseGuards(AdminJwtAuthGuard, JwtAuthGuard)` + `@Roles(RoleId.Administrator)`. Rows that return nodes still use `readMany()`. The requirements live in [backend/03-repositories.md](backend/03-repositories.md) § "Exception: cross-tenant administrative read repository". No other file-level lint exception is allowed, except the two that ADR-008 and ADR-009 added on 2026-11-22 (§ "Exception: catalogue-driven multi-entity read repository" and § "Exception: catalogue-driven multi-entity write repository").

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| One named exception with fixed requirements (chosen) | Matches the existing working files; a linter can check the marker; plans can cite it | Hand-mapped rows lose the serialiser's type mapping |
| Framework support for scalar rows in `readMany()` | No exception needed | Library change; CLS scoping in `initQuery()` still needs a bypass. Scalar-row support now exists as `Neo4jService.readScalars()` (owner, 2026-11-09), see [backend/03-repositories.md](backend/03-repositories.md) § "Scalar rows: `readScalars()`". It applies no company scope, so cross-tenant reports still use this exception |
| No exception, rewrite admin reports | Single rule | Reports would need node-shaped results they do not have |

### Consequences
- A plan or audit may cite the exception only for files that meet every requirement
- Existing code that maps `result.records` outside this exception is a violation, not precedent

---

## ADR-006: Tenancy Declaration for Unscoped Entities

**Date:** 2026-10-15
**Status:** Accepted

### Context
`isCompanyScoped: false` removes the company predicate from every read. Entities that also carry a `description` are listed by the graph catalog and reachable through the assistant and the MCP tools. In one app, 48 such descriptors (companies, activity logs, research messages, portal records…) were readable across tenants through `search_entities`, and nothing in the framework distinguished "shared reference data" from "tenant data whose company is one hop away" from "never expose this".

### Decision
An unscoped described descriptor must declare `tenancy`: `"global"` (shared reference data), `{ via: "<relationship key>" }` (one hop to a company-scoped entity or to the company node; `buildDefaultMatch()` emits the predicate), `"self"` (the company entity), or `"internal"` (never catalogued). `defineEntity` throws without it and `GraphCatalogService.buildCatalog()` refuses an undeclared or mis-targeted type at boot. Module visibility is bound to the token's company (`findModuleIdsForUser(userId, companyId)`), not to the union of the user's companies.

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| Mandatory `tenancy` on unscoped described entities (chosen) | The leak becomes a boot error; one declaration documents the intent; predicate lives in `buildDefaultMatch()` like the company one | Breaking change: every nja app must declare it (apps have 0–80 such descriptors) |
| Catalog-only exclusion of unscoped types | No descriptor changes | HTTP reads stay unscoped; reference data (laws, tariffs) disappears from the assistant |
| Reuse `chat.scope` for tenancy | No new key | `chat.scope` is the domain scope of a chat run and is inert without a scope id; reusing it broke the judgement lookup |
| Per-repository overrides | Local, no framework change | Invisible to the catalog; the next unscoped entity leaks again |

### Consequences
- nestjs-neo4jsonapi 5.0.0 is a major release; every app in the fleet declares `tenancy` on its unscoped described descriptors before bumping
- `"global"` is a statement, not a bypass: tenant data without a company-reaching relationship is `"internal"` until the relationship exists
- `tenancy` covers reads; unscoped entities stay out of `chat.writable` unless their repository guards writes
- Since nestjs-neo4jsonapi 6.6.0 the same declaration also decides what a relationship write may link to: every target id is checked against its label's tenancy (see backend/01-entity-basics.md § "Relationship Writes: the Company Check")
- `via` is single-hop by design; chains are expressed by giving each intermediate entity its own `tenancy`

---

## ADR-005: RBAC via Neo4j Relationship Patterns

**Date:** 2026-02-25
**Status:** In Progress

### Context
The ERP needs role-based access control across all modules. Permissions must be granular (per-module CRUD), auditable, and scoped to companies.

### Decision
Implement RBAC using Neo4j relationship patterns: `(User)-[:HAS_ROLE]->(Role)-[:HAS_PERMISSION]->(Permission)` with dedicated backend and frontend modules.

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| Neo4j relationship RBAC | Native to graph, flexible, audit trail, company-scoped | More complex queries |
| JWT claims-based | Simple, stateless | Hard to revoke, no audit trail, stale on role change |
| External RBAC service (e.g., Casbin) | Separation of concerns | Network hop, added infrastructure, not graph-native |

### Consequences
- Paths enforced in the repository (`buildDefaultMatch()` and the library writes); `false` by the request gate
- All queries already scoped by company; now also by permission
- Role management UI in admin section
- Migration needed to seed default roles and permissions

---

## ADR-004: JSON:API as API Protocol

**Date:** 2024-01-01
**Status:** Accepted

### Context
Needed a standardized API protocol that handles serialization, pagination, relationships, and error formatting consistently across all entities.

### Decision
Use the JSON:API specification with framework-level enforcement via Entity Descriptors (backend) and Model `rehydrate()`/`createJsonApi()` (frontend). Manual JSON:API construction is an anti-pattern.

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| JSON:API | Standard spec, auto-serialization, relationship handling, pagination built-in | Learning curve, verbose payloads |
| REST + custom format | Flexible, familiar | Inconsistent, manual serialization work |
| GraphQL | Flexible queries, typed schema | Different paradigm, over-fetching prevention complexity |

### Consequences
- All entities follow the Descriptor pattern (backend) and Model pattern (frontend)
- Manual JSON:API construction is forbidden (see [anti-patterns.md](anti-patterns.md))
- Framework handles serialization end-to-end via `AbstractService` and `AbstractApiData`
- Pagination is automatic via `{CURSOR}` placeholder

---

## ADR-003: Neo4j as Primary Database

**Date:** 2024-01-01
**Status:** Accepted

### Context
ERP data is highly relational: accounts → persons → locations → opportunities → orders → invoices. Need efficient traversal of complex relationship chains.

### Decision
Use Neo4j graph database with Cypher queries. All data access goes through `AbstractRepository` with automatic company filtering via `buildDefaultMatch()`.

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| Neo4j | Native graph traversal, relationship-first model, company scoping via graph patterns | Cypher learning curve, fewer ORM tools |
| PostgreSQL | Mature, rich ecosystem, JSONB for flexibility | JOINs for deep relationships, complex recursive queries |
| MongoDB | Flexible schema, easy to start | No native relationships, denormalization complexity |

### Consequences
- All data access through `AbstractRepository` — never raw Neo4j driver calls
- Company filtering is automatic and cannot be bypassed (security by default)
- Cypher queries must use parameterized values (never string interpolation)
- Relationship traversal is natural and performant

---

## ADR-002: pnpm Monorepo with Shared Libraries

**Date:** 2024-01-01
**Status:** Accepted

### Context
Frontend and backend share types, constants, and patterns. Need consistent deployment and version management across packages.

### Decision
pnpm workspace monorepo with `apps/` (api, web) and `packages/` (nestjs-neo4jsonapi, nextjs-jsonapi, shared). Both framework libraries are published to npm.

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| pnpm monorepo | Shared deps, atomic commits, workspace protocol | Build complexity, package version management |
| Separate repos | Independent deployment, clear boundaries | Type drift, version mismatches, duplicated code |
| Turborepo | Built-in caching, parallel builds | Additional tooling dependency |

### Consequences
- Changes to shared packages require version bumps
- Both libraries published as `@carlonicora/nestjs-neo4jsonapi` and `@carlonicora/nextjs-jsonapi`
- Single `pnpm test` runs all tests across packages
- Atomic commits ensure frontend and backend stay in sync

---

## ADR-001: NestJS + Next.js Stack

**Date:** 2024-01-01
**Status:** Accepted

### Context
Building an ERP SaaS platform. Need a type-safe backend with dependency injection and a modern frontend with SSR capability.

### Decision
NestJS for backend (TypeScript, DI, modular architecture) and Next.js for frontend (React, SSR, file-based routing). Both use TypeScript for end-to-end type safety.

### Alternatives Considered
| Option | Pros | Cons |
|--------|------|------|
| NestJS + Next.js | Full TypeScript, DI pattern, SSR, rich ecosystems | Two frameworks to maintain |
| Express + React SPA | Simple, widely known | No DI, no SSR, manual type wiring |
| tRPC + Next.js | End-to-end type safety, no serialization | Tight coupling, harder to add non-TS clients |

### Consequences
- Shared TypeScript types across the entire stack
- DI pattern in backend enables clean testing and modularity
- SSR provides initial page load performance
- Component-based frontend with established patterns
