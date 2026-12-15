---
id: backend-07-queue-workers
title: "Backend: Queue Workers"
applies_to: backend
layer: processor
depends_on:
  - backend-03-repositories
  - backend-04-services
source_files:
  - "apps/api/src/features/*/processors/*.processor.ts"
  - "packages/nestjs-neo4jsonapi/src/common/decorators/conditional-service.decorator.ts"
  - "packages/nestjs-neo4jsonapi/src/config/enums/queue.id.ts"
related_docs:
  - backend-04-services
  - backend-08-scheduled-jobs
enforcement: critical
last_updated: "2026-12-14"
---

# Backend: Queue Workers

## Contents

- WHEN TO USE
- CRITICAL RULES
- ENFORCEMENT CHECKPOINT
- COMMON MISTAKES
- RELATED FILES
- Canonical example
- When a job belongs in a queue
- Naming the queue and the job
- The processor's shape
- CLS setup
- The guarded state transition
- Progress
- Failure handling
- Retries
- Worker-only registration
- What the processor may call
- Tests
- Not covered yet

---

## WHEN TO USE
Read this file when:
- Creating or editing a BullMQ processor (`*.processor.ts`, or a file under `*/processors/`)
- Adding a queue, a job name, or the code that enqueues a job
- Writing the repository method that claims the record a job works on

---

## CRITICAL RULES

1. **One `process(job)` checks `job.name` first** and throws for a name it does not handle.
2. **All work runs inside `this.cls.run()`** with `companyId`, `userId` and `isAutomatedJob: true` set from the job payload. Without `isAutomatedJob` the framework's access checks crash outside a request.
3. **The job payload carries everything the request context had**: company, user, language, the record's id and the run token. A worker has no request to read them from.
4. **The run is claimed before the job is added**, in one Cypher statement that takes the record's write lock and then checks its status. Every later write of the run names the run token in the same way, so a stale worker or a second job writes nothing.
5. **`process()` ends every failure itself**: it catches, fails the run through a service, and returns. A failure outside `process()` (a stalled job) is ended by `@OnWorkerEvent("failed")`, which never throws.
6. **The processor is registered with `createWorkerProvider()`.** It must not exist in API mode.
7. **The processor calls services**, and at most its own feature's repository. Never another feature's repository.

---

## ENFORCEMENT CHECKPOINT

> **STOP. Before committing a processor, verify:**
> 1. Does `process()` check `job.name` and throw for an unknown name? If no, **STOP**.
> 2. Is every line of work inside `this.cls.run()`, with `isAutomatedJob` set? If no, **STOP**: access checks crash in the worker.
> 3. Is the run claimed by a lock-then-check statement before the job is added, and does every write of the run check the token? If no, **STOP**: two workers can run the same record.
> 4. Can an error leave the record in its running state? If yes, **STOP**: catch in `process()` and fail the run.
> 5. Does the `failed` handler run in its own `cls.run()` and swallow its own errors? If no, **STOP**.
> 6. Is the processor in the module as `createWorkerProvider(Processor)`? If it is a plain provider, **STOP**: the API process would start a worker.

---

## COMMON MISTAKES

| Mistake | Consequence | Correct approach |
|---------|-------------|------------------|
| Work outside `cls.run()`, or no `isAutomatedJob` | `userHasAccess()` crashes; `buildDefaultMatch()` has no company | Set `companyId`, `userId`, `isAutomatedJob` inside `cls.run()` before any call |
| Reading the status, then writing it in a second query | Two workers both see "idle" and both run | One statement: `SET n.runLock = datetime()`, then `WITH n WHERE n.status IN $from`, then the status write |
| A run write that does not check the token | A stale worker overwrites the newer run | `WHERE n.runToken = $runToken` after the lock, in every write of the run |
| Rethrowing from `process()` | The record stays on its running status until something else notices | Catch, fail the run through the service, push the result, return |
| A `failed` handler that can throw | An unhandled rejection in the worker; the record stays open | Wrap the handler body in `try/catch` and log |
| BullMQ `attempts` above 1 on a job that bills or notifies | Every retry pays and notifies again | Leave the default `attempts: 1` and `maxStalledCount: 0`; a retry is a new run the user starts |
| Concurrency read from config inside `@Processor({...})` | The decorator cannot read `ConfigService`; the value is a constant | Set `this.worker.concurrency` in `onModuleInit()` |
| Language or locale read from CLS with no payload field | Notifications fall back to the default language | Carry `language` on the payload and set it in CLS |
| A plain provider for the processor | The API process also consumes the queue | `createWorkerProvider(Processor)` |
| Another feature's repository injected into the processor | Skips that feature's rules and access checks | Inject that feature's service |

