---
id: backend-04-services
title: "Backend: Services"
applies_to: backend
layer: service
depends_on:
  - backend-03-repositories
source_files:
  - "apps/api/src/features/*/services/*.ts"
  - "packages/nestjs-neo4jsonapi/src/core/AbstractService.ts"
related_docs:
  - backend-05-controllers
  - backend-template
enforcement: critical
last_updated: "2026-12-31"
---

# Backend: Services

## Contents

- WHEN TO USE
- CRITICAL RULES
- DECISION MATRIX
- COMMON MISTAKES
- RELATED FILES
- Service Pattern
- List Filters and Sorts
- Custom Method Patterns
- Error Handling

---

## WHEN TO USE
Read this file when:
- Creating a new service
- Adding custom business logic methods
- Understanding inherited CRUD methods
- Exposing repository custom queries

---

## CRITICAL RULES

1. **Use inherited methods for CRUD** - `find`, `findById`, `createFromDTO`, `putFromDTO`, `delete` are inherited.
2. **Add custom methods when repository has custom queries** - Service exposes repository methods to controller.
3. **ALWAYS extend `AbstractService`** - Get JSON:API response building for free.
4. **Return JSON:API responses** - Use `jsonApiService.buildSingle()` or `buildList()`.
5. **Declare the document type** - A method returning `buildSingle()` (or an inherited single method such as `createFromDTO()`) declares `Promise<JsonApiSingleDocument>`; one returning `buildList()` declares `Promise<JsonApiListDocument>`. Both come from `@carlonicora/nestjs-neo4jsonapi` (6.0.0 and later). Never `Promise<any>`, never `Promise<JsonApiDataInterface>`: that is the serialiser builder type. `buildSingle()` / `buildList()` themselves still return `any`, so `tsc` does not catch a list declared as single. Match the declaration to the call.

---

## DECISION MATRIX

### When to Add Custom Service Methods

| Question | Answer |
|----------|--------|
| Does repository have a custom query method? | **Yes** - Create matching service method |
| Is it standard CRUD (find, create, update, delete)? | **No** - Use inherited methods |
| Need to combine multiple repository calls? | **Yes** - Create service method |
| Need business logic before/after repository call? | **Yes** - Create service method |

### Inherited Methods Reference

| Method | Purpose | Parameters |
|--------|---------|------------|
| `find()` | List entities with pagination | `{ query, term?, fetchAll?, sort?, listFilters? }` |
| `findById()` | Get single entity by ID | `{ id }` |
| `parseListSort()` (protected) | Validate a JSON:API `sort` for a custom list method that applies the declared `listSorts`; 400 for any other name (see "List Filters and Sorts") | `(sort?, { relationship? })` → `Promise<SortCriterion[] \| undefined>` |
| `parseSort()` (protected) | The same without `listSorts`: `sortable` fields and the names in `allow` only | `(sort?, allow?)` → `SortCriterion[] \| undefined` |
| `findByRelated()` | Get entities by relationship | `{ relationship, id, query, sort?, listFilters?, ... }` |
| `createFromDTO()` | Create entity from DTO | `{ data: JsonApiDTOData }` |
| `putFromDTO()` | Full update entity | `{ data: JsonApiDTOData }` |
| `patchFromDTO()` | Partial update entity | `{ data: JsonApiDTOData }` |
| `delete()` | Delete entity | `{ id }` |

---

## COMMON MISTAKES

- Writing custom methods for standard CRUD operations
- Forgetting to use `JsonApiPaginator` for list responses
- Not using `jsonApiService.buildSingle/buildList` for responses
- Declaring a document-returning method `Promise<any>` or `Promise<JsonApiDataInterface>`
- Bypassing repository and calling Neo4j directly

---

## RELATED FILES

| File | When to read |
|------|--------------|
| [03-repositories.md](03-repositories.md) | Repository custom methods to expose |
| [05-controllers.md](05-controllers.md) | Controllers call service methods |
| [template.md](template.md) | Copy-paste ready code |

---

## Service Pattern

```typescript
// gallery.service.ts
import {
  AbstractService,
  JsonApiListDocument,
  JsonApiPaginator,
  JsonApiService,
} from "@carlonicora/nestjs-neo4jsonapi";
import { Injectable } from "@nestjs/common";
import { ClsService } from "nestjs-cls";
import { Gallery, GalleryDescriptor } from "../entities/gallery";
import { GalleryRepository } from "../repositories/gallery.repository";

@Injectable()
export class GalleryService extends AbstractService<Gallery, typeof GalleryDescriptor.relationships> {
  protected readonly descriptor = GalleryDescriptor;

  constructor(
    jsonApiService: JsonApiService,
    private readonly galleryRepository: GalleryRepository,
    clsService: ClsService,
  ) {
    super(jsonApiService, galleryRepository, clsService, GalleryDescriptor.model);
  }

  // Inherited methods available:
  // - find({ query, term?, fetchAll?, sort?, listFilters? })
  // - findById({ id })
  // - findByRelated({ relationship, id, query, term?, fetchAll?, sort?, listFilters? })
  // - createFromDTO({ data: JsonApiDTOData })
  // - putFromDTO({ data: JsonApiDTOData })
  // - patchFromDTO({ data: JsonApiDTOData })
  // - delete({ id })

  /**
   * Custom business logic: Find galleries pending review
   * Exposes the repository's findPendingReviews method
   */
  async findPendingReviews(params: { query: any }): Promise<JsonApiListDocument> {
    const paginator = new JsonApiPaginator(params.query);
    const data = await this.galleryRepository.findPendingReviews({
      cursor: paginator.generateCursor(),
    });
    return this.jsonApiService.buildList(GalleryDescriptor.model, data, paginator);
  }
}
```

