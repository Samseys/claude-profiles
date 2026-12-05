---
name: takeover
description: Continue, in this session, the work of another Claude Code conversation, from another desktop profile window, another account folder, or a session that hit its usage limit, by reading its transcript, without moving it. Use for "/takeover login bug", "continue that session here", "pick up where the other account stopped", "take over 7b9bd50f".
---

# Take over another conversation's work

The user runs several Claude accounts side by side. When one stops (usage limit, closed window), they carry its
work on in whichever session they have open. This skill stays here, reads the other conversation, and finishes what
it was doing. Nothing about the other conversation is moved, copied or edited.

## 1. Find it

The argument names it: a title (or a few words of it) or an id prefix.

```bash
python3 -I "$HOME/.claude/skills/takeover/digest.py" <title words | id prefix> --path "$PWD"
```

On Windows use `python` and `"$env:USERPROFILE\.claude\skills\takeover\digest.py"` in PowerShell.

The script looks in every account folder (`~/.claude`, `~/.claude-<name>`) for this working directory, excludes this
session, and reads the most recently written copy. If several match it lists them and exits 2: ask the user which
one (name each by title, id and last activity). With no argument it lists the folder's recent conversations: ask
which one. A conversation in another working directory: pass that directory as `--path`.

## 2. Name this session

If a tool to rename the current session is available, title it `<other title> takeover N: <work left>`, with the next
free N, so the two can be told apart.

## 3. Read it

The script prints the tail and writes the full digest to a temp file (the user's typed messages in full, the
assistant's text, one line per tool call with its command, errors, wrap-up recaps). Read the tail first: the last
user request, the last wrap-up and the final message usually say what is done and what is left. Then read as much of
the digest as the open work needs. Earlier requests that were finished and answered need no rereading. For an exact
tool output the digest dropped, read the `.jsonl` it names.

## 4. Establish the real state before acting

The transcript says what the other session believed. The working tree says what is true.

- `git status`, `git log`: are the commits it named there? Is uncommitted work its, or the user's own (its messages
  usually say which files it left alone; leave those alone too)?
- Temporary edits: a session cut off mid-step can leave a trap, a raised limit, a debug print or a `.bak` swap in the
  tree. Search the digest's last steps for `cp … .bak`, `sed -i`, "temporary", "AUDIT", and diff those files against
  HEAD. Restore what was only an experiment.
- Background commands the script lists as never reported back died with that session: rerun them if their result is
  needed.
- Scratch files, built artifacts and servers it started may be stale or gone; rebuild rather than trust them.

## 5. Continue

Make a plan from what is left, in the order the other session would have gone, and do it here under this repo's
usual rules (checks, commits, notes). Don't redo finished work or re-ask questions the user already answered there.
Their decisions in that conversation still hold. If the last request was ambiguous or the state contradicts the
transcript, ask.

Tell the user once, at the start, which conversation you took over and what you found left to do. If the other
conversation could still be sent messages (its window is open), say they should not continue it in parallel: both
would edit the same tree.

Don't edit, delete, archive or rename the other conversation's files or sidebar entry.
