# Bist performance review

## December 24 follow-up

I found that even one subtask made its entire list build every offscreen control. Sections over 32 rows now defer nested rows too. The inline editor stays mounted between two row groups so scrolling cannot discard a draft. Only visible rows count toward the animated scroll height. Small sections still use eager layout.

I compared the working tree at `8561ee3` (including the existing Note handoff changes) with this change using the same optimized native harness. The 500-task fixture has 100 parents with four children each, divided evenly across the two lists. I ran both binaries twice, reversing the order. Each number is a median in milliseconds after a warmup.

| Work | First pair, before → after | Second pair, before → after |
|---|---:|---:|
| Initial layout, 500 nested tasks | 3137.773 → 70.661 | 2920.291 → 60.822 |
| Completion, 500 nested tasks | 352.082 → 35.946 | 476.035 → 24.850 |
| Initial layout, 40 nested tasks | 298.815 → 218.089 | 145.021 → 206.701 |
| Completion, 40 nested tasks | 40.057 → 32.354 | 25.226 → 32.062 |

Initial layout was 44–48× faster for the large nested list. Completion did not consistently reach 10×. The small list moved in both directions. These are layout and store operations, not launch times, frame rates, or an app-wide speedup. Deferral moves work to scrolling.

Run `zsh scripts/benchmark-surfaces.sh "$PWD" build/perf/nested --nested` for the new fixture. Replace `"$PWD"` with the earlier source directory to compare with the same harness. The December 19 measurements below use an older baseline.

## December 19 review

December 19, 2026. Five local edits or queries beat 10× at 500 pending tasks. I did not find a defensible 10× multiplier for the whole app. The biggest surprise was how much unrelated task data a single note keystroke read.

## Mixed local workflow

I measured a single elapsed interval, not an average of speedups. The 500-task case cleared 10× whether the outbox started full or empty. The 40-task case did not. The largest gain came from avoiding hundreds of offscreen controls, so the larger fixture actually finished sooner than the smaller one.

| Starting tasks | Pending | Before, ms | After, ms | Speedup |
|---|---:|---:|---:|---:|
| 40 | 40 | 489.784 | 207.894 | 2.36× |
| 40 | 0 | 496.557 | 212.755 | 2.33× |
| 500 | 500 | 3326.125 | 148.584 | 22.39× |
| 500 | 0 | 3496.258 | 142.957 | 24.46× |

Every iteration opens a pre-migrated disposable store and coordinator, refreshes a warm 500-job Bobot queue, mounts the checklist, completes the first task, adds one task, mounts Note, saves a short string, scans 30 local histories and mounts Sessions. It checks task state, note text, session count and pending counts. The scan runs synchronously here, unlike the app's background refresh. Edits use store calls and native layout, not simulated keystrokes or rendered frames. Each pane is mounted separately. Fixture preparation, process startup, network, scrolling and time between actions are excluded. This is a stress test, not a usage-weighted average.

## Local release measurements

Each cell is the old median → new median in milliseconds. Pending means a local record has not yet been acknowledged. The empty queue was simulated with exact-record acknowledgements before timing, not a live network connection.

| Work | 40 pending | 500 pending | 2,000 pending | 500 tasks, none pending |
|---|---:|---:|---:|---:|
| Build Move choices | 0.123 → 0.008 | 16.691 → 0.097 | 275.017 → 0.422 | Not timed |
| Save a short note edit | 1.963 → 0.455 | 19.890 → 0.426 | 74.823 → 0.518 | 0.454 → 0.483 |
| Toggle completion | 4.700 → 0.823 | 48.627 → 3.655 | 194.783 → 13.414 | 29.987 → 4.019 |
| Add a task | 5.613 → 0.879 | 49.565 → 3.991 | 202.252 → 14.302 | 31.056 → 4.315 |
| Reopen local stores | 8.355 → 3.500 | 91.534 → 31.664 | 399.318 → 122.060 | 72.450 → 34.557 |
| Collect pending IDs after edits | 2.332 → 0.056 | 19.158 → 0.455 | 77.149 → 1.790 | 0.892 → 0.049 |

