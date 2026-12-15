---
id: backend-08-scheduled-jobs
title: "Backend: Scheduled Jobs"
applies_to: backend
layer: cron
depends_on:
  - backend-04-services
source_files:
  - "apps/api/src/features/**/*.cron.service.ts"
  - "packages/nestjs-neo4jsonapi/src/common/decorators/conditional-service.decorator.ts"
  - "packages/nestjs-neo4jsonapi/src/foundations/company/repositories/company.repository.ts"
related_docs:
  - backend-04-services
  - backend-07-queue-workers
enforcement: critical
last_updated: "2026-12-14"
---

# Backend: Scheduled Jobs

## Contents

- WHEN TO USE
- CRITICAL RULES
- ENFORCEMENT CHECKPOINT
- COMMON MISTAKES
- RELATED FILES
- Canonical example
- The cron service's shape
- Worker-only registration
- CLS setup
- Iterating companies
- Per-company error isolation
- Idempotence
- Overlap protection
- Tests

---

## WHEN TO USE
Read this file when:
- Creating or editing a scheduled job (`*.cron.service.ts`, or a file under `*/crons/`)
- Adding work that runs on a timer for every company

---

## CRITICAL RULES

1. **A cron service is an `@Injectable()` class with one `@Cron(...)` method** that guards against overlap, sets up CLS and delegates the work to a private tick.
2. **It is registered with `createWorkerProvider()`.** It must not exist in API mode.
3. **Every company's work runs with `isAutomatedJob: true` and that company's `companyId` in CLS.** Without `isAutomatedJob` the framework's access checks crash outside a request; without `companyId`, `buildDefaultMatch()` has no company.
4. **One company's failure never stops the rest.** Each company's work is in its own `try/catch` that logs the company id and continues.
5. **The work is idempotent.** A record already handled is excluded from the next run by what the run wrote on it.
6. **The work goes through the feature's service.** The cron decides when, the service decides what.

---

## ENFORCEMENT CHECKPOINT

> **STOP. Before committing a cron service, verify:**
> 1. Is it in the module as `createWorkerProvider(CronService)`? If it is a plain provider, **STOP**.
> 2. Does the `@Cron` method return at once when a previous run is still active, and reset the guard in `finally`? If no, **STOP**.
> 3. Is `isAutomatedJob` set, inside `cls.run()`, before the first call? If no, **STOP**: access checks crash.
> 4. Is each company's work in its own `try/catch`? If one throw ends the loop, **STOP**.
> 5. Does a second run over the same data change nothing? If it repeats the work, **STOP**.

---

## COMMON MISTAKES

| Mistake | Consequence | Correct approach |
|---------|-------------|------------------|
| A plain provider for the cron service | The API process runs the job too | `createWorkerProvider(CronService)` |
| No `isRunning` guard | A slow run overlaps the next tick and both work the same records | Return with a warning when a run is active; reset in `finally` |
| Work outside `cls.run()`, or no `isAutomatedJob` | `userHasAccess()` crashes | Set it inside `cls.run()` before the first call |
| `try/catch` around the loop instead of inside it | One company's error skips every company after it | One `try/catch` per company |
| One `cls.run()` for the tick when each item sets `userId` or other per-item context | One item's context reaches the next | One `cls.run()` per company, or per item |
| Selecting records by time only, with no marker of the work done | A failed or repeated run redoes the work | Write a marker (`filesDeletedAt`) and exclude marked records |
| Business logic in the cron | The rule is untestable without the timer and unusable elsewhere | Put it in a service method the cron calls once per company |
| A cron error that escapes `run()` | An unhandled rejection in the scheduler | Catch in `run()`, log, release the guard |

---

## RELATED FILES

| File | When to read |
|------|--------------|
| [04-services.md](04-services.md) | The service method the cron calls per company |
| [07-queue-workers.md](07-queue-workers.md) | When the cron only enqueues jobs, and the run sweep that closes dead jobs |

---

## Canonical example

The reference pattern is a retention job that deletes expired documents per company: a `<feature>.retention.cron.service.ts` in the feature's `services/` folder, registered in the feature module with `createWorkerProvider()`, with its spec beside it. The code below is that job. A run sweep that closes dead runs (a `<feature>.run.sweep.cron.service.ts` under `crons/`) follows the same shape with one `cls.run()` per company and per record.

No library cron iterates companies with an overlap guard. In the library, `foundations/account-deletion/cron/account-deletion.cron.ts` shows a cron that only enqueues jobs.

---

## The cron service's shape

