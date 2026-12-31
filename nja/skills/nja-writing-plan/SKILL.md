---
name: nja-writing-plan
description: Use when about to write an implementation plan in this project — typically right after brainstorming finishes a spec, or when the brainstorming flow asks if it should write the plan, or when the user asks for a plan. Wraps superpowers:writing-plans with nja-architecture compliance — it enforces inline citations to canonical examples, a rules check before the plan is saved, skill-wins-over-plan in sub-agent dispatch, and an architecture audit step inside the final verification task. Also reshapes the superpowers output into the nja execution contract (parallel tasks, no per-task review, no commits), adds a mandatory e2e task when a page changes in a repo with an e2e suite, and adds a single review (architecture audit, spec review and a look at the running app), one fix pass and one check of the fixes to the final verification task.
---

# Writing plans (nja)

This skill is the plan-writing wrapper for this project. It does NOT replace `superpowers:writing-plans` — it gates it with compliance rules. Follow every step below before producing any plan content. After the rules section, invoke `superpowers:writing-plans` to do the actual plan body.

---

## Before drafting any plan content

1. **Invoke the `nja-architecture` skill via the Skill tool.** Keep the layer reference docs the routing table points to open while drafting. The skill is the authority for every type signature, descriptor declaration, DTO shape, and code snippet that will land in the plan.

2. **Identify the layers the plan will touch** (backend entity / DTO / repository / service / controller / frontend interface / model / service / component) and read the matching reference doc(s) end-to-end. Do not skim. The Decision Matrices and "Common Mistakes" tables in those docs are the source of truth for the plan's contracts.

---

## While drafting the plan

3. **Cite canonical examples inline.** Every type signature, DTO shape, descriptor block, Cypher query template, controller route, or model method body included in the plan MUST carry an inline citation to a skill reference doc and section, in the form `(mirrors references/<layer>/<doc>.md § "<section>" canonical example)`. App or library code may be named only in addition to that citation (`also matches <path>`), never as the authority for a choice.

   - **Existing code is not precedent.** If code the plan wants to mirror breaks a rule in the skill, the plan follows the skill. If the skill documents an exception, cite that exception's section (for example `references/backend/03-repositories.md` § "Exception: cross-tenant administrative read repository"), and meet every requirement it lists.
   - **No canonical example in the skill?** STOP and ask the user. Record the answer in the plan as a decision, with who decided and the date. Never mark it OK yourself, and never invent.

4. **Treat "Shared Contracts" / "Canonical names" sections as skill-derived artifacts, not authored choices.** Every signature in those sections must come from the relevant Decision Matrix in the skill. If a draft signature contradicts the matrix, the matrix wins — rewrite the contract.

5. **Sub-agent dispatch instructions MUST include this clause verbatim:**

   > "If the plan contradicts the nja-architecture skill, follow the skill. List each contradiction in your hand-off summary: the plan line, the skill section, and what you did instead."

   The clause goes in every sub-agent brief, not just one.

---

## Before saving the plan

6. **Check the plan against the rules before saving, without writing the check into the plan.** Walk `references/anti-patterns.md` top to bottom, the "Common Mistakes" table of every layer doc the plan touches, and `references/date-handling.md` when a field is a date or datetime. Fix every contradiction in the plan. Do not add a "Plan compliance check" section: the independent audit checks the plan's code against the rules anyway, and a written table costs tokens to write, costs tokens to audit, and produces findings about its own wording.

---

## Verification task in the plan

