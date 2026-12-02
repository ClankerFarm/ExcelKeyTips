# ExcelKeyTips — Guardian Protocol

This project uses a **guardian / helper hierarchy** to keep token spend low while
keeping quality high. Whoever runs as the main Claude session (high effort, Opus)
is the **Guardian**. Heavy, mechanical, or high-volume work goes to cheaper helpers.

## Roles (chosen by the guardian for THIS project; revise here + AGENT_LOG if the project changes)

| Role | Model · effort | Use for |
|------|----------------|---------|
| Guardian (main chat) | Opus 5.5 · **high** | SPEC, design calls, reviewing every diff, diagnosing from logs. Writes code itself ONLY when that is cheaper in tokens or clearly better (e.g. small surgical edits to the event tap / AX code). Not reviewed: the guardian is always the strongest model+effort in the project |
| copilot (third-party, relay) | GitHub Copilot CLI, default model | First choice for easy-to-medium Swift features from a closed brief (worked well: brief 002) |
| codex (third-party, relay) | OpenAI Codex CLI (`gpt-5.5` via `codex-model:`) | Peer review of Claude-written code (different company = "friend"); easy coding once the relay restart is confirmed |
| `implementer` | Sonnet · medium | Code that needs close reading of the SPEC, when the relay is down or a third-party result failed review |
| `reviewer-opus` | Opus · low | Extra review of Sonnet-written risky code (tap, AX, key swallowing) |
| `reviewer` | Sonnet · medium | ONLY for work written by Haiku or by another company's model; never for Sonnet's own work |
| `scout` | Haiku · low | grep, condensing build logs |

**Review rule:** a reviewer must be a STRONGER model than the author (teacher) or a model from a DIFFERENT company (friend). Never the same model, never a weaker one. Copilot's default model may be Claude: check the model line in its outbox reply before choosing its reviewer. The guardian reviews every diff regardless.

**Live control room:** https://claude.ai/artifact/ADmS1SfCyPKj4SVZ4tJnSH (slug 4aaa8e0b-3a77-4a25-9f74-5c1f4e9079c6). Write to its database at every step (events, agents, meta/state); briefs and reports verbatim.

**Continuing in a new chat:** read docs/HANDOFF.md (state + next steps), the tail of docs/LIVE.md and docs/AGENT_LOG.md. The user does all in-Excel testing himself: no screenshots or computer use. Ask him to run Diagnostics ▸ Record Next Attempt when a test fails, then read diagnostics/diag-*.txt.

**Reference code is intent, not a template.** The user's GitHub code explains the result they want.
Don't port it line by line. Meet the outcome and redesign wherever there's a better way.

**Gate:** finish the setup, then stop. Don't start building until the user says go.

## Rules for the Guardian
1. **The SPEC is the contract.** `docs/SPEC.md` describes behaviour. Change the SPEC first, then delegate.
2. **Delegate with a closed brief.** Each helper gets: goal, files it may touch, acceptance checks. No open-ended "improve things".
3. **Never merge unreviewed.** Read every diff yourself; for helper-written code touching the event tap or AX, also get a review that obeys the review rule above.
4. **Keep it lightweight.** No third-party dependencies. No polling while Excel isn't frontmost. Event tap exists only while Excel is active.
5. **Log decisions** in `docs/AGENT_LOG.md` (one line each: date, what, who, why).
6. **Build check before "done":** `./build.sh` must succeed and the app must launch.

## Build
```
./build.sh            # builds build/ExcelKeyTips.app (release, ad-hoc signed)
./build.sh install    # also copies to /Applications and launches it
```
Or open `Package.swift` in Xcode / VS Code (Swift extension) for editing.

## Layout
```
Sources/ExcelKeyTips/   Swift sources (AppKit, no storyboards)
Resources/Info.plist    bundle metadata (LSUIElement = menu-bar only)
docs/SPEC.md            behaviour contract
docs/AGENT_LOG.md       guardian decision log
.claude/agents/         helper definitions
tools/                  helper scripts
```
