# Working discipline

## Contents

- 1. Prove it works
- 2. Fix root causes
- 3. Type system discipline
- 4. Encode lessons in structure
- 5. Separate before serialising shared state
- 6. Ask questions that read one way

Six cross-cutting rules. They are not about this stack — they are about how work gets done in it. Read them when you are about to claim something is finished, when you are about to fix a bug, when you are designing a type, when you are writing an instruction for the second time, when more than one agent is working in the same tree, or when you are about to ask the user a question.

The architecture rules stop you writing the wrong code. These stop you shipping the wrong work.

---

## 1. Prove it works

**Verify against the real artifact. Never against a proxy, a self-report, or "it compiles".**

Unverified work has unknown correctness. Indirect verification — file timestamps, a green build, an agent's own summary, a screenshot from an earlier run — feels cheaper than direct observation. Acting on a wrong inference costs far more than checking the source.

`pnpm lint`, `pnpm build` and `pnpm test` are necessary and **not sufficient**. They prove the code compiles and that the assertions someone wrote still hold. They prove nothing about whether the feature does what was asked.

After completing any task, ask: how do I prove this actually works?

1. Build it. Necessary, not sufficient.
2. Run it and exercise the actual user path.
3. Check the full chain. Does data reach Neo4j, come back through the serialiser, rehydrate in the model, and render?
4. For anything crossing the API boundary, test the whole path end to end. Drive the web app with `playwright-cli`, or call the API directly and read the JSON:API body.
5. Check side effects, not just the screen. A row written, a date stored as a `date` and not a string, a job queued, a file stored.

**When verification fails, suspect the observation method before the system.** A blank screenshot passes a lazy check.

**Delegation: trust artifacts, not self-reports.** When checking delegated work, read the `git diff` and the runtime behaviour, not the delegate's summary. Agents report what they intended, not always what happened.

**Script the check when you can.** The strongest proof is a deterministic script that re-runs the same comparison, kept as an artifact that can be re-run, rather than a one-time eyeball.

**Do not say "done" on the strength of a gate.** If the only evidence is that lint, build and test passed, say exactly that and say what remains unverified.

**Never say "done" while something does not work.** If, at the end of your tests, you know of any bug, failing check or behaviour that does not work, in what the work built or changed, the work is NOT done, and you may not tell the user it is.

- The report's first line is `NOT DONE`, followed by what does not work, before anything else.
- "Done", "complete", "finished", "all tasks landed" and "everything passes" do not appear as the verdict, not even with the bugs listed underneath. Green gates do not outweigh a known bug.
- Fix what is inside the change before reporting, small findings included. The only things that may stay open are decisions that belong to the user.
- An old fault in a file the work did not change is not fixed inside the work and does not change the verdict. It becomes a Linear issue with the steps to reproduce (`nja-linear-capture`), or a list in the report when the repo has no Linear. An old fault in a file the work did change is fixed.
- The same holds for a Linear comment, a hand-off document and any other record of the work.

### Check what you changed, not everything

A full check (repo-wide lint, build and test, the whole e2e suite, a comparison with another app) takes the user's machine and their time. It runs **once, and only when the user asks for it** or invokes `nja-pre-release`. A plan, a review round or a fix is not that request.

- **After a change or a fix, run the affected tests only.** In each changed package: `npx vitest related --run <changed files>`, and that package's own `lint`. When a page changed and the repo has an e2e suite, add the e2e spec files that visit it. A changed shared package is rebuilt before anything that reads its `dist`.
- **A fix does not reset the check.** Re-run what failed and what the fix touched. Never start again from the beginning.
- **One suite at a time.** Never run two test suites, or a suite beside a build or an e2e run, whether in one command, in the background or in sub-agents that run together. An implementer's own spec files are not a suite.
- **Never raise the worker limit.** Each `vitest.config.ts` sets `maxWorkers: 3`. In a repo that does not set it, pass `--maxWorkers=3`.
- **The user does not wait for a check.** Do not ask them to stop their dev server for a check they did not ask for.
- **Review once.** One review that reads every changed file, one fix pass, one check of the fixes alone. Never a second review of the whole change after a fix: each new reviewer finds something different, so it never comes back clean.
- **Slow checks last.** Whatever finds faults by reading code or looking at the app runs before the e2e run, so the e2e run happens once, on the final code.
- **Say what did not run.** The report names the checks that ran, and says that the full check did not run.

