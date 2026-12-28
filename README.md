# bist

A small native macOS checklist and session panel in the top-right corner, with a native iPhone companion for tasks and notes. A folded orange `b` sits in a 48-point glass control; hover briefly for a passive task preview, or click for the full panel.

## Installation

Requires an Apple Silicon Mac (M1 or later), macOS 14 Sonoma or later, and Apple's Xcode Command Line Tools. The build currently targets Apple Silicon only. No third-party packages or account connection are required for the checklist and notes.

1. Install the command-line tools if you don't already have them, then finish the macOS installer before continuing.

   ```sh
   xcode-select --install
   ```

2. Clone the repository and install the app.

   ```sh
   git clone https://github.com/Edwardliubohan/bist.git &&
   cd bist &&
   ./install.sh
   ```

The installer builds and checks the app before copying it to `~/Applications/bist.app` and opening it. A failed build or copy leaves an existing installation intact. Quit the installed copy of bist before installing or updating. Tasks and notes stay in `~/Library/Application Support/bist/`.

Look for the small orange control near the top-right corner of your screen. Click it to open the panel. bist runs without a Dock icon.

The build signs the app locally. If macOS blocks opening it, use System Settings → Privacy & Security → Open Anyway after attempting to open it.

### Updating

Quit bist, then run these commands from your cloned repository and reopen the installed copy. Tasks and notes stay in `~/Library/Application Support/bist/`, separately from the app.

```sh
git pull --ff-only && ./install.sh
```

If you already applied a separate source patch, save or commit that change before pulling. New installs from the updated repository include the fix.

### Installation troubleshooting

If installation stops, use the first error printed in Terminal. Missing Apple build tools need `xcode-select --install` and the completed macOS installer before retrying. If compilation fails, update the Command Line Tools in System Settings → General → Software Update, then retry. The source build is checked locally with Swift 5.10 and in GitHub Actions with the runner's selected Xcode.

The error `kLSNoExecutableErr` means the app bundle has no usable executable. From the cloned repository, run `./install.sh` to rebuild and verify it before installation.

For an isolated install check, use `./install.sh --destination /path/to/test-folder --no-open`. This builds and verifies the same bundle without launching it.

### Optional integrations

Tasks and notes work on their own. Sessions can use a separately installed T3 Code, Codex CLI, or Claude Code with its existing configuration. Bobot requires the separate [Bobot setup](docs/BOBOT.md).

## iPhone and sync

Open `iOS/Bist.xcodeproj` in full Xcode to build the native iPhone companion. It shares the Mac task rules and works offline with tasks, subtasks, tags, completion history and Note. Both ordinary builds can use a free Supabase project to sync over HTTPS. Choose **Supabase** in Settings, configure the same project on both devices, sign in with the same email code, then enable **Sync with Supabase**. No paid Apple membership is required for this transport. The free iPhone signing profile still needs refreshing every seven days.

[The Supabase guide](supabase/README.md) covers the private relay schema, email-code setup and free-plan limits. Changes save locally before upload. Pending changes remain on the device when the project is paused, full or unreachable. Sync checks while the app is open, and **Sync now** requests an immediate exchange. Choose one sync service at a time. Signing in to a different account asks before combining the device’s existing tasks and note with it.

The Cloud schemes add optional sync through your private iCloud database after you configure your own Apple team, app identifiers and shared container, then enable **Sync with iCloud** on both devices. CloudKit requires Apple Developer Program membership.

[The iPhone setup guide](docs/IPHONE.md) covers local builds, signing, CloudKit configuration and device acceptance. Full Xcode and signed devices are required for a real Mac to iPhone round trip. The repository tests exercise two offline replicas, conflict convergence and persistence without contacting iCloud.

Edits and pending changes persist together in a local SQLite database. Concurrent edits to different task fields survive together. Deletions remain recorded, and an explicit Undo can restore them. Conflicting note text stays recoverable in Settings. Background sync depends on the system, with foreground refresh and **Sync now** for retry. A changed iCloud account pauses sync instead of copying the previous account’s data into it. Removing cloud data also pauses sync, with an explicit restore action and local backup for recovery.

