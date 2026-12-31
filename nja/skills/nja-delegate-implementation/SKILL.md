---
name: nja-delegate-implementation
description: Use when an implementation plan exists and the work should run in a fresh session — the user asks to delegate the implementation, hand the plan to another session or agent, or produce a prompt file to run the plan elsewhere. Typically the step right after nja-writing-plan. Writes one temporary markdown prompt file that @-links the spec and plan and carries the session context a fresh session needs to execute the plan.
---

# Delegate implementation (nja)

Produce ONE temporary markdown file that **is the prompt** a fresh session runs to execute an existing plan. The user links that file into a new session with `@<path>`.

This skill writes a file. It does not implement the plan, touch the feature code, run lint/build/test, or commit.

## Core principle

**The file carries context, not content.** The spec and plan already exist on disk and are `@`-referenced, so their prose is never copied — copies drift the moment either document is edited. Everything the fresh session needs that it *cannot* recover from disk goes in the file.

The test for every line you write: **if this conversation vanished, could the new session still implement correctly?** If a line fails that test, it doesn't belong. If something that passes it is missing, the file is incomplete.

## Step 1 — Collect

Resolve items 1–3 before writing anything, and item 4 when it applies:

1. **Spec and plan absolute paths.** Both must exist on disk. If either is missing, ambiguous, or you'd be guessing — STOP and ask the user. Never invent a path; a broken `@`-reference silently gives the fresh session nothing.
2. **Repo state** — `git rev-parse --show-toplevel` (the repo root — the fresh
   session starts in whatever directory it starts in and cannot infer this),
   `git rev-parse --abbrev-ref HEAD`, and `git status --short`.
3. **Project commands** — read the root `package.json` scripts for the repo's real lint/build/test commands, the dev command, and the e2e runner (`scripts/e2e.sh`) when it exists. Read the api and web ports from the repo's `.env`. Resolve `<api-app>`-style placeholders to actual workspace names.
4. **Linear issue** — only if a Linear issue identifier is in context (for example passed by `nja-linear-start`): its identifier and URL, plus the script's absolute path, `${CLAUDE_PLUGIN_ROOT}/scripts/nja-linear.sh` expanded now and confirmed to exist. The fresh session may not have `CLAUDE_PLUGIN_ROOT` pointing at the same checkout. No identifier in context → skip this item; the Linear parts of the template are left out.

## Step 2 — Write the file

Save to the OS temp dir, never the workspace: `${TMPDIR:-/tmp}/nja-implement-<feature-slug>-<YYYY-MM-DD>.md`

The file has exactly these five sections, in this order:

| Section | Contains |
|---|---|
| Title | `# Implement: <feature>` |
| Read first | `@`-links to the spec and plan, absolute paths |
| Context not in either document | Session decisions · repo state · project commands · Linear issue (when one is in context) |
| Execution protocol | The seven steps, 0–6 (eight with a Linear issue), verbatim from the template below |
| Report back | What the fresh session returns to the user |

### Template

````markdown
# Implement: <feature>

Read these in full before any other action:

- Spec: @<absolute path to spec>
- Plan: @<absolute path to plan>

## Context not in either document

**Session decisions**
<Decisions, rejected alternatives, and clarifications from the conversation
that produced the plan but never landed in the spec or plan. If there are
none, write "None — the spec and plan are complete." Do not pad this.>

**Repo state**
- Repo root: `<absolute path>` — work here. If your working directory is
  somewhere else, `cd` here first; if this path doesn't exist on your machine,
  STOP and ask the user rather than implementing into the wrong repo.
- Branch: `<branch>`
- Uncommitted at delegation time:
  ```
  <git status --short output, or "clean">
  ```
  Anything listed above was already dirty before you started — exclude it
  from your own diff when auditing in step 5.

**Project commands**
- Lint: `<resolved command>`
- Build: `<resolved command>`
- Test: `<resolved command>`
- E2E: `<resolved command>` (omit if the repo has no e2e suite)
- Dev: `<resolved command>`, api on port `<port>`, web on port `<port>`

<Include the Linear issue block only when Step 1 item 4 found an identifier. Delete this marker line.>

**Linear issue**
- Issue: `<identifier>` — <URL>
- Script: `<absolute path to nja-linear.sh>`
- Before step 1, run `<script> set-state <identifier> "In Progress"` from the
  repo root, so the issue shows as being worked on.