7. **The plan's final task (Task K or equivalent verification step) MUST run in this order.** Everything that finds a fault by reading code or by looking at the app runs before anything is fixed. The fixes land in one pass. The e2e run comes once, last, on the final code. A fix never restarts the order, and no second review of the whole change ever starts.

   a. **Lint of the changed packages only:** `pnpm --filter <package> lint` for each (0 errors; pre-existing warnings OK; when the web app changed, the translation validator must say "All translation keys are valid").

   b. **Build of a changed shared package only,** when something else reads its `dist`. No `pnpm build` of the whole repo.

   c. **Affected tests only:** in each changed package, `npx vitest related --run <changed files>`, one package after another. A failing spec outside the files the plan lists is triaged with evidence: when it pins behaviour the spec deliberately changes, update it and list the update in the hand-back; when it shows a change the spec never mentions, it is a regression: fix the code until that spec passes again. Ask the user only when making it pass would contradict the spec.

   d. **One review of the whole change, with nothing fixed until every report is in.** Dispatch these fresh sub-agents (model: opus) in one message. Give each only paths (repo root, spec, plan, the files that were already dirty before implementation), never the coordinator's reasoning:

      - **Architecture auditors** running the `nja-verify` skill on the diff. Up to 20 changed files: one auditor. More: one auditor per group of about 20 files, split along task boundaries, each with focus `files: <its list>`, so every changed file is read by someone.
      - **One spec reviewer.** It lists every spec requirement as MET, MISSING or WRONG with `file:line` evidence, lists EXTRA behaviour the spec did not ask for, and reports every defect it sees in the changed lines (a crash, lost input, a wrong value, a broken keyboard path). A requirement it did not open the code for is `not checked`, never MET.

      While they run, the coordinator looks at the real thing (step 7e). When a report comes back with a file marked `not read` or a requirement marked `not checked`, dispatch one more sub-agent for exactly those rows. That completes the one review; it is not a second round.

      A fault in code the work did not change is not part of this review's fix list: see step 7f.

   e. **A look at the running app, by the coordinator, while the reviewers read.** Reviewers read code and cannot see a layout. For every page, route or rendered component the plan changes: open it with `playwright-cli`, walk the user path of each spec requirement that has one, take a screenshot at desktop width and at 390 px, and read the images against the spec and its mockups. A plan that changes no page exercises each changed route or job once for real and reads what it returned or wrote. Use the stack that already serves this checkout when one is up; otherwise start it, record its process id, and stop it by that id when the look is over. Everything found joins the review's findings.

   f. **One fix pass, after every report and the look are in.** First copy every changed and new file to a folder under `${TMPDIR:-/tmp}`, so the fixes can be told apart later. Then fix every finding inside the change, of every class: BLOCKING, MISSING, WRONG, DEFENCE-IN-DEPTH, COSMETIC, and EXTRA (remove it). A fix that changes behaviour gets a spec, and only that spec file runs. Three kinds of finding are not fixed here:

      - **An old fault in a file the work did not change.** It becomes a Linear issue with the steps to reproduce (a list in the hand-back when the repo has no Linear). It is never fixed inside this work and it does not hold the work back. An old fault in a file the work did change is fixed like any other finding.
      - **A finding only the user can decide** (fixing it would contradict the spec or the plan). It goes to the user and the work is NOT DONE until they answer.
      - **A finding that is wrong.** Reject it only with `file:line` evidence, and list it with that evidence in the hand-back.

   g. **One check of the fixes by one fresh sub-agent (model: opus).** Give it the list of findings and the difference between the copied files and the tree (`diff -ru`), nothing else. For each finding it answers CLOSED or NOT CLOSED with `file:line`, and it reports any new fault in the lines the fixes changed. It does not read the rest of the change. The coordinator fixes what it reports and runs the spec files those fixes touch. No further reviewer is dispatched, whatever it found.

   h. **The final run, once, on the final code:** lint of the packages the fixes touched, `npx vitest related --run <files the fixes touched>`, then, only when the plan has an e2e task (step 11), the repo's e2e runner once on that task's spec files and on the existing e2e spec files that visit a route or page the plan changes. After fixing a failure, re-run only the failing spec files. Nothing here starts a review.

   i. **Done is a state, not a number of steps.** The work is done when no finding inside the change is open, every check in a–h passed on the final code, and the look in e was repeated on any page a later fix touched. Anything else is NOT DONE (`nja-architecture`, `references/discipline.md` §1), and the hand-back opens with what the user has to decide.

   **The plan never contains a full check** (repo-wide lint, build or test, the whole e2e suite, a comparison with another app). It runs once, when the user asks for it, through `nja-pre-release`. The hand-back says it has not run. One suite at a time, never two side by side (`nja-architecture`, `references/discipline.md` §1).

---

## Implementation execution model

8. **Run ALL implementation tasks in parallel** as independent sub-agents in a single message with multiple Agent tool calls. The "Shared Contracts" section (already skill-verified by step 4) is what makes parallelism safe; sub-agents must not invent contract variations. Implementers write the specs their task lists and run only those spec files (for example `npx vitest run <file>` inside the package); they never run repo-wide lint, build, or test, and neither does the final verification task. The e2e implementer (step 11) runs nothing. Implementer sub-agents run with `model: opus`.

9. **NO git commits at any point.** No `git add`, no `git commit`, no `git push`, no `git stash`, no branch, no worktree — not in any sub-agent, not between tasks, not at the end of Task K. The user commits after manual verification.

---

## Reshape the superpowers output