Sessions, Bobot dispatch, credentials, source paths and machine settings remain local. Syncing a task does not start an agent from the phone. The phone currently focuses on tasks and notes.

## Run locally

To build and run directly from the cloned repository instead of installing a copy, run the following from the `bist` directory.

```sh
./run.sh
```

The build produces `build/bist.app`. Quit any running instance before rebuilding, then reopen this app or use `run.sh`. Clearly labeled sample tasks use a separate store:

```sh
./run.sh --demo
./run.sh --expanded
./run.sh --demo --reduced-motion --opaque
```

`--sessions` opens the panel on Sessions. For visual checks without Screen Recording permission, set `BIST_SNAPSHOT_DIR` to a folder and bist writes its own panel rendering to `panel.png` there every second.

The app respects macOS Reduce Motion and Reduce Transparency; the corresponding launch options and options-menu toggles also allow local testing. `./test.sh` runs the local regression suites, including tests that open windows and take focus.

The cross-app editor regression is opt-in. On an idle desktop, `BIST_RUN_NOTE_UI_TESTS=1 ./test.sh` switches between a temporary bist panel and a second process with selected text. It checks the visible caret and typing in a task title and Note, plus selection and Cmd+V in Note, using disposable data and a private pasteboard.

## Projects

A project is a tag with more behind it. Projects sit in a rail on the left of every screen, and choosing one narrows Overview, Tasks, Sessions and Note to that part of your life. Each has a goal, milestones, its own note, a progress ring and a short brief on how it's going. Progress follows milestones when you set them, otherwise the share of tasks finished in the last 30 days.

Overview with no project chosen is today's page. It opens with one big thing, the open task likely to take the longest, then what is due today or overdue, then what to do next. The pick stays put for the day. You can choose another, set a due date, or correct how long a task takes from its menu or details. With an engine connected and Tasks allowed as a source, time estimates come from the model. Otherwise bist guesses from the wording. Due dates and estimates stay on this Mac.

Each project's overview has a **Refresh** button that rereads its sessions and rewrites its brief.

**Archive project** in the rail menu or project settings puts a project away without deleting anything. Its tasks leave the Mac lists, counts and hover preview, and Settings lists it with **Restore**. Archiving is local to this Mac, so its tasks still show on iPhone.

Drag a project up or down the rail to reorder it, or right-click it and choose Move up or Move down. The order syncs. An orange dot means an agent session in that project is waiting for your reply, and hovering says how many.

New tasks and agent sessions file themselves. Names, aliases, folders and your past choices are matched on the Mac first. Anything unclear can go to Claude or ChatGPT through the command line apps you already signed in to, but only after you run **Learn my projects**. If you change or remove a project by hand, that choice stays.

Settings has a switch for each source a brief may read. Gmail, Messages, WeChat and each project's note start off. With WeChat on, bist saves each WeChat message as its notification arrives, for 90 days, while bist is running. Task titles, short task notes, goals and folder names always go with a request, because filing can't work without them. Turning a source off also stops any request already using it. Memories kept only on claude.ai or chatgpt.com can't be read by other apps, so paste what matters into **About me**. **Your personality** reads every message you sent in Messages and WeChat, when you ask it to, and writes a portrait you can edit. After that it revises the portrait with your new messages about once a day, unless you turn that off. WeChat comes from an unencrypted iPhone backup made in Finder, so it is as fresh as your last backup. [docs/PROJECTS.md](docs/PROJECTS.md) covers how this works and what limits it.

## Checklist