## Execution protocol — follow exactly

0. **This protocol is the execution contract and supersedes the plan.** Invoke
   the user's personal mode skill (a `<handle>-mode` skill written by
   `nja-automate-me`) if one is installed. Ignore the plan's "For agentic
   workers" header if it tells you to use a superpowers execution skill, every
   "Commit" step, any "REQUIRED SUB-SKILL" line and any execution-method menu.
   Do not invoke `superpowers:subagent-driven-development`,
   `superpowers:executing-plans`, `superpowers:using-git-worktrees` or
   `superpowers:finishing-a-development-branch`. Never invoke
   `nja-delegate-implementation` from this session; you are the session it
   delegated to. Stay on the current branch in the repo root.

1. **Invoke the `nja-architecture` skill.** Read every layer reference doc the
   plan's tasks touch, end to end, before dispatching anything.

2. **Dispatch ALL implementation tasks in parallel** — one Agent call per task,
   all in a single message, each with `model: opus`. The plan's final
   verification task is NOT one of them: you run it yourself after everything
   lands, in the plan's order, with steps 4–5 below as its lint/build/test,
   review, fix and e2e parts. Any other steps it lists (package rebuilds, a
   real-app run) are kept. Every other task is dispatched.

   Give each sub-agent its task section plus the plan's Shared Contracts
   verbatim, and this clause verbatim:

   > "If the plan contradicts the nja-architecture skill, follow the skill.
   > List each contradiction in your hand-off summary: the plan line, the skill
   > section, and what you did instead."

3. **Sub-agents write the specs their task lists and run only those spec
   files** (for example `npx vitest run <file>` inside the package). Each task
   follows this shape: write the failing spec → run only that spec file and
   confirm it fails for the expected reason → implement → run only that spec
   file and confirm it passes. No commit step. Sub-agents never dispatch a
   reviewer, and never run repo-wide lint, build, test, typecheck or the e2e
   runner. If a sub-agent loads `superpowers:test-driven-development`, it
   follows its red/green steps but not its "run the project's suite" rule; the
   affected tests run once, in step 4. If the plan has an e2e task, its sub-agent
   writes the specs and runs nothing.

4. **After every task has landed, check what changed, once, in order:** lint
   of each changed package → build of a changed shared package, only when
   something else reads its `dist` → `npx vitest related --run <changed files>`
   in each changed package, one package after another. Never the repo-wide lint,
   build or test: that full check runs once, when the user asks for it, even if
   the plan lists it. Never two suites at once, and never ask the user to stop
   their dev server. Lint must reach 0 errors; pre-existing warnings are fine.
   Fix any failures yourself and re-run only what failed; do not re-dispatch a
   sub-agent for them. A failing spec outside the files the plan
   lists is expected: the plan audit leaves that kind of breakage to this run.
   Triage it with evidence. When it pins behaviour the spec deliberately
   changes, update it and list the update in the hand-back. When it shows a
   change the spec never mentions, it is a regression: fix the code until that
   spec passes again. Ask the user only when making it pass would contradict
   the spec.

   No e2e run here. It comes once, at the end of step 5.

