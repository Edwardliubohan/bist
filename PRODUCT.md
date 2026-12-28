# Product

<!-- impeccable:product-schema 1 -->

## Platform

macos and ios (native SwiftUI, with an AppKit floating panel on Mac)

## Users

One person (the owner) who runs several coding agents at once (Claude Code, Codex, ChatGPT "Bobot") through T3 Code and the CLIs, while doing their own work in other apps. Inferred from the README and the redesign request, they glance at bist between other tasks, so the panel must answer "does anything need me?" in a second and let them reply without switching apps. The owner wants short, front-loaded information.

## Product Purpose

A small always-available corner panel that organizes the owner's life into projects. It holds a personal checklist (Tasks), an inbox of agent threads (Sessions) and a scratchpad (Note). Success is that agent work never stalls unnoticed and the owner never has to hunt through T3 or terminal windows to learn what changed.

## Positioning

bist sits in the screen corner across all Spaces and reads local agent state (T3 projections, Codex and Claude session files, the Bobot queue) without accounts, servers or background services. It joins the owner's own tasks to the agents doing them.

## Operating Context

- Collapsed 48 × 48 corner control. The expanded panel starts at 680 × 600 points, resizes from native edges and remembers the chosen size across launches. It fits smaller screens without losing the preferred size. Hover preview of outstanding tasks.
- Sessions refreshes T3 state every 3 s and local history every 20 s while open.
- Replies go through T3's `thread send` CLI or `codex exec resume` / `claude --resume --print`. Structured questions and permission approvals must be answered in T3.
- Opening an update archives its displayed revision. Unanswered questions stay in the inbox until a reply or "Doesn't need me". A snooze hides one until its time, or until the thread moves.

## Capabilities and Constraints

- Projects (a tag plus goal, note, milestones and brief) in a left rail on every screen. New work files itself, and a manual choice always wins.
- Navigation is spatial. A project opens out of its card and closes back into it while tabs and the rail move the way you went. Surfaces stay neutral, and project color lives in the symbol, its ring, and the heading and edge of inbox groups. Reduce Motion and keyboard navigation skip the movement.
- Tasks with Me and Agent columns, nesting, labels, Short term / Longer term, Past tasks, Undo.
- Overview without a project is today's page. One big thing, then due today, then to do. Due dates and time estimates stay on the Mac.
- Projects can be archived and restored. Archiving never deletes and is local to the Mac.
- Sessions collections are Inbox (only what needs the owner, grouped and tinted by project), Activity (Running, Updates, Bobot results), Archive, Local history, Saved links (Links). Bobot jobs with questions and results.
- bist only has each thread's latest response excerpt, not full history.
- Must respect Reduce Motion and Reduce Transparency, keyboard navigation (⌘0–3, ⌘N, Escape, Tab), and never take Accessibility or Screen Recording permissions.
- System font only (README commitment). Optional Supabase or private CloudKit sync for tasks, tags and notes. One chosen service at a time, with account-scoped access and explicit opt-in.
- iPhone uses a full-screen native task list, scratchpad and settings. Agent sessions and control stay on Mac.
- Both platforms work offline. SQLite edits and pending changes commit together. Supabase sync works in ordinary builds with a configured project and sign-in. CloudKit requires configured Apple signing and capabilities.

## Brand Commitments

- Name `bist`, lowercase.
- A folded persimmon ribbon forms the lowercase `b` in `Assets/bist-mark.svg`. Hover curls the stem over the fold. Opening sends the lower end around to the top of the stem in one centered sweep. In the open panel, hovering tucks the tip inward and highlights the close button. Pressing deepens the highlight. Closing retraces the opening sweep in reverse without moving the button. Reduce Motion keeps the ribbon still.

## Evidence on Hand

Real local T3 threads and demo tasks (`--demo`). No testimonials or usage metrics exist and none should be invented.

## Product Principles

1. What needs the owner comes first, always.
2. Glanceable before readable, readable before complete.
3. Never act on the owner's behalf silently (no auto-send, no approvals).
4. Quiet when nothing is happening.