10. **Reshape the superpowers output.** After `superpowers:writing-plans` saves the plan, edit the saved plan file in three places:

    a. Replace superpowers' `> **For agentic workers:** REQUIRED SUB-SKILL: ...` header block with exactly this header:

       > **For agentic workers:** Execute this plan only through the execution protocol in the prompt file written by `nja-delegate-implementation`; the executing session never invokes that skill. Dispatch ALL implementation tasks in parallel, in one message. Implementers write and run the tests their task lists (the e2e implementer writes its specs and runs nothing), but there is NO review between tasks. ONE review runs after every task has landed, in the final verification task: the nja-verify audit, the spec review and a look at the running app together, then one fix pass, one check of the fixes, and the e2e run last. No review rounds. NO `git add`, `git commit`, `git push`, `git stash`, branch or worktree at any point. Do not invoke superpowers:subagent-driven-development, superpowers:executing-plans, superpowers:using-git-worktrees or superpowers:finishing-a-development-branch. Steps use checkbox (`- [ ]`) syntax for tracking.

    b. No task has a "Commit" step and the plan never says "frequent commits". Each task's test steps are: write the failing spec → run only that spec file and confirm it fails for the expected reason → implement → run only that spec file and confirm it passes. No commit step. Two tasks are exceptions to this failing-test-first shape: the e2e task (step 11), which writes its specs and runs nothing, and the final verification task (step 7).

    c. Do not present superpowers' "Execution Handoff" menu (Subagent-driven vs Native). The hand-back ends with: "Next: `nja-delegate-implementation`." When the Linear section ran, that line comes after the Linear line; if the Linear section already invoked `nja-delegate-implementation` (its step 3), report the prompt-file path instead. Do not start implementation in this session, even if an execution method was supplied earlier; the planning session stops at hand-back.

---

## E2E task in the plan