5. **Review once, fix once, check the fixes once, then run e2e once.** A fix
   never restarts this step, and no second review of the whole change ever
   starts. Reviewing again from zero after each fix is what turns one hour
   into ten: every new reviewer finds something different.

   **5a. One review of the whole change. Fix nothing until every report is
   in.** Dispatch these fresh sub-agents in one message, all model: opus. Give
   each only paths, never your own reasoning about the code:

   - **Architecture auditors** — run the `nja-verify` skill on the diff. Give
     them the repo root and the "Uncommitted at delegation time" list to
     exclude. Up to 20 changed files: one auditor. More: one auditor per group
     of about 20 files, split along task boundaries, each with focus
     `files: <its list>`, so every changed file is read by someone.
   - **One spec reviewer** — checks the code against the spec. Give it the spec
     path, the plan path, the repo root and the "Uncommitted at delegation
     time" list. It lists every spec requirement as MET, MISSING or WRONG with
     `file:line` evidence, lists EXTRA behaviour the spec did not ask for, and
     reports every defect it sees in the changed lines (a crash, lost input, a
     wrong value, a broken keyboard path). A requirement it did not open the
     code for is `not checked`, never MET.

   When a report comes back with a file marked `not read` or a requirement
   marked `not checked`, dispatch one more sub-agent for exactly those rows.
   That completes the one review; it is not a second round.

   **5b. While the reviewers read, look at the running app yourself.**
   Reviewers read code and cannot see a layout. For every page, route or
   rendered component the plan changes: open it with `playwright-cli`, walk
   the user path of each spec requirement that has one, take a screenshot at
   desktop width and at 390 px, and read the images against the spec and its
   mockups. A plan that changes no page: exercise each changed route or job
   once for real and read what it returned or wrote. Check the ports above
   first (`lsof -tiTCP:<port> -sTCP:LISTEN`, then `lsof -a -p <pid> -d cwd`).
   If a stack already serves this repo root, use it. If not, start the dev
   command yourself, record its process id, and when the look is over stop
   that process group by id and confirm the ports are free. Never stop a stack
   you did not start, and never kill by name. Everything you find joins the
   findings.

   **5c. One fix pass, after every report and the look are in.** First copy
   every changed and new file to a folder under `${TMPDIR:-/tmp}`, so the
   fixes can be told apart later. Then fix every finding inside the change, of
   every class: BLOCKING, MISSING, WRONG, DEFENCE-IN-DEPTH, COSMETIC, and
   EXTRA (remove it). A fix that changes behaviour gets a spec; run only that
   spec file. Three kinds of finding are not fixed here:

   - **An old fault in a file this work did not change.** Do not fix it and do
     not go looking for more. Create a Linear issue with the steps to
     reproduce (`<script> create-issue`, when a Linear script is listed above;
     otherwise list it in the report). It does not hold the work back. An old
     fault in a file this work did change is fixed like any other finding.
   - **A finding only the user can decide**, because fixing it would
     contradict the spec or the plan. Leave it, and the work is NOT DONE until
     they answer.
   - **A finding that is wrong.** Reject it only with `file:line` evidence,
     and list it with that evidence in the report.

   **5d. One check of the fixes.** Run `diff -ru <copied folder> <repo>` over
   the copied files and save the output. Dispatch ONE fresh sub-agent
   (model: opus) with the list of findings and that output, nothing else. For
   each finding it answers CLOSED or NOT CLOSED with `file:line`, and it
   reports any new fault in the lines the fixes changed. It does not read the
   rest of the change. Fix what it reports and run the spec files those fixes
   touch. Dispatch no further reviewer, whatever it found.

   **5e. The final run, once, on the final code.** Lint of the packages the
   fixes touched, then `npx vitest related --run <files the fixes touched>`.
   Then, if the plan has an e2e task, run the repo's e2e runner once on the
   e2e task's spec files plus the existing e2e spec files that visit a route
   or page the plan changes (grep the repo's e2e folder for those routes).
   After fixing a failure, re-run only the failing spec files. Triage each
   failure as code or test with evidence. A pre-existing e2e spec is never
   edited unless it also fails on clean HEAD. One that fails only with the new
   code is a regression when the spec does not ask for the change: fix the
   code. When the spec does ask for the change, update the assertion to what
   the spec states and report the edit. A spec written by the e2e task may be
   edited only when evidence (trace, screenshot, DOM) shows a test defect
   (wrong selector, label or seed); the edit never changes a Given/When/Then
   assertion, and a needed assertion change goes to the user. Report every
   test edit separately. Mark passing entries covered following `nja-e2e`.
   If a fix in 5d or 5e touched a page, look at that page again as in 5b.
   Nothing in 5e starts a review.

6. **Make no git commits at any point** — no `git add`, no `git commit`, no
   `git push`, no `git stash`, no branch, no worktree, not in any sub-agent,
   not at the end. The user commits after verifying manually.

<Include step 7 only when Step 1 item 4 found an identifier. Delete this marker line.>

7. **Update the Linear issue** after step 5, from the repo root. Write a
   comment to a temp file under `${TMPDIR:-/tmp}` listing the tasks that
   landed, the lint, test and e2e results, every finding still open and the
   Linear issues created for old faults, then run
   `<absolute path to nja-linear.sh> comment <identifier> --body-file <file>`.
   Then, only if lint, the affected tests and the e2e run (when the plan has
   one) are green on the final code, no finding inside the change is open and
   nothing waits for the user's decision, run `<absolute path to nja-linear.sh> set-state <identifier> "In Review"`.
   Otherwise leave the issue In Progress.

## Report back

**Done is a state, not a number of steps.** The work is done when no finding
inside the change is open, every check in steps 4–5 passed on the final code,
and nothing waits for the user's decision. Then the first line of the report
is `DONE`.

**If anything inside the change does not work, the work is NOT done, and you
may not say it is.** This covers every bug, failing check, broken behaviour
and open finding of any class that you know of in what this work built or
changed. Then the first line of the report is `NOT DONE`, followed by what
does not work or what the user has to decide, before anything else. Never
give "done", "complete" or "all tasks landed" as the verdict with the bugs
listed below it. Before writing `NOT DONE` for something you can fix, fix it:
the only things that may stay open are decisions that belong to the user. The
Linear comment opens the same way.

Old faults in files this work did not change are listed under their own
heading with their Linear issue ids. They do not change the verdict.

Then state: which tasks landed, the lint and affected-test results, what you
looked at in the running app in 5b (pages, widths, what you saw), the
findings of the one review by class and what happened to each (fixed,
rejected with evidence, waiting for the user), the result of the check of the
fixes in 5d, the e2e run result from 5e (if the plan has an e2e task,
including any test edits, listed separately), that the full check
(repo-wide lint, build, test and the whole e2e suite) has not run, and
anything you flagged in step 2 as a plan/skill contradiction.
Then stop — the work stays uncommitted for the user to review.
````

## Step 3 — Hand back

Report the absolute path, then one line telling the user to paste `@<path>` into a fresh session. Do not summarise the plan back to them — they just wrote it.

## Common mistakes

| Mistake | Why it's wrong |
|---|---|
| Copying the plan's tasks into the file | The plan is `@`-linked and authoritative. A copy drifts the moment the plan changes, and the fresh session then has two disagreeing sources. |
| `@`-linking a path you didn't verify exists | The reference silently expands to nothing. The session implements from context it doesn't have. |
| Writing the file into the workspace | It's a throwaway prompt, not a project artifact. Temp dir only. |
| Omitting the repo root path | The fresh session starts in an arbitrary directory and cannot infer which repo the plan targets. Without the root it will happily implement into the wrong one. |
| Leaving `<api-app>` / `pnpm <filter>` placeholders in the commands | Step 4 has to be copy-pasteable. The fresh session cannot resolve placeholders it has no context for. |
| Padding "Session decisions" with restated spec content | The section exists for what dies with the conversation. "None" is a valid and common answer. |
| Softening the protocol to "prefer parallel" or "generally avoid commits" | The seven steps, 0–6 (eight with a Linear issue), are the contract the plan was written against. Reproduce them verbatim. |
| Omitting step 0, or softening it | The plan's header and commit steps are the most recent instructions the fresh session reads; without an explicit override it loads subagent-driven-development, runs tasks one by one, reviews each and commits. |
| Dropping the extra steps in the plan's final verification task | Steps 4–5 cover only its lint/build/test, review, fix and e2e parts. Package rebuilds and a real-app run it lists still have to run, in the plan's order, or the work is handed back unverified. |
| Letting the coordinator run `nja-verify` in its own context, or only report its findings | The session that wrote the code reads the diff through its own reasoning and misses what it already rationalised. Fresh auditors see only the diff; the coordinator fixes every finding inside the change before reporting. |
| Bringing back review rounds, or a round limit | A session ran 20 rounds of fresh reviewers over one form change: each round found different faults, each fix added more, and 40 changed files became 280 over 17 hours. One review that reads every file, one fix pass, one check of the fixes. |
| Putting the e2e run before the review | Every fix after it makes the run worthless, so it runs again. It runs once, last, on the final code. |
| Dropping the look at the running app (5b) | Reviewers read code. A broken layout, or a page that looks the same as before, then reaches the user first. |
| Letting old faults outside the change be fixed in place | They become Linear issues. Fixing them inside the work is how a small change grows past review. |
| Dropping or softening the "NOT DONE" rule in Report back | A session reported "all 10 tasks are done" above a list of things that did not work. A known bug inside the change means the work is not done. |
| Implementing part of the plan "while you're here" | This skill produces a file. A delegated plan runs in the delegated session, on a clean starting diff. |