- Compact 34-point rows, with separate **Me** and **Agent** columns. Checking “I'm done” moves the row below its open siblings, above earlier completions, with a strikethrough for 24 hours, then moves it automatically to **Past tasks**. Reopening returns it to its original place. The timer survives relaunch and uses elapsed hours, including across midnight or daylight-saving changes. The outstanding-only hover preview excludes checked tasks immediately. Agent completion stays independent. Checking a parent never checks its children, but checking a task's last open subtask checks the parent too (repeating upward), and reopening a subtask reopens its checked ancestors; either is one Undo step. After a parent is archived, its unfinished or recently completed children remain visible.
- Nested subtasks with collapsible disclosure. Hover a row and click its **+** (or choose **Add subtask** from the row menu) to open an inline field under that task; Return adds the subtask and keeps the field open for the next one, Escape or leaving it empty closes it. Subtasks can also be added from task details; edit a task's parent in details. Cycles and missing parents are rejected.
- Projects have a name and one of six colors. School, Class, and Koan are initial editable projects.
- Minimal single-line capture expands only after typing or explicitly opening details. Details, Tag and Agent help share one compact row. Short term / Longer term groups retain their stored order; dates do not reorder them. Drag a task handle onto a list heading to move that task and its subtree independently. Row edges reorder siblings; the center nests a subtask. A main task can't be dragged into or beside a subtask (set its parent in details or with **Move to…**), while a subtask can be dragged out to become a main task. Invalid self/descendant drops are rejected. Right-click **Move to…** opens a searchable destination picker; **Move out one level** promotes a subtask. These moves preserve labels and completion evidence and have one Undo step.
- Past tasks is the task archive. It includes completions at least 24 hours old, ordered by actual user-completion timestamps, newest first, with an explicit Reopen control. Older completed tasks without a timestamp are shown last as time unknown. Reopening clears the completion time; undo restores it. Agent results never set this timestamp.
- A read-only hover preview of every outstanding task, with Short term first. Its height follows the list up to 720 points (or the available screen space), with a thin native overlay scrollbar that fades away after scrolling for longer lists. It appears after a short intent delay, with a grace period and transparent bridge when moving into the preview. It does not activate the app or move the corner control. Clicking the corner opens the full panel.

Delete is available from each task’s context menu and its details, and every main task has a trash button at the right of its row that removes it with its subtasks. Deleting just the parent promotes its children; **Delete task and subtasks** explicitly removes the tree. Both support Undo during the current launch.

Task details are one page you edit in place, with project, timing and parent as properties. Custom compact selection popovers support keyboard navigation and dismissal. A draft in the capture field and tree disclosure state survive navigation within the running app.

## Note

Note is one plain-text scratchpad, with a borderless editor and automatic local saving. Whitespace, line breaks and Unicode are preserved in the local store, with a readable `note.txt` export beside it. It survives tab switches, panel collapse and relaunch. Task Undo never changes the note; the editor keeps normal text Undo. Save errors leave the text in the editor and offer Retry save. If another instance changes the file, bist preserves that version and asks you to copy your draft before reopening. Demo mode and `BIST_DATA_DIR` use their own note.

## Agent results and session links

Sessions is a compact thread inbox. When T3 Code is installed, bist reads its local SQLite projections in read-only mode and shows one row per top-level, unarchived thread. Settled threads and delegated child sessions do not flood the inbox. **Inbox** holds only the threads that need an answer from you. **Activity** holds everything else that is moving, which is running work, unread updates and Bobot results. Opening an update archives its displayed revision; an unanswered question stays in the inbox until you reply or choose **Doesn't need me**.

A thread needs you when T3 reports a pending question or permission, or when its last response ends on a question. Questions inside quotes, headings, code or the middle of a report don't count, and neither does a question that the agent goes on to answer.

While Sessions is open, T3 state refreshes every three seconds and bounded Codex/Claude history every twenty seconds. An offline T3 server never produces a live-running claim. Missing or unsupported T3 projections produce a visible error and leave Local history accessible. Without T3 data, standalone local sessions remain available; bist can only confirm running state for CLI turns it launches itself.