For 500 pending tasks the 95th percentile went from 17.682 to 0.100 ms for Move choices, 22.438 to 0.482 ms for note saves, 54.132 to 5.595 ms for completion, 51.415 to 6.089 ms for capture and 95.084 to 32.751 ms for reopening. Completion and capture cleared 10× at the median but not at the tail. On a separate stress case of 1,200 tasks in one parent chain, reopening went from 989.868 to 78.027 ms. That depth is not an estimate of normal usage.

Pending counts in the headings are starting conditions. ID collection runs after the note, completion and capture edits, checks the ordered result against decoded records and excludes CloudKit engine calls. Note saves with an initially empty queue were slightly slower in this run.

## Native surfaces

These are median milliseconds in optimized Mac test binaries. Initial layout mounts a fresh hosting view in a transparent 360 by 440 window. Completion uses an already mounted checklist with local sync, a 1 ms run loop interval and a layout pass. The fixtures use flat tasks split evenly across horizons with reduced motion. Initial layout does not measure painting or the cost of eventually scrolling through every row.

| Work | Before | After |
|---|---:|---:|
| Initial checklist layout, 40 tasks | 116.399 | 127.301 |
| Completion with checklist, 40 tasks | 23.896 | 20.688 |
| Initial checklist layout, 500 tasks | 1974.376 | 40.246 |
| Completion with checklist, 500 tasks | 292.171 | 13.282 |
| Read previews from 30 local histories | 238.964 | 18.305 |
| Layout inbox with 100 synthetic threads | 26.819 | 16.310 |
| Refresh 500 unchanged Bobot jobs | 2.086 | 0.082 |

The small checklist was slower to mount in these runs. I would not assume the large-list result applies to small lists, hierarchies, or sustained scrolling. The session preview test reads 300 messages per file with 1 KiB of filler per message. Unchanged queue refresh still reads the file. Neither result measures idle CPU.

## What changed

- The macOS Move picker used to build the source subtree and scan for a target for each candidate. It also evaluated the result again for the empty state. `AppStore.parentChoices` now does one traversal and one ordered filter. The inspector shares this traversal but still allows completed parents. Actual drops still validate the destination at commit time. The phone already used a single traversal and has a separate current-parent rule.
- `BistSyncCoordinator.updateSummary` and CloudKit progress now ask SQLite for a count. CloudKit queue preparation reads ordered IDs only. Open, projection and actual upload still validate records. A count or an ID list is not a corruption check. These queries still scan pending flags.
- `BistReplicaBridge.snapshotMutations` compares unchanged tasks before field encoding. Stable-order edits use the same array position. Reorders use an ID index and preserve order-gap repair. Restore, order and label operations retain the record reads they need. SQLite still checks affected records in the write transaction.
- `AppStore.write` encodes one snapshot for both SQLite and the atomic compatibility export. SQLite remains authoritative if export fails. The shared representation uses the readable export format, so SQLite metadata can take more bytes than before. No schema migration, deferred save or weaker durability setting was needed.
- Projection resolves each parent chain once and retains the largest-UUID cycle cut. Completion counts open children once instead of scanning every task at each level. Live inspector drafts skip collecting IDs from up to 100 undo snapshots.
- Opening a replica reuses its validated records once. An order index lets appends check all positions without decoding every body. Writes update the index, rollback invalidates it and SQLite data versions detect commits on other connections. Both caches cost memory. Projection now uses the task fields it validated. Canonical UTC dates use a faster formatter with a round-trip check on read and a legacy fallback.
- Flat checklist sections above 32 rows defer offscreen rows. I tried lowering that threshold, but scrolling through 40 tasks in a debug panel took roughly 255 ms instead of 80 ms over 20 steps. I kept small sections, hierarchies and inline entry eager to protect scrolling, disclosure and focus.
- Session parsing splits bounded byte buffers and formats the last preview rather than every message. Inbox sections share one classification pass. Bobot still opens and checks the file on refresh but reuses the validated ledger for identical bytes.

## Remaining costs