11. **E2E task.** When the spec changes a page, route or rendered component AND the repo has an e2e suite (`scripts/e2e.sh` and `apps/web/tests/README.md` exist; see `nja-e2e` § "Before anything: read the repo's own guide"; if none, skip this rule and say so in the plan), the plan MUST contain an e2e task. A plan that needs it and lacks it is incomplete. The e2e task follows this text:

    The plan fixes, before any code exists: the coverage entries as Given/When/Then with ids (next free ids from the repo's coverage document, following nja-e2e conventions), the seed data each entry needs, the visible labels exactly as the app renders them in its UI language, and the `data-testid` names every assertion needs. The test ids go in Shared Contracts so the task that owns the UI adds them. ONE implementer owns the e2e task: it writes the spec files, the seed additions and the not-yet-covered coverage entries, and runs nothing (no stack is up during the parallel round; an unrun e2e spec is expected, not a defect). The final verification task runs the repo's e2e runner once on those spec files plus the existing e2e spec files that visit a route or page the plan changes (found by grepping the repo's e2e folder for those routes; the plan audit leaves that breakage to this run). That run comes last, after the review, the fix pass and the check of the fixes (step 7h), so it runs on the final code. After fixing a failure, only the failing spec files run again. Each failure is triaged as code or test with evidence. A pre-existing e2e spec is never edited unless it also fails on clean HEAD. One that fails only with the new code is a regression when the spec does not ask for the change: fix the code. When the spec does ask for the change, update the assertion to what the spec states and report the edit. A spec written by the e2e task may be edited only when evidence (trace, screenshot, DOM) shows a test defect (wrong selector, label or seed); the edit never changes a Given/When/Then assertion, and a needed assertion change goes to the user. Report every test edit separately. Passing entries are marked covered following nja-e2e.

---

## Plan readiness

12. **Readiness.** A fresh session executes the plan with only the spec and the plan in hand. Anything the plan leaves open, that session decides alone.

    a. **No decision left to the implementer.** Every step names the file, the symbol and the change. A step such as "update the account service" or "handle the error case" that needs a choice the plan does not make is incomplete. Make the choice in the plan, or ask the user (step 3) and record the answer.

    b. **The plan matches the code as it is today.** Every file the plan lists is marked `Create`, `Modify` or `Delete`. Every `Modify` or `Delete` path, and every file, function, endpoint, descriptor or relationship the plan says exists now, exists in the repo; check each one before saving. Every statement about current behaviour matches the code it describes.

---

## Now invoke the plan writer

After absorbing the rules above, invoke `superpowers:writing-plans` to produce the plan body. Apply every rule above throughout — they are not advisory, they are the success criteria. Its Plan Document Header, per-task Commit steps and Execution Handoff menu are replaced by step 10 (Reshape the superpowers output).

## Independent plan audit (after the plan is saved)

Your own check (step 6) is not enough: you read the plan through the reasoning that wrote it. After step 10 (reshape), and before handing the plan back, run ONE audit round with TWO auditors, each owning half of the tasks. The audit looks only for what the implementation's lint, build and test run will not catch; that run is cheaper and certain for the rest. One auditor on a lookup budget runs out before it reaches half the plan; two halves get covered in the same time for about twice the tokens.

1. **Script first.** Run `${CLAUDE_PLUGIN_ROOT}/scripts/nja-plan-check.sh <plan> <repo-root>`. Fix every BLOCKING line and run it again until it exits 0. It costs nothing; never hand an auditor what it already checks.

2. **Two auditors, in one message.** Split the implementation tasks into two halves of about equal plan length, keeping each task whole (the e2e task counts; the final verification task does not). Dispatch two fresh sub-agents (model: opus) that run the `nja-verify` skill in plan mode, one with focus `part: <first half> + plan`, the other with focus `part: <second half>`. Give each the plan path, the spec path, the repo root and the script's output (its `CHECK` lines included), never your reasoning. A plan with three tasks or fewer gets one auditor with no focus.

3. **Read its paraphrase** ("What this plan builds") against the spec. Whatever it describes that the spec does not ask for, or misses that the spec does ask for, marks a part of the plan that is unclear. Treat each mismatch as BLOCKING · recheck and rewrite that part.

4. **Act on each finding by its class** (`nja-verify` § "Finding classes"):
   - BLOCKING · recheck and BLOCKING · fix-only: fix in the plan.
   - NEEDS-CARLO: collect them all and ask the user in ONE message (step 3 of this skill), then record each answer in the plan as a decision, with who decided and the date.
   - DEFENCE-IN-DEPTH and COSMETIC: report them in the hand-back.

5. **One small recheck, only when needed.** When a BLOCKING · recheck fix (or an answer from the user) changed a task, dispatch ONE fresh auditor with focus `tasks: <the changed tasks>`, then run the script again. Fix-only fixes are never rechecked. There is no second full audit. If BLOCKING findings remain after the recheck, surface them to the user instead of declaring done.

When you hand the plan back to the user, prepend a one-sentence confirmation that the script exits 0, that the independent plan audit came back with no BLOCKING findings and a paraphrase that matches the spec (say how many auditors ran and whether a recheck ran), and that the reshape in step 10 was applied (nja header in place, no commit steps, no Execution Handoff menu). If either surfaced anything you could not resolve, surface it explicitly instead of declaring done.

## Linear (when configured)

After the independent plan audit is clean and before handing the plan back, sync the spec and plan to Linear. Run every command from the repo root.

1. **Check the repo.** Run `${CLAUDE_PLUGIN_ROOT}/scripts/nja-linear.sh check`. Exit 2, or `"team": null` in the output, means the repo is not configured: skip this section silently and say nothing about Linear.
2. **Write the two documents.** For each of the spec and the plan, write a temp file under `${TMPDIR:-/tmp}` whose first line is `Source: <repo-relative path of the file>`, then a blank line, then the file's content verbatim.
3. **Issue identifier in context** (from `nja-linear-start` or `nja-linear-capture`): upload both documents to it.
   - `${CLAUDE_PLUGIN_ROOT}/scripts/nja-linear.sh upsert-doc <ID> --title Spec --content-file <spec temp file>`
   - `${CLAUDE_PLUGIN_ROOT}/scripts/nja-linear.sh upsert-doc <ID> --title Plan --content-file <plan temp file>`

   Then, **only if this session ran `nja-linear-start` on that issue**, hand off: invoke `nja-delegate-implementation` with the spec and plan paths and the Linear issue identifier and URL. Starting an issue takes it all the way to delegation. An issue that came from `nja-linear-capture` is queued work: upload, report, and stop.
4. **No identifier in context:** ask ONE question, the same draft-and-confirm question `nja-linear-capture` asks. Show:
   - **Title:** imperative, specific, under ~70 characters.
   - **Description:** markdown, drafted from the spec's intent section.
   - **Priority:** proposed, with a one-line reason (Linear's 1 urgent, 2 high, 3 medium, 4 low, 0 none).
   - **Kind:** `Bug`, `Feature` or `Improvement`, proposed.
   - **Label:** `Brainstorm`, preset.

   Ask whether to create the issue; Carlo confirms or edits in the same answer.
   - **Yes:** write the description to a temp file, run `${CLAUDE_PLUGIN_ROOT}/scripts/nja-linear.sh create-issue --title "<title>" --description-file <file> --priority <N> --label <kind> --label Brainstorm`, then run both `upsert-doc` commands from step 3 against the new identifier.
   - **No:** skip.
5. **Report** the identifier and URL in one line of the hand-back. If any command exits 3, quote its stderr sentence in the hand-back instead; the plan itself is still done.