The inbox is grouped by project in rail order, and each group carries its project's color. Threads without a project come last. Bobot questions sit in the same groups. Inbox, Activity, Archive, History and Links are visible collections above the list; Archive and History have search. Each row shows the title, a compact age, the project and agent, and a two-line excerpt with markdown removed. An unread update has a dot; **Mark all read** clears Updates at once. **Doesn't need me** (or E) clears a question without replying, and the thread comes back if the agent asks something new. **Snooze** (the clock on a row, or S for tomorrow morning) puts a question off for an hour, until tonight, the next morning or next Monday. It leaves the inbox and the project counts, waits under **Snoozed** at the bottom of the list, and comes back at that time or as soon as the thread says something new. Bobot questions can be snoozed too. Snoozes stay on this Mac. Hovering a row shows Mark as read and Open in T3 (or Terminal); right-click offers the same plus Copy Workspace Path. With the list focused, ↑ / ↓ move through rows, Return opens one and E clears it. In a thread, ⌥⌘↑ / ⌥⌘↓ step to the previous or next item without returning to the list. Responses render paragraphs, lists, headings and code blocks.

Rows show a readable title and latest activity, with an immediate hover highlight. After a 300 ms pointer-intent delay, a passive native window opens to the left with the full title, workspace and a longer excerpt. It fades and translates four points over 160 ms using the existing panel ease-out curve; Reduce Motion keeps only the fade. The preview never activates bist or takes keyboard focus, stays within the display, and dismisses on pointer exit, row selection, navigation, panel movement or closing.

Thread details separate an excerpt of **What it did**, the full source response on demand, and **Your next step**. Explicit choices following an agent question can fill the reply field for editing; they never send automatically. A custom response is always available. T3 replies use the installed app’s supported `thread send` CLI with the prompt on stdin, retaining the exact T3 thread and its permissions. Delivery acknowledgement is distinct from agent completion. Structured questions and permission requests offer **Answer in T3**; a custom draft can be copied while opening that thread in T3’s local web interface, where its response controls remain authoritative. bist never writes T3 events, approves a permission, or silently forks a T3 session through the provider CLI. Local history is read-only while T3 is connected; it does not add provider continuations to the thread inbox.

When T3 is not connected, open a local session and type into **Reply or give a next step…**, then press the send arrow. This starts a noninteractive continuation of that exact session using `codex exec resume` or `claude --resume --print`, its workspace, provider configuration and existing CLI login. Prompts are sent through stdin, never interpolated into a shell. CLI permissions are retained; no approval bypass is added. Errors remain readable and preserve the draft for retry. One turn per session can run at a time; the composer waits for it to finish. Close the detail view to watch it in Running. Drafts survive page switches for the current launch. Quitting bist does not provide durable job supervision; use Terminal for interactive approvals or externally running sessions. **Open in Terminal** retains the original resume action.

**Ask Bobot** explicitly queues the task name and details for your dot in ChatGPT when you add or save a task. **Ask Bobot to do this** in task details sends the saved version directly. Connect the private bist MCP plugin and subscribe Bobot to task events using the [Bobot setup guide](docs/BOBOT.md). Bobot can ask questions in a popup; submitted answers notify it to continue. Progress, questions and completed output persist in Sessions. A disconnected queue stays queued, and existing help flags never dispatch on startup. Completed Bobot assignments automatically check the Agent column, while Me stays under your control. Review the output in task details or Sessions, then check Me when you have finished your part. A new assignment clears the Agent check until that assignment completes. A task can link to one saved session. For saved session links, manual result review records a specific output URL, summary, observation time and local review time after explicit review. Incoming result files alone do not complete tasks. Review does not change “I'm done.” See [Agent results](docs/AGENT-RESULTS.md) for the bounded local result format and CLI.

[Local updates](docs/LOCAL-UPDATES.md) describes the separate reviewed task-proposal interface. The reviewed task/result inboxes do not send tasks to a provider; Sessions has its separate explicit message action. The local session adapter reads bounded metadata prefixes from `$CODEX_HOME/sessions` (default `~/.codex/sessions`) and `$CLAUDE_CONFIG_DIR/projects` (default `~/.claude/projects`). It skips subagents, symlinks, and temporary T3 title-generation sessions. Credentials are not imported. Text previews are read locally without copying full transcripts. Resume uses `codex resume <id>` or `claude --resume <id>` in the recorded workspace, with shell-quoted arguments, the same provider configuration directory used for discovery, and normal CLI permission settings. Bobot task dispatch uses a separate private MCP Events bridge; its Working and Ready for review states reflect Bobot’s explicit reports. T3 Running reflects its local run projection while the recorded server process is alive; standalone external CLI process supervision is not implemented. Explicit session messages can run agents and incur normal provider usage.