---

## RELATED FILES

| File | When to read |
|------|--------------|
| [03-repositories.md](03-repositories.md) | The claim and token-checked writes are repository methods with `buildDefaultMatch()` |
| [04-services.md](04-services.md) | The service that claims, enqueues and fails the run |
| [08-scheduled-jobs.md](08-scheduled-jobs.md) | The sweep that closes runs whose job died |

---

## Canonical example

A complete queue worker spans two features: the record that carries the run's state, and the feature that runs the job. This file uses a gallery export as the example. The record is the gallery; the job runs in a `gallery-export` feature. A reference implementation has these files:

- the processor, `gallery-export/processors/gallery-export.processor.ts` (`GalleryExportProcessor`), with `gallery-export.processor.spec.ts` beside it;
- the record's repository, `gallery/repositories/gallery.repository.ts`, which holds the claim and the token-checked writes: `claimRun`, `releaseRun`, `markStarted`, `markCompleted`, `markFailed`;
- the job feature's service, `gallery-export/services/gallery-export.service.ts`, which claims and enqueues (`startRun`) and fails the run (`failRun`);
- the queue options constant, `gallery-export/gallery-export.queue.options.ts`.

No library processor covers the whole shape. In the library, `foundations/how-to/processors/how-to.processor.ts` takes a claim inside the processor and gives it back on error, and `foundations/account-deletion/processors/account-deletion.processor.ts` shows a worker-only processor that dispatches several job names.

---

## When a job belongs in a queue

When the work runs longer than a request should wait (an agent run of several minutes, many model calls), the request does only the cheap part: it validates, claims the record, writes the user's input, adds the job and returns. The worker does the work and pushes the result to the user over the websocket (`WebSocketService.sendMessageToUser`, which routes from worker mode through Redis).

---

## Naming the queue and the job

- The queue id is a member of the app's `QueueId` enum (`src/config/enums/queue.id.ts`): an upper snake case key and a kebab case value, `GALLERY_EXPORT = "gallery-export"`. The library's own ids live in `packages/nestjs-neo4jsonapi/src/config/enums/queue.id.ts`, which apps extend.
- The job name is a member of the app's `JobName` constant (`src/config/enums/job.name.ts`): `JobName.process.GalleryExport = "process_gallery_export"`.
- Never a string literal for either, in the processor, the module or the code that enqueues.
- Queue options live in one exported constant (`<feature>.queue.options.ts`) that every module registering the queue spreads. A per-queue `defaultJobOptions` replaces the global block instead of merging with it, so the constant restates `removeOnFail` and anything else it must keep.

---

## The processor's shape

```typescript
@Processor(QueueId.GALLERY_EXPORT, { concurrency: 2, lockDuration: 1000 * 60 * 10, maxStalledCount: 0 })
export class GalleryExportProcessor extends WorkerHost implements OnModuleInit {
  constructor(
    private readonly logger: AppLoggingService,
    private readonly cls: ClsService,
    private readonly galleryService: GalleryService,
    private readonly galleryExportService: GalleryExportService,
    private readonly webSocketService: WebSocketService,
    private readonly config: ConfigService<ConfigInterface>,
  ) {
    super();
  }

  onModuleInit(): void {
    this.worker.concurrency = this.config.get<ConfigGalleryExportInterface>("galleryExport").workerConcurrency;
  }

  @OnWorkerEvent("active")
  onActive(job: Job) { this.logger.debug(`Processing ${job.name} job`); }

  @OnWorkerEvent("failed")
  async onError(job: Job): Promise<void> { /* see "Failure handling" */ }

  @OnWorkerEvent("completed")
  onCompleted(job: Job) { this.logger.debug(`Completed ${job.name} job (ID: ${job.id})`); }

  async process(job: Job): Promise<{ outcome: GalleryExportRunOutcome } | undefined> {
    if (job.name !== JobName.process.GalleryExport) {
      throw new Error(`Job ${job.name} not handled by GalleryExportProcessor`);
    }
    return this.cls.run(async () => { /* see "CLS setup" and "Failure handling" */ });
  }
}
```

- `@Processor` takes the queue id and the worker options. `lockDuration` covers the longest run; `maxStalledCount: 0` stops BullMQ from running a stalled job a second time.
- The decorator's options are static. A value from config (concurrency) is set on `this.worker` in `onModuleInit()`; the worker already exists then and BullMQ reads `concurrency` on every fetch.
- The `active` and `completed` handlers only log.
- `process()` may return a value. BullMQ keeps it on the completed job (with `removeOnComplete: { count: n }`), where other code can read it.
- A class comment states what the job does, why it does or does not retry, and how every failure ends.

