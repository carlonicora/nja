# Post-generation steps & gotchas

The generators scaffold the module files and (unless `--no-register`) wire registration.
They CANNOT do the steps below — do them in order. Step 1 is build-blocking.

## 1. Add the `ModuleId` entry (REQUIRED — build fails without it)

The generated backend module does `import { ModuleId } from "@<scope>/shared"` and calls
`this.graphRegistry.register({ descriptor, moduleId: ModuleId.<Module>, service: this.<module>Service })`.
The module constructor injects the module's own service, the one the AI write tools call for this entity.
If `ModuleId.<Module>` is missing, the backend (and the shared package) **fail to compile**.

- File: `packages/shared/src/const/module.id.ts`
- Add: `<Module>: "<uuid>",` using the **exact same UUID** as the structure JSON `moduleId`.
- Place it under the matching domain comment block.
- The frontend `Modules.<Module>` registry resolves from this same map, so this also unblocks the frontend.

## 2. Seed the Neo4j `(Module)` node (REQUIRED: the app does not start without it)

The generated controller carries `@ModuleACL({ module: ModuleId.<Module> })`. With permission enforcement
on, the API and the worker check every section at startup and stop when one has no `(:Module)` node.

- Add a **new** migration file in `apps/api/src/neo4j.migrations/`, named so it sorts after every existing one.
  Do not extend an old file: a database that has already run it, or a later one, skips it.
- Use `moduleQuery` from `src/neo4j.migrations/queries/migration.queries`, with the same UUID:

```ts
export const migration: MigrationInterface[] = [
  {
    query: moduleQuery,
    queryParams: {
      moduleName: "<Module>",
      moduleId: ModuleId.<Module>,
      featureId: "<the feature the module belongs to, as in the existing seeds>",
      permissions: "[]",
    },
  },
];
```

`permissions: "[]"` is a starting value: the worker applies `permissions.ts` (step 3) after the migrations.

## 3. Grant the permissions, then regenerate RBAC paths (REQUIRED: every route is refused without a grant)

- Add a `[ModuleId.<Module>]` entry to `apps/api/src/rbac/permissions.ts`. Agree with the user who may read
  and write. No role bypasses the table: give the Administrator role its own line if it needs access.
- Build the shared package and the API, then run `pnpm --filter <api-app> generate:rbac-paths`. It rebuilds
  the module-id map and `src/features/rbac/module-relationships.map.ts`, which also types `permissions.ts`.
  The first API build therefore reports that `[ModuleId.<Module>]` "does not exist in type". It still writes
  its output, so run this command next and build again.
- A path in `permissions.ts` is enforced as soon as it is there: reads are filtered and writes outside it
  are refused.
- Keep `@ModuleACL` on any controller you add by hand. A session-guarded write route without it also stops
  the app at startup.

## 4. Complete i18n (if `languages` did not include `"it"`)

The frontend generator only updates the locale files listed in the JSON's `languages`. The repo ships
both `apps/web/messages/en.json` and `it.json`. If you generated with `["en"]` only, the Italian help
keys are absent — add the `features.<module>.*` keys to `it.json`, or regenerate with `["en", "it"]`.
Reuse existing entity-named keys where possible.

## 5. Add the `FeatureIds` entry (only if you set `featureId`)

If the module JSON has `featureId: "X"`, the generated frontend module factory references
`FeatureIds.X`. Confirm `FeatureIds.X` exists in `apps/web/src/enums/feature.ids.ts`; add it if not.

## 6. Fill the bespoke gaps (the generator only scaffolds standard CRUD)

The output is a working CRUD scaffold. Anything beyond standard CRUD is hand-added afterward, e.g.:
- Custom business logic methods on the service/repository (custom Cypher, side effects).
- Rich editors with bespoke pickers / multi-step wizards (the generated `Editor` is a basic `EditorSheet`).
- Inline cell controls (`components/inline/…`), custom detail content beyond `AttributeElement`s.
- `containerTabs` that need a hand-rolled tab (e.g. a Tasks tab).

## 7. Verify

1. `pnpm lint` — must be 0 errors; the translation validator must say "All translation keys are valid!".
2. `pnpm build` — full monorepo; this is where missing `ModuleId` / type issues surface.
3. Invoke the **`nja-architecture`** skill and audit the generated files against the layer rules
   (entity descriptor, DTOs, repository company-scoping, model `rehydrate`/`createJsonApi`,
   `formatLocalDate` on dates, `dtoKey` parity backend↔frontend).
4. Start the worker and the API once. The permission check runs only at startup, so lint, build and tests
   can all pass on an app that does not start.
5. Run the relevant tests if the change is substantial (`pnpm --filter <api-app> test` / `<web-app> test`).

## Gotchas checklist

- [ ] `moduleId` in JSON === `ModuleId.<Module>` value === migration seed UUID (all three in sync).
- [ ] JSON lives in `structure/` (frontend cross-module resolution depends on it).
- [ ] Name / endpoint / page route not already taken (checked BEFORE generating).
- [ ] Generators built from source (`dist/`) if you changed the templates.
- [ ] `relationshipName` is an UPPER_SNAKE verb; `toNode: true` = outgoing.
- [ ] `alias`/`dtoKey` only where there is a collision or a required specific wire key.
- [ ] `requiresS3: true` if the entity has an image/file field.
- [ ] Money fields use `kind: { "type": "money" }`; derived fields use `computed` + `readOnly`.
- [ ] Each generated page has a `loading.tsx` (`<plural>/` and `<plural>/[id]/`) rendering `PageSkeleton` from `@/features/common/components/skeletons/PageSkeleton`. The frontend generator writes both from nextjs-jsonapi 4.0.3. On an older library, add them by hand: Cache Components needs one per data-fetching segment. Either way, the app must have `PageSkeleton` at that path.