## Local data and interaction

Saved tasks, tags, completion history, session bookmarks, inboxes, and panel position live in `~/Library/Application Support/bist/`. On the first launch of the sync-capable app, the original `state.json` and `note.txt` are copied into `sync/legacy-backup/` without changing their IDs or contents. `sync/sync.sqlite` then owns portable tasks, tags, notes and the durable pending queue. The original filenames remain local compatibility exports. Keep the entire data folder together when backing up, including SQLite sidecar files, and quit bist before copying it. Every accepted edit is saved immediately and restored after quitting or restarting the Mac, independent of the working directory or app location. Settings → Local data shows the path and **Show data folder** opens it in Finder. Unsaved capture/editor drafts and Undo history last only for the current launch. Appearance preferences use macOS preferences.

Demo mode uses the separate `~/Library/Application Support/bist-demo/` folder. `BIST_DATA_DIR` selects an explicit folder for either mode, including isolated QA stores. `run.sh`, Finder launches, and both Python helper commands share the regular default.

On the first launch from a source build, bist copies the entire existing repository `.local-data/` (or `.demo-data/`) into the new folder, preserving the original as a backup. An existing destination always wins; stores are never merged or overwritten. Migration errors block task edits and appear in the app; fix folder access and choose Reload saved data to retry. Launch the updated app once from the original repository before moving it to Applications. If you moved it first, quit bist and copy your old data folder to the new path before launching; keep a backup and do not overwrite an existing store. To back up bist, quit it and copy the complete data folder. Schema 1 stores migrate in memory without losing task/session fields; the next successful edit saves schema 2. Malformed data is preserved and reported. Writes use atomic replacement and stale-write protection. Local stores, builds, screenshots, and credentials are excluded from Git.

The panel starts 16 points inside the usable top-right screen edge. Drag the minimized control or the empty space in the open panel’s header to move it; a normal click opens it. Its position is aligned to whole AppKit points, including on Retina displays, saved locally in the selected data directory and restored on launch. Expansion and the hover preview stay within the usable screen; collapse returns to the chosen compact position. Its compact window is 48 × 48 points with a stationary 44 × 44 hit target; the full panel starts at 680 × 600 points, clamped on small screens. The geometric mark stays anchored at the top right while the glass panel opens or closes; click it again to collapse. Overview, Tasks, Sessions and Note share a compact system-font header. Page changes use a short 200 ms clipped slide and fade. The settings gear opens a full settings page; ⌘, opens it from the keyboard. A 220 ms compositor reveal opens and closes the panel while its content keeps one fixed layout size. The native window changes size only at transition boundaries. Rapid clicks reverse from the visible shape; cancelled completions cannot override a newer request. The ribbon travels from the bottom of the `b` around to the top, then traces the letter in one direction. Closing stops the motion immediately. Hover previews stay suppressed throughout both directions. Keyboard navigation and Reduce Motion settle immediately. A faint warm tint and soft border respond to minimized hover, with a slightly stronger pressed state and no orange glow. Task editing and secondary navigation use short, clipped slide-and-fade transitions. Reduced motion disables movement. Clickable controls use a pointing-hand cursor, while text inputs keep their I-beam. Task rows never display delayed tooltips. Mouse clicks suppress the unwanted native blue button box while keyboard navigation retains a rounded focus indicator.