1. Task edits still validate and serialize the whole compatibility snapshot. Large captures also compare stored order. Reordering many rows can still produce many writes.
2. Reopening still validates the database, reads the compatibility file and snapshot, projects records and repairs the export. Measure first usable frame separately before changing startup or recovery.
3. The Mac checklist builds both horizons and can repeat work for collapsed rows. The phone also builds per horizon. The panel checks cover event handling and redundant updates, not a frame-time distribution. Deferred layout shifts some work to scrolling.
4. Sessions refresh T3 while visible and periodically enumerate history on a utility task. History limits parsed files but sorts the full list. The T3 query caps rows but repeats latest-message lookups. Bobot polls its ledger every two seconds. Measure idle CPU and large synthetic session trees before changing freshness or file checks.
5. Supabase pulls are paginated but nonempty pages trigger projection. CloudKit still needs full bodies for actual sends. The relay, authentication, file inboxes, Python helpers and separate tunnel checkout were not live-load tested. No network, iPhone hardware, memory, battery or installed-app speedup is claimed.

## Verification

The release build and strict signature check passed. The last standard test run passed with isolated session roots, including 388 core, 163 view-state, 39 panel and 70 storage checks, sync, recovery, ordering, authentication, phone editing and project checks. I separately ran the expanded native disclosure test for scrolling and inline entry at the last deferred row. Earlier runs had intermittent panel, caret and first-click failures. The optional Note UI suite and live cloud services were not exercised. I did not replace the installed app.

## Reproduction

Apple M5, macOS 26.7, Swift 5.10, `-O`, arm64 macOS 14 target. The baseline was `6346c0b0ab1eb2f65c21c15b35c8d05bd7705601`. Pre-existing input and panel edits were outside the local benchmark source set and held fixed for the native comparison. Use `zsh scripts/benchmark-local.sh` for the current implementation. To reproduce the comparison from this checkout, run the following in zsh.

```zsh
original=$(mktemp -d)
git archive 6346c0b0ab1eb2f65c21c15b35c8d05bd7705601 Shared/Sources Sources | tar -x -C "$original"
xcrun swiftc -D BASELINE -O -target arm64-apple-macosx14.0 -I "$original/Shared/Sources/CSQLite" \
  "$original"/Shared/Sources/BistSync/*.swift \
  "$original"/Sources/{BistCore,LocalInbox,NoteStore,BistSync,CloudKitSync,SupabaseAuth,SupabaseAccount,SupabaseSync}.swift \
  Tests/LocalPerformance.swift -lsqlite3 -o "$original/baseline"
"$original/baseline"
cp Sources/{BistApp,NoteView,PanelGeometry}.swift "$original/Sources/"
zsh scripts/benchmark-surfaces.sh "$original" "$original/surfaces"
zsh scripts/benchmark-surfaces.sh
"$original/surfaces" --workflow
build/perf/surfaces --workflow
```

`Tests/LocalPerformance.swift` uses disposable stores, fixed starting IDs and dates, real synchronous persistence and no bundled sync configuration. It checks counts, reopened tasks and the exported note. Created dates allow one microsecond of round-trip error. Move times one empty-query candidate calculation on each build, not opening or painting the popover. Notes grow by one ASCII character per edit. Completion alternates on the last root. Capture appends 22 tasks including warmup. Reopen constructs the stores and coordinator in the same process, not a cold process launch.

The final local runs alternated current and baseline. Each process discards one warmup per operation, then takes 21 edit and ID collection samples, nine Move samples and seven reopens. Reported numbers are medians of three process medians or three nearest-rank p95 values. With fewer than 20 samples p95 is the observed maximum. Tests and compilation ran concurrently for part of the comparison. Treat small differences as noise, not guarantees.

The surface harness adds `-D BIST_TESTING` to use its own entry point. It takes five samples for history scans, checklist mounts and mixed workflows, seven for mounted completion and inbox layout, and 21 for queue refresh. Run each binary three times. All fixtures use temporary directories and disable bundled sync defaults. Surface and workflow measurements preceded the final CloudKit ID change, which those offline paths do not invoke.
