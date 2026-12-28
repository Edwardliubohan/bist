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
- ⌘0 is Overview, ⌘1 to ⌘3 stay as they were, ⌃⌘↑ and ⌃⌘↓ move between projects.

## Filing

1. A parent's project wins, then an exact name, alias, or folder, then words learned from tasks already filed. This is local and instant.
2. Anything unclear goes to the chosen engine in the background. Below 0.6 confidence it stays unfiled.
3. A person's choice always wins. Removing or changing a tag is remembered, and automatic filing never touches that item again.

## Context

bist calls the `claude` and `codex` CLIs already signed in on this Mac, so there are no API keys. Each source has its own switch. Email, Messages, WeChat and project notes start off.

Every request carries task titles, project goals and folder names. Filing also sends the first 300 characters of a task's notes. Settings says so in plain words. Changing the engine or turning a source off cancels work in progress, and quitting bist ends any model it started.

| Source | How |
| --- | --- |
| Agent threads | T3 projections and local session files, read only |
| Claude memory | `~/.claude/projects/*/memory/*.md` |
| ChatGPT and Codex memory | `~/.codex/memories` |
| claude-mem | its SQLite summaries, read only |
| Email | the Gmail connector on the Claude account, search and read tools only |
| Messages | `chat.db`, read only, needs Full Disk Access |
| WeChat | notifications macOS showed, saved to `wechat-messages.json` for 90 days while bist runs. Received messages only, needs Full Disk Access and WeChat previews turned on |
| Your personality | messages you sent, from `chat.db` and from WeChat in an unencrypted iPhone backup, started by a button, then revised with new messages about once a day unless switched off |
| Project notes | that project's own note, for its brief only |
| About me | pasted text, for memories kept only on claude.ai or chatgpt.com |

Everything read is untrusted data. ChatGPT runs in a read-only sandbox. Claude runs with no built-in tools, hooks or plugins, and answers must match a JSON schema.

Briefs with Gmail switched on are the one exception. Claude Code hides account connectors in its strictest mode, so those runs load the normal user settings, allow only `search_threads` and `get_thread`, and deny every Gmail write and every other connector by name. If your own Claude settings already allow more Gmail tools, bist refuses to use mail at all. A hostile email should at worst put a wrong sentence in a brief.