```typescript
@Injectable()
export class DocumentRetentionCronService {
  private isRunning = false;

  constructor(
    private readonly documentService: DocumentService,
    private readonly companyRepository: ExtendedCompanyRepository,
    private readonly cls: ClsService,
    private readonly logger: AppLoggingService,
  ) {}

  @Cron(CronExpression.EVERY_DAY_AT_3AM, { name: "document-retention", timeZone: "Europe/Rome" })
  async run(): Promise<void> {
    if (this.isRunning) {
      this.logger.warn("[document-retention] previous run still active, skipping");
      return;
    }
    this.isRunning = true;

    try {
      await this.cls.run(async () => {
        this.cls.set("isAutomatedJob", true);
        await this._tick();
      });
    } catch (err) {
      this.logger.error(`[document-retention] cron failed: ${err instanceof Error ? err.message : String(err)}`);
    } finally {
      this.isRunning = false;
    }
  }

  private async _tick(): Promise<void> {
    const companies = await this.companyRepository.fetchAll();
    let totalWiped = 0;
    for (const company of companies) {
      try {
        this.cls.set("companyId", company.id);
        const { wiped } = await this.documentService.wipeExpiredFiles();
        totalWiped += wiped;
      } catch (err) {
        this.logger.error(`[document-retention] failed for company=${company.id}: ...`);
      }
    }
    this.logger.log(`[document-retention] complete. ${totalWiped} document files wiped`);
  }
}
```

- The file is `<feature>.<job>.cron.service.ts`, under the feature's `services/` or `crons/` folder; the class is `<Feature><Job>CronService`.
- `@Cron` takes a `CronExpression` constant (or a cron string) and a `name`. Set `timeZone` when the time of day matters.
- The `@Cron` method holds no logic: guard, CLS, tick, log.
- Every log line starts with the job's name in brackets. The tick logs the number of companies and a total at the end.
- The class comment states when it runs, what it changes and why a second run is harmless.

---

## Worker-only registration

```typescript
providers: [
  DocumentService,
  createWorkerProvider(DocumentRetentionCronService),
],
```

`createWorkerProvider()` comes from `packages/nestjs-neo4jsonapi/src/common/decorators/conditional-service.decorator.ts`. Its factory returns `null` unless the app runs in worker mode, so the `@Cron` is never registered in the API process. The library also mounts `ScheduleModule` only in a mode that enables cron jobs (`bootstrap/app.module.factory.ts`).

---

## CLS setup

- `isAutomatedJob: true` is set inside `cls.run()` before the first call, including the company listing.
- A job that sets a `userId` keeps `isAutomatedJob` set, which also skips the scoped RBAC path rule, or runs its work in `securityService.runAsSystem()`. It never acts as the user editing a record (see [03-repositories.md](03-repositories.md) § "Scoped RBAC paths").
- Each company's `companyId` is set in CLS before its work, so the service's `buildDefaultMatch()` scopes to that company.
- One `cls.run()` may span the tick when the per-company work sets only `companyId` (the retention job). When the work also sets per-item context such as `userId`, each company, and each item, gets its own `cls.run()` (the run sweep), so nothing of one reaches the next.

---

## Iterating companies

List the companies with the company repository's `fetchAll()` (`CompanyRepository.fetchAll()` in the library, or the app's extended company repository). Then call the feature's service once per company. The cron does not query the feature's data itself.

---

## Per-company error isolation

- Each company's work is in its own `try/catch`. The `catch` logs the company id and the message, and the loop continues.
- A failure of the listing itself is caught by the `try/catch` in the `@Cron` method, which logs it and releases the guard in `finally`.
- Where a company's work has several items, each item gets its own `try/catch` too (the run sweep isolates the listing per company and the reconcile per record).

---

## Idempotence

The service selects only the records that are due, and the work writes a marker that removes a record from the next selection. In the retention job, a document whose files were wiped carries a `filesDeletedAt` and is excluded from the next run. A run that stopped halfway is finished by the next one; a run that repeats changes nothing.

A cron that only enqueues jobs makes the enqueue idempotent instead: the library's `account-deletion.cron.ts` gives each job a fixed `jobId` per record, so a record is never queued twice.

---

## Overlap protection

A private `isRunning` field. The `@Cron` method returns with a warning when it is set, sets it before the work, and clears it in `finally`. The guard lives in the instance, so it stops overlap within one worker process only.

---

## Tests

A `*.cron.service.spec.ts` beside the service, with the service, the company repository, `ClsService` (`run` calls its callback) and the logger mocked. It covers:

- the run sets `isAutomatedJob`, sets each company's `companyId`, and calls the service once per company;
- a run while `isRunning` is set does nothing and warns;
- the guard is released after a run, so a second run works;
- one company's failure is logged with its id and the next company still runs;
- a failure of the company listing is logged and the guard is released.

---

**Next**: See [07-queue-workers.md](./07-queue-workers.md) for queue workers
