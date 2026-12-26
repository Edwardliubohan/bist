# Projects upgrade

## The idea

bist had three rooms (Tasks, Sessions, Note) and no sense of what any of it was for. Projects become the spine. Every room can be seen through one project or through everything.

A project **is** a tag. I considered a separate project type and decided against it, because all four existing tags (School, Koan, AI Research, Condo) already were projects. One concept also means names, colors and membership keep syncing to iPhone with no schema change. Goals, notes, milestones and briefs stay on this Mac.

## Structure

```
┌──────────────┬───────────────────────────────┐
│ Everything   │ Overview  Tasks  Sessions Note│
│              │                               │
│ ◔ Koan     3 │   content, scoped to whatever │
│ ◑ Ratchet  1 │   is selected on the left     │
│ ○ Life     2 │                               │
│ + New        │                               │
└──────────────┴───────────────────────────────┘
```

- The rail is on the left on every screen. It shows names when the panel is at least 560 points wide and collapses to icons below that.
- Everything + Overview is the Projects page. A project + Overview is that project's page.
- ⌘0 is Overview, ⌘1 to ⌘3 stay as they were, ⌥⌘↑ and ⌥⌘↓ move between projects.

## Filing

1. A parent's project wins, then an exact name, alias, or folder, then words learned from tasks already filed. This is local and instant.
2. Anything unclear goes to the chosen engine in the background. Below 0.6 confidence it stays unfiled.
3. A person's choice always wins. Removing or changing a tag is remembered, and automatic filing never touches that item again.

## Context

bist calls the `claude` and `codex` CLIs already signed in on this Mac, so there are no API keys. Each source has its own switch. Email and Messages start off.

| Source | How |
| --- | --- |
| Agent threads | T3 projections and local session files, read only |
| Claude memory | `~/.claude/projects/*/memory/*.md` |
| ChatGPT and Codex memory | `~/.codex/memories` |
| claude-mem | its SQLite summaries, read only |
| Email | the Gmail connector on the Claude account, search and read tools only |
| Messages | `chat.db`, read only, needs Full Disk Access |
| About me | pasted text, for memories kept only on claude.ai or chatgpt.com |

Everything read is untrusted data. Engines run with no file, shell or write tools and can only return JSON matching a schema, so a hostile email can at worst write a wrong sentence in a brief.