---

## List Filters and Sorts

`find` and `findByRelated` accept the filters and the extra sort names that the service declares. A request value never becomes Cypher text: it is checked against the declaration and bound as a parameter.

```typescript
import { ListFilterDefinitions, ListPathStep, ListSortRules } from "@carlonicora/nestjs-neo4jsonapi";

const OWNER_PATH: readonly ListPathStep[] = [
  { relationship: "CREATED", direction: "in", label: ownerMeta.labelName },
];
const GALLERY_STATUSES = ["draft", "published", "archived"] as const;

// in GalleryService
protected override readonly listFilters: ListFilterDefinitions = {
  owner: { kind: "record", path: OWNER_PATH },
  status: { kind: "values", field: "status", values: GALLERY_STATUSES },
  period: { kind: "period", field: "createdAt" },
};

protected override readonly listSorts: ListSortRules = {
  owner: { kind: "related", path: OWNER_PATH, property: "name" },
  status: { kind: "rank", field: "status", values: GALLERY_STATUSES },
};
```

A path is one or more hops from the listed record. `direction` is read from the record the hop starts at and defaults to `"out"`.

### Filters

A request sends `?filter[status]=draft,published&filter[owner]=<id>`. A record must match every filter sent.

| Filter kind | Declares | The request sends |
|-------------|----------|-------------------|
| `values` | `field`, `values` | One or more of `values`; the record matches any of them |
| `boolean` | `field`, `empty?` | `true` or `false`. `empty` is what a missing value counts as; without it a missing value never matches |
| `record` | `path` | 1 to 50 ids of the record at the end of the path |
| `period` | `field`, or `start` and `end` | `<from>,<to>` as `YYYY-MM-DD`, both included. With `start` and `end`, records that overlap the period match. The fields must be `date` or `datetime` (UTC days) |
| `condition` | `conditions`: name → function from the node alias to a Cypher boolean | Exactly one name. The Cypher may use `$currentUserId` and no other parameter |

- Filters apply **only when the controller passes `listFilters: true`**: `this.crud.findAll(reply, { query, search, fetchAll, sort, listFilters: true })`, and the same on `this.relationships.findByRelated`. Without it, or when the service declares none, `filter[...]` is ignored without an error.
- When they apply, an unknown name, a value the declaration does not accept, an empty value or a repeated key gets a 400 (`Invalid filter`).
- The web list declares its filters with `useListFilters`, passes them to `useDataListRetriever({ filters })`, and its service method sends them with `endpoint.addListFilter(params.filter)`. The filter names must match the ones declared here.

### Sorts

`listSorts` adds sort names to the descriptor's `sortable` fields. It needs no flag from the controller beyond passing `sort`. A rule wins over a field of the same name.

| Sort kind | Declares | Sorts by |
|-----------|----------|----------|
| `related` | `path`, `property` | A text of a linked record, ignoring case |
| `firstRelated` | `paths`, `property` | The same over several paths: the first that leads to a value wins |
| `relatedKeys` | `path`, `keys` (`step`, `property`, `type`) | Several values of the records along one path, compared in order. The first key must be a string |
| `edge` | `path` (one hop), `property`, `type?`, `relatedBy?` | A property of the relationship itself. With `relatedBy`, only the link to the record the list is shown for counts, and only `findByRelated` on that relationship accepts the name |
| `rank` | `field`, `values` | The position of the field's value in `values`; any other value counts as empty |
| `boolean` | `field`, `first`, `empty` | A yes/no field: `first` comes first when ascending, `empty` is what a missing value counts as |

- Once a service declares `listSorts`, **records without a value come last in both directions**, for its own `sortable` fields too.
- A name that is neither declared, `sortable`, `createdAt` nor `updatedAt` gets a 400 (`Invalid sort`). So do a repeated name, more than five names, and a `restrictedTo` field (or a rule that reads one) when the reader may not read its module.

### In a custom list method

`find` and `findByRelated` do all of this themselves. A custom list method calls the same helpers:

```typescript
async findDrafts(params: { query: any; term?: string; sort?: string }): Promise<JsonApiListDocument> {
  const orderByFields = await this.parseListSort(params.sort);
  const filterWhere = this.declaredFilterCondition(params.query);
  const paginator = new JsonApiPaginator(params.query);

  const data = await this.galleryRepository.find({
    term: params.term,
    orderByFields,
    ...this.declaredSortExpressions(orderByFields),
    extraWhere: this.joinConditions(
      { clause: `${galleryMeta.nodeName}.status = $draftStatus`, params: { draftStatus: "draft" } },
      filterWhere,
    ),
    cursor: paginator.generateCursor(),
  });
  return this.jsonApiService.buildList(GalleryDescriptor.model, data, paginator);
}
```

| | `parseListSort` | `parseSort` |
|---|---|---|
| Call | `await`, `(sort?, { relationship? })` | Synchronous, `(sort?, allow?)` |
| `listSorts` names | Accepted | Refused unless named in `allow`; a rule that has `relatedBy` or reads a `restrictedTo` field is refused even then |
| `restrictedTo` field | Accepted when the reader may read its module | Refused to everybody unless named in `allow` |
| Use it when | The service declares `listSorts`, or the list sorts by a `restrictedTo` field | The list sorts by `sortable` fields only, or by keys its own query computes, named in `allow` |

- `parseListSort` only validates. Always pass `declaredSortExpressions(orderByFields)` on with it: without the expressions the query orders by a property called `owner`, which does not exist.
- A list read through one relationship passes `{ relationship }`, or a rule with `relatedBy` is refused. That rule also reads `$relatedIds`, which `findByRelated` in the repository binds.
- A repository method with its own query takes the expressions as a parameter: see [03-repositories.md](03-repositories.md) § "List Order".

---

## Custom Method Patterns

### Exposing a Repository Custom Query

```typescript
import { JsonApiListDocument, JsonApiPaginator } from "@carlonicora/nestjs-neo4jsonapi";

/**
 * When repository has a custom query, create matching service method
 */
async findPendingReviews(params: { query: any }): Promise<JsonApiListDocument> {
  // 1. Create paginator from query params
  const paginator = new JsonApiPaginator(params.query);

  // 2. Call repository method with cursor
  const data = await this.galleryRepository.findPendingReviews({
    cursor: paginator.generateCursor(),
  });

  // 3. Build JSON:API list response
  return this.jsonApiService.buildList(GalleryDescriptor.model, data, paginator);
}
```

### Business Logic Before Repository Call

```typescript
import { JsonApiDTOData, JsonApiSingleDocument } from "@carlonicora/nestjs-neo4jsonapi";

/**
 * Validate or transform before persisting
 */
async createGalleryWithDefaults(params: { data: JsonApiDTOData }): Promise<JsonApiSingleDocument> {
  // Business logic: set defaults, validate, etc.
  if (!params.data.attributes.description) {
    params.data.attributes.description = "Default description";
  }

  // Use inherited method
  return this.createFromDTO({ data: params.data });
}
```

### Combining Multiple Repository Calls

```typescript
/**
 * Orchestrate multiple operations
 */
async archiveGalleryWithPhotos(params: { id: string }): Promise<void> {
  // Get gallery
  const gallery = await this.galleryRepository.findById({ id: params.id });

  // Archive all photos (call another repository)
  await this.photographRepository.archiveByGallery({ galleryId: params.id });

  // Archive gallery
  await this.galleryRepository.archive({ id: params.id });
}
```

### Check access before a side effect

On a label with a scoped RBAC path, a method that adds a queue job, sends a message or calls an outside service before its write checks the record first. `assertRecordAccess` answers 403 for a record outside the caller's path and 404 for one that does not exist. It returns at once when no path applies to the caller. The write that follows still goes through `withRecordAccess` in the repository (see [03-repositories.md](03-repositories.md) § "Scoped RBAC paths").

```typescript
async requestExport(params: { id: string }): Promise<void> {
  // 1. Refuse before the job is queued
  await this.galleryRepository.assertRecordAccess({ ids: [params.id], action: "update" });

  // 2. The side effect
  await this.exportQueue.add("export", { galleryId: params.id });

  // 3. The write, through withRecordAccess in the repository
  await this.galleryRepository.markExportRequested({ id: params.id });
}
```

`assertRecordAccess` at entry is also the whole check in two named cases: a write made by another label's repository, and a system side effect of an action already checked. Both are in [03-repositories.md](03-repositories.md) § "Access checked before another repository's write". A service that runs a write in `securityService.runAsSystem()` because of an `@Roles` gate follows [03-repositories.md](03-repositories.md) § "System work", which says when it is allowed.

---

## Error Handling

Services should:
- Let repository `NotFoundException` propagate
- Throw business logic errors (e.g., `BadRequestException`)
- Use framework exception classes from `@nestjs/common`

```typescript
async findPendingReviews(params: { query: any }): Promise<JsonApiListDocument> {
  const data = await this.galleryRepository.findPendingReviews({
    cursor: paginator.generateCursor(),
  });

  // Business logic validation
  if (data.length === 0) {
    // This is fine - return empty list
  }

  return this.jsonApiService.buildList(GalleryDescriptor.model, data, paginator);
}
```

---

**Next**: See [05-controllers.md](./05-controllers.md) for HTTP handler patterns