---

## 2. Fix root causes

**Trace every symptom to its cause and fix it there.**

Symptom fixes accumulate. Each workaround makes the system harder to reason about and the real bug is still there. Root-cause fixes are slower up front and cheaper in total.

- **Reproduce first.** If you cannot reproduce it, you cannot verify the fix.
- **Instrument before theorising.** Add `console.log` at the critical points and read what actually happens. Guessing from the code alone, then changing code, then guessing again, is the single most expensive loop in this repo. No logs, no truth.
- **Ask why until you reach the cause.** Not the first line that makes the error go away.
- **Resist guards.** A null check added to silence a crash is a symptom fix. So is a `try/catch` that swallows the error and leaves the database with no trace of it.
- **A retry is not a fix.** If an LLM call fails validation, the prompt or the `inputSchema` is wrong. Re-running the same call the same way is asking for the same garbage twice.
- **A cap is not a fix.** Truncating to 20 items to stop a timeout hides the query that should have been paginated.
- **Fix the pattern, not the instance.** Grep for the same shape and fix all of them. The same wrong number-field validation has been written more than once.
- **A warning means the code is wrong.** So does a pre-existing failure. It does not matter who wrote it; fix it.

**Restart bugs: suspect state before code.** Code does not change between runs; state does. Stale `.env`, a cached build, a Neo4j row written wrong once and never corrected, a lock file. If clearing state restores the behaviour, the fix is state validation.

---

## 3. Type system discipline

**The type checker is a proof assistant. A case the types let you ignore becomes a runtime failure the compiler could have stopped.**

`references/frontend/02-interfaces.md` and `references/backend/01-entity-basics.md` cover the shapes. This covers the judgment.

- **Make illegal states unrepresentable.** Model variants as discriminated unions, not a bag of optional fields where contradictory combinations compile. `{ completed: boolean; completedAt?: Date }` admits `completed: true` with no date, which is meaningless. Model it as `{ kind: "open" } | { kind: "done"; at: Date }`, or derive the boolean from `completedAt !== null`.
- **Never a bare string where a type exists.** `entityType: string` is wrong when a `Module` exists. So is a status as a loose string, an id as a name, or an enum where the entity itself belongs. If a JSON:API relationship can carry the object, carry the object — not its id.
- **Brand semantic primitives.** Two ids that are both strings underneath should not be interchangeable.
- **External data is untyped until parsed.** API payloads, Neo4j rows, env vars, LLM output. Parse at the boundary into the typed model — that is what DTOs and `rehydrate()` are for. See `references/backend/02-dtos.md`.
- **Do not lie to the compiler.** An `as` or a non-null assertion is a runtime crash scheduled for later. If the compiler cannot prove the fact, prove it or admit the cast is a hazard.
- **Exhaustive matching is the compiler's job.** A `switch` over a union must fail to compile when a variant is added. Use a `never`-typed default.
- **Derive, do not duplicate.** When the entity descriptor, the shared package, or a schema owns a shape, derive from it. A parallel hand-written type drifts, and it drifts in six repos at once.
- **Money in the smallest unit.** Integer cents. Never a float.
- **Dates are dates.** See `references/date-handling.md`. This is the single most repeated type failure in this codebase.

**The tests:** if you can write a comment explaining when a combination of fields is valid, the type is too loose. If two arguments share a primitive type and mean different things, brand them. If an `any` or an `as` appears, trace it back to the boundary and validate there instead.

---

## 4. Encode lessons in structure

**When you catch yourself writing the same instruction a second time, build the mechanism instead of repeating the sentence.**

Textual instructions require the reader to notice, remember and comply. A lint rule, a generator, a hook, an entity-descriptor constraint or a runtime check enforces the rule without cooperation.

When a correction repeats:

1. Ask whether it can be a lint rule, a type, a generator template, a hook, or a script.
2. If yes, build it and delete the instruction.
3. If it genuinely needs judgment, make the instruction more prominent and add an example of the failure.

**Pick the strongest rung available.** In order: a state that cannot compile, then a lint rule or banned API that fails CI, then a canonical helper or generator, then a runtime check, then prose. Agents copy whatever the surrounding code already does, so a weak guard becomes the next template.

**The instruction is the symptom.** If the fix is structural, use only the structural fix.