---

## CLS setup

```typescript
return this.cls.run(async () => {
  this.cls.set("companyId", job.data.companyId);
  this.cls.set("userId", job.data.userId);
  this.cls.set("isAutomatedJob", true);
  this.cls.set("language", job.data.language ?? "it");
  this.cls.set(GALLERY_EXPORT_JOB_CLS_KEY, job);
  // ... the work
});
```

- The code that enqueues copies the request's CLS values into the payload: `companyId`, `userId`, `language`, the record's id, and the run token.
- `companyId` in CLS makes every `buildDefaultMatch()` of the run scope to the job's company.
- A processor that sets `userId` sets `isAutomatedJob` too (already required). That also skips the scoped RBAC path rule. Work that cannot set it runs in `securityService.runAsSystem()`. The job acts for the system on the user's records; it never acts as the user editing a record (see [03-repositories.md](03-repositories.md) § "Scoped RBAC paths").
- The running job goes into CLS under an exported key constant when a service deeper in the run needs it (to write progress onto the job).
- Before the work, the processor checks whatever may have changed since the job was added (for example, whether the gallery still exists and the company still has exports enabled). If the check fails, it fails the run with its own code and runs nothing.

---

## The guarded state transition

The record the job works on carries the run's state: a status, a run token, and the run's timestamps. Every change is one Cypher statement that takes the node's write lock first and checks the state second:

```typescript
// claimRun: the request claims the run before it adds the job.
query.query += `
  ${this.buildDefaultMatch({ searchField: "id" })}
  SET ${galleryMeta.nodeName}.runLock = datetime()
  WITH ${galleryMeta.nodeName}
  WHERE ${galleryMeta.nodeName}.status IN $from
  SET ${galleryMeta.nodeName}.runPreviousStatus = ${galleryMeta.nodeName}.status,
    ${galleryMeta.nodeName}.status = "exporting",
    ${galleryMeta.nodeName}.runToken = $runToken,
    ${galleryMeta.nodeName}.runEnqueuedAt = datetime()
  WITH ${galleryMeta.nodeName}
  ${this.buildReturnStatement()}
`;
return (await this.neo4j.writeOne(query)) ?? undefined;
```

- The first `SET` takes the write lock before the status is read. Of two claims at the same moment the second waits, reads the committed status and matches nothing.
- The claim returns the record, or `undefined` when it lost. The service turns a lost claim into a `409 Conflict`, with nothing written for that caller.
- The service makes the token (`randomUUID()`) and puts it on the payload. Every later write of the run (started, completed, failed, finished) does the same lock, then `WHERE n.runToken = $runToken`, so a worker whose lock lapsed writes nothing over a newer run.
- If anything fails after the claim and before the job is added, the service gives the claim back (`releaseRun`: only this token, only before a worker started) and rethrows. The record never stays in its running status with no job.
- Timestamps use the database clock (`datetime()`).
- These are ordinary repository methods: `initQuery()` with a serialiser and `buildDefaultMatch()`.

---

## Progress

A reference implementation writes each stage of the run in three places, through one service:

1. on the record, through a repository method (stage, message, time), so a client that was not connected can read it;
2. on the BullMQ job, with `job.updateProgress({ stage })`, taking the job from CLS;
3. to the user over the websocket.

A failed write in 1 or 2 is logged and does not stop the run. There is no separate heartbeat: the job's `lockDuration` covers the longest run.

---

## Failure handling

Inside `process()`, every error ends the run:

```typescript
} catch (error) {
  this.logger.error(`Gallery export ${job.data.galleryId} job ${job.id} failed: ${error instanceof Error ? error.message : String(error)}`);
  const document = await this.galleryExportService.failRun({
    galleryId: job.data.galleryId,
    userId: job.data.userId,
    runToken: job.data.runToken,
    error: error,
  });
  if (document) await this.pushMessage({ /* ... */ document });
  return { outcome: "error" as const };
}
```

- `failRun` is a service method. It fails only the run the token names, writes a classified error for the user (never the raw error), and returns nothing when the run was already over, in which case nothing is pushed.
- A `finally` stamps the run's end (`markCompleted`) whether it succeeded or failed.
- `process()` does not rethrow, so the job completes and BullMQ does not retry it.