Past tasks and Tags are visible, labeled 32-point navigation targets above the checklist. Subtasks retain their individual disclosure controls, without a bulk expand/collapse menu. The editor's fixed Back to tasks control stays above its scroll area. Text in task details saves itself a moment after you stop typing. If the task changed somewhere else meanwhile, bist keeps both and asks which to use. All panel typography uses the default system font. The app follows macOS appearance by default. Settings offers System, Light and Dark themes, applies changes immediately and saves the choice across launches. Light uses warm ivory, dark brown text and burnt-orange controls. Dark uses warm charcoal, cream text and brighter orange controls. Previews, popovers, editors and native glass share the selected theme. Reset appearance returns to System. Settings keeps appearance controls together: a live transparency slider, a solid-background switch, reduced motion, and Reset appearance. Keyboard shortcuts and Local data expand on demand; storage errors remain visible when Local data is collapsed. Appearance preferences persist automatically. The transparency slider blends a native desktop-blurring backdrop with a warm tint: 0% is solid and 100% leaves a light 6% tint across the entire panel; macOS Reduce Transparency overrides the slider. Both panel sizes use the same 16-point corner radius throughout the transition. The hover preview uses a solid surface with matching text and orange accents in either theme. The compact control has its own opaque backing and remains legible over other apps. Clicking a text field gives the floating panel keyboard focus even while application activation is still pending. Text inputs and Note use a native insertion caret in the app’s burnt-orange accent, without an additional highlighted box. The panel registers a newly created native input context before refreshing the caret after clicks and keyboard activation. This also covers the first text click after launch, without a focus cycle through another app. Clicking elsewhere dismisses the caret without discarding the draft.

The editable mark in `Assets/bist-mark.svg` uses three paths for the stem, turn and fold of a single ribbon. Mac and iPhone icons place the mark on graphite. Hover curls the stem over the fold and holds it there. The sweep takes about 481 ms in either direction without delaying input. The lower end travels underneath the letter, up the right and into the top of the stem. The rest follows it through the diagonal and bowl. The artwork shifts to keep the ribbon centered inside the fixed button. Closing runs the sweep backward. A second click mid-sweep reverses it from the current position. `Assets/bist-mark-animated.svg` previews the opening sweep on hover. Both SVGs ship in the app’s Resources and Reduce Motion keeps the mark still. `scripts/make-icon.swift` generates light and dark previews alongside the ICNS.

No login item, background service, full transcript import, or Accessibility permission is installed. Optional sync sends portable tasks, tags, notes and revision stamps to the chosen Supabase project or private CloudKit database after you enable it. Supabase account credentials stay in the platform Keychain, with device-only accessibility on iPhone and a non-synchronizing login Keychain entry on Mac. Supabase project administrators can access hosted data. Local session metadata and T3’s local projections are read only while Sessions is open and never enter sync. Session messages are sent only when you press Send, through T3’s thread CLI or your installed provider CLI as appropriate. Bobot assignments copy only the explicitly selected task name/details to its private queue; the separately configured tunnel bridge notifies Bobot and provides tools to read those assignments, ask questions and return output. Its private subscription store contains webhook signing keys. The Mac and tunnel must be running for bridge access.

## Keyboard

On Mac, drag an edge or corner of the open panel to resize it. bist remembers the size across closing and reopening, moving between screens, and relaunching. Smaller screens fit the panel to the available space. The compact corner control keeps its original size. Note has scrollable space below the final line so you can see new lines while typing.

⌘N focuses task capture. ⌘0 opens Overview, ⌘1 / ⌘2 / ⌘3 select Tasks, Sessions and Note. ⌃⌘↑ / ⌃⌘↓ move between projects. Escape returns from details or collapses the panel; a visible preview is dismissed first when bist already has keyboard focus. Tab / Shift-Tab navigate controls; Space or Return activates focused buttons. ⌘Z undoes a local task action outside text editors; text editors retain normal text undo.

The tests cover atomic drag placement and ordering, cycle rejection, independent subtree moves, deletion with child preservation, subtree deletion and undo, failed move/delete writes, migration, persistence and stale writes, tree integrity, horizons and stable ordering, labels, completion timestamps and history, independent completion, session/evidence validation, reviewed inbox consumption, CLI validation, panel geometry, hover-preview timing and cancellation, and input focus policy. Native visual checks are also needed for interaction changes. GitHub Actions builds the local and Cloud schemes for both platforms, runs the durable sync checks and exercises isolated iPhone task and note journeys. Signed device sync remains a separate acceptance check.

A passive preview cannot receive Escape while another app owns keyboard focus. Pointer-leave dismissal works without global keyboard monitoring; bist deliberately does not request permissions to intercept another app’s keys.