**Close the loop.** A correction that is acknowledged but not recorded does not persist. A note about a lint rule that should exist is wasted until the lint rule exists. Fixing one instance while leaving the pattern intact is the same failure in slow motion.

`nja-reflect` runs this loop over a finished session.

---

## 5. Separate before serialising shared state

**Several agents run in this repo at once. Instructions are not concurrency control.**

Concurrent writes to shared state create races that are intermittent, hard to reproduce and expensive to debug. Telling two sessions to take turns does not work.

1. **Identify the shared mutable state.** The working tree, the `dev` branch, a `.env` file, a dev-server port, a Neo4j database, a plan document two sessions both edit.
2. **Default to eliminating the sharing.** Each agent gets its own worktree, its own branch, its own output file. Two agents writing their own field into one shared document is still shared mutation.
3. **Only when one shared target is a real invariant, serialise it structurally.** Sequential phases, a single writer, a lock file. Treat "we need a lock" as a smell to check, not the default answer.

Concretely, in this repo:

- **Work in the worktree you were given.** Editing the main checkout instead of the worktree has cost real hours. Confirm with `pwd` and `git branch --show-current` before the first edit.
- **Commit only your own files.** Another session is very likely editing the same tree. Never `git add -A`.
- **Never revert, stash, reset or force-push.** Uncommitted changes in the tree may be the user's, not a previous agent's.
- **Never kill a process by name.** No `pkill -f node`, no `killall node`, no `pkill -f "next dev"`. Several projects run identical command lines on this machine and a name-pattern kill destroys unrelated work. Kill by PID, or by port: `lsof -tiTCP:<port> -sTCP:LISTEN | xargs -r kill`. The bare `lsof -ti :<port>` form also matches UDP holders that `-sTCP:LISTEN` does not filter — `nja-pre-release` records that correction and `nja-dev-boot.sh` uses the right form. Verify the target belongs to this repo first.
- **Check the port before starting a dev server.** If a stack already serves this checkout, drive it. If not, start one, record its process id, and stop it by that id when you finish. Never stop one you did not start.

---

## 6. Ask questions that read one way

**If the user can read a question two ways, the answer is worthless. Building on it is worse.**

A question is a decision the user makes for you. When the wording allows two readings, the user answers one of them and you build the other. Most unanswerable questions fail the same few ways.

1. **Name the action and its target in the option label.** The label alone must say what you will do and where. "Make the header a heading" fails: it reads as "point the test at the header" just as easily as "change the shared header component". Write "Change the shared page header (every app) to draw an h1" or "Change only the test to count the name as text".
2. **Say what code changes, if any.** Every option states "no code change", or names what changes and how far it reaches: this test only, this app only, a shared library every app uses. Reach beyond the feature goes in the label, not in the description below it.
3. **Stay inside the asked scope.** Do not offer a fix wider than the spec as one more normal choice. A test-wording problem gets test options. If the only fix touches shared code, say that the spec did not ask for it and that it changes other apps.
4. **Ask only real decisions.** Skip a question when the plan already decided it, when the options differ in nothing the user would see, or when the code answers it. Asking whether a plan's name shows as "Pro" or "Pro plan", when the plan already fixed it, wastes the user's attention and reads as not knowing the product.
5. **Use the user's words for the user's world.** Describe what they see on the page and what changes for them. Never use internal names (component, file or class names) as the only description; put them after the plain sentence if at all.
6. **Read every option back before sending.** For each one, ask "what will I do if this is picked?" If there are two answers, rewrite until there is one. Do it with no context from the session, the way the user reads it.
7. **Confirm a surprising answer before building.** If the picked option reaches wider than the subject of the question (a shared library, another app, data), restate what you will change in one plain line and wait for a yes. An answer to an ambiguous question is not approval to build its widest reading.

The question is wrong, not the user, when an answer cannot be acted on. Rewrite the question; do not argue for one reading of the answer.

---

Rules 1, 2, 3, 4 and 5 are adapted for nja from the `principle-prove-it-works`, `principle-fix-root-causes`, `principle-type-system-discipline`, `principle-encode-lessons-in-structure` and `principle-separate-before-serializing-shared-state` skills in [cursor/plugins `pstack`](https://github.com/cursor/plugins/tree/main/pstack) (MIT, Copyright (c) 2026 Lauren Tan). Upstream at commit `195d935`. See `THIRD_PARTY.md`.