Outside `process()` (in practice, a job that stalled because its worker died), `@OnWorkerEvent("failed")` ends the run:

```typescript
@OnWorkerEvent("failed")
async onError(job: Job): Promise<void> {
  try {
    this.logger.error(`Error processing ${job?.name} job (ID: ${job?.id}). Reason: ${job?.failedReason}`);
    const data = job?.data;
    if (!data?.galleryId) return;
    await this.cls.run(async () => {
      this.cls.set("companyId", data.companyId);
      this.cls.set("userId", data.userId);
      this.cls.set("isAutomatedJob", true);
      const document = await this.galleryExportService.failRun({ /* ... */ code: "interrupted" });
      if (document) await this.pushMessage({ /* ... */ document });
    });
  } catch (error) {
    this.logger.error(`[onError] failing gallery export ${job?.data?.galleryId} of job ${job?.id} failed: ...`);
  }
}
```

It sets up its own CLS, because it runs outside `process()`, and it never throws. A scheduled sweep closes any run that both paths missed (see [08-scheduled-jobs.md](08-scheduled-jobs.md)).

---

## Retries

- A job whose run bills model calls or notifies the user does not retry: the queue keeps BullMQ's default `attempts: 1` and the worker sets `maxStalledCount: 0`. A second run would bill and notify again.
- A retry is a new run. The user starts it, the service claims again (from the failed status) with a new token, and adds a new job. The old run's token no longer matches, so any late write from it lands nowhere.
- One accepted exception: a long model-generation job may retry through BullMQ when a failed attempt has notified nobody. The user is notified only after the job's last write succeeds, so a retry repeats model calls but never a notification. The queue sets `attempts` and `backoff` explicitly, the record is marked failed only on the final attempt (or on every attempt, if each new attempt resets it), and the class comment says the job retries on purpose. A job that writes a model-generated caption for each photograph of a gallery, and notifies the user once at the end, is such a case. A job of this kind does not take a run claim. A job that notifies or bills the user for each attempt still never retries.
- Where a job can safely run twice, the library's `how-to.processor.ts` shows the other shape: the processor takes a claim itself, returns when the claim is held, and gives the claim back in a `catch` before rethrowing, so a BullMQ retry finds it free.

---

## Worker-only registration

```typescript
@Module({
  providers: [
    GalleryExportService,
    GalleryExportRepository,
    createWorkerProvider(GalleryExportProcessor),
  ],
  imports: [
    BullModule.registerQueue({ name: QueueId.GALLERY_EXPORT, ...GALLERY_EXPORT_QUEUE_OPTIONS }),
  ],
})
```

- `createWorkerProvider()` comes from `packages/nestjs-neo4jsonapi/src/common/decorators/conditional-service.decorator.ts` (an app may re-export a superset). Its factory returns `null` unless the app runs in worker mode, so the API process never consumes the queue.
- The queue itself is registered in both modes: the API needs it to add jobs.

---

## What the processor may call

- Services, of its own feature and of others (the example calls `GalleryService`, `GalleryExportService` and the company service).
- Its own feature's repository for a plain read by id.
- `WebSocketService` to push the result.
- Never another feature's repository, and never a raw query.
- One exception: the processor may pass `Neo4jService` to the company configuration loader (`configurations.loadConfigurations({ neo4j: this.neo4j })`). The query runs inside the loader, not in the processor.

---

## Tests

A `*.processor.spec.ts` beside the processor, with every dependency a typed mock (`MockedObject<T>`) and `cls.run` mocked to call its callback. It covers:

- an unknown job name throws;
- the CLS keys (`companyId`, `userId`, `isAutomatedJob`, `language`) are set before any work, and the language falls back when the payload has none;
- each early exit (a check that fails before the work) fails the run with its code and runs nothing;
- a failure in the work fails the run, pushes the error, and does not rethrow;
- nothing is pushed when the service reports the run was already over;
- the `failed` handler fails the run inside its own CLS, does nothing for a job with no record id, and never throws;
- `onModuleInit()` applies the configured concurrency;
- the worker options: `Reflect.getMetadata("bullmq:worker_metadata", Processor)` equals the expected `concurrency`, `lockDuration` and `maxStalledCount`.

The repository spec asserts the claim's order: the index of `runLock = datetime()` in the query text comes before the status check, and the claim returns `undefined` when no status matches.

---

## Not covered yet

Cancelling a running job is not covered. No rule exists for it yet; ask before building one.

---

**Next**: See [08-scheduled-jobs.md](./08-scheduled-jobs.md) for cron services
