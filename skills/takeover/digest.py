"""Readable digest of another Claude Code conversation, so this session can carry on its work.

usage: python -I digest.py [<id-prefix | title words>] [--path <working dir>] [--out <file>]

With no query, lists the recent conversations of the working directory.

Looks in every account folder (~/.claude and ~/.claude-<name>) under the working directory's project key, picks
the most recently written copy, and writes the conversation as text: what the user typed in full, the assistant's
text, one line per tool call (errors marked), wrap-up recaps and background-task notices. Prints where it wrote the
digest, the copies it found, background commands that never reported back, and the conversation's tail.
"""

import argparse
import json
import os
import re
import sys
import tempfile
import time
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")
HOME = Path.home()
ID_RE = re.compile(r"^[0-9a-f]{8}-[0-9a-f-]{27}$")


def project_key(p: str) -> str:
    return re.sub(r"[^A-Za-z0-9]", "-", os.path.abspath(p).rstrip("\\/"))


def account_roots() -> list[Path]:
    return [r for r in [HOME / ".claude", *sorted(HOME.glob(".claude-*"))] if (r / "projects").is_dir()]


def entries(f: Path):
    with open(f, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if "<status>" in line:  # a background task's completion notice, whatever entry carries it
                yield {"type": "notice", "done": re.findall(r"<task-id>(\w+)</task-id>", line)}
            try:
                yield json.loads(line)
            except ValueError:
                continue  # a line still being written


def title_of(f: Path) -> str:
    title, first = None, None
    for o in entries(f):
        t = o.get("customTitle") or o.get("aiTitle") or (o.get("summary") if o.get("type") == "summary" else None)
        if t:
            title = t
        if first is None and o.get("type") == "user" and not o.get("isMeta"):
            c = o.get("message", {}).get("content")
            if isinstance(c, str) and not c.lstrip().startswith("<"):
                first = c
    return " ".join((title or first or "(untitled)").split())[:80]


def conversations(path: str) -> dict[str, list[Path]]:
    key = project_key(path)
    by_id: dict[str, list[Path]] = {}
    for root in account_roots():
        for f in (root / "projects" / key).glob("*.jsonl"):
            if ID_RE.match(f.stem):
                by_id.setdefault(f.stem, []).append(f)
    return by_id


def newest(copies: list[Path]) -> Path:
    return max(copies, key=lambda f: f.stat().st_mtime)


def show(ids: list[str], by_id: dict[str, list[Path]]) -> None:
    for i in ids[:15]:
        f = newest(by_id[i])
        when = time.strftime("%Y-%m-%d %H:%M", time.localtime(f.stat().st_mtime))
        print(f"  {i[:8]}  {when}  {title_of(f)}")


def find(query: str, path: str) -> tuple[str, list[Path]]:
    by_id = conversations(path)
    me = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    hits = [i for i in by_id if i.startswith(query.lower())]
    if not hits:
        words = query.lower().split()
        recent = sorted(by_id, key=lambda i: -max(f.stat().st_mtime for f in by_id[i]))[:80]
        hits = [i for i in recent if all(w in title_of(max(by_id[i], key=lambda f: f.stat().st_mtime)).lower() for w in words)]
    hits = [i for i in hits if i != me]
    if len(hits) != 1:
        print(f"{len(hits)} conversations match {query!r} (this one excluded):")
        show(hits, by_id)
        sys.exit(2)
    return hits[0], by_id[hits[0]]


def clip(s: str, n: int) -> str:
    s = s.strip()
    return s if len(s) <= n else s[:n] + f" […+{len(s) - n} chars]"


def tool_line(b: dict) -> str:
    i = b.get("input", {})
    name = b.get("name", "")
    if name.endswith("update_plan"):
        return ""
    if name.endswith("wrap_up"):
        return f"WRAP-UP: {i.get('recap', '')}" + (f"  ASK: {i['ask']}" if i.get("ask") else "")
    what = i.get("description") or i.get("file_path") or i.get("pattern") or i.get("prompt") or ""
    cmd = i.get("command") or ""
    bg = " [background]" if i.get("run_in_background") else ""
    return f"  > {name}{bg}: {clip(str(what), 160)}" + (f"\n      $ {clip(cmd, 400)}" if cmd else "")


def digest(f: Path) -> tuple[list[str], list[str]]:
    out, started, done, tool_names = [], {}, set(), {}
    for o in entries(f):
        if o.get("type") == "notice":
            done.update(o["done"])
            continue
        if o.get("isSidechain") or o.get("type") not in ("user", "assistant"):
            continue
        ts = (o.get("timestamp") or "")[:16].replace("T", " ")
        c = o.get("message", {}).get("content")
        if o["type"] == "user":
            if o.get("isCompactSummary"):
                out.append(f"\n##### {ts} COMPACTED SUMMARY\n{clip(c if isinstance(c, str) else json.dumps(c), 6000)}")
                continue
            if isinstance(c, str):
                if o.get("isMeta") or c.startswith("Base directory for this skill"):
                    out.append(f"\n[{ts} skill/meta text: {clip(c, 200)}]")
                    continue
                for m in re.finditer(r"<task-id>(\w+)</task-id>.*?<status>(\w+)</status>", c, re.S):
                    done.add(m.group(1))
                out.append(f"\n##### {ts} USER\n{clip(c, 5000)}")
                continue
            for b in c or []:
                if b.get("type") == "text":
                    done.update(re.findall(r"<task-id>(\w+)</task-id>", b["text"]))
                if b.get("type") == "text" and not o.get("isMeta"):
                    out.append(f"\n##### {ts} USER\n{clip(b['text'], 5000)}")
                elif b.get("type") == "tool_result":
                    res = b.get("content")
                    text = res if isinstance(res, str) else " ".join(x.get("text", "") for x in res or [] if isinstance(x, dict))
                    m = re.search(r"Command running in background with ID: (\w+)", text)
                    if m:
                        started[m.group(1)] = tool_names.get(b.get("tool_use_id"), "")
                    if b.get("is_error"):
                        out.append(f"      ! error: {clip(text, 300)}")
        else:
            for b in c or []:
                if b.get("type") == "text" and b["text"].strip():
                    out.append(f"\n##### {ts} ASSISTANT\n{clip(b['text'], 4000)}")
                elif b.get("type") == "tool_use":
                    tool_names[b.get("id")] = clip(str(b.get("input", {}).get("description", "")), 120)
                    line = tool_line(b)
                    if line:
                        out.append(line)
    lost = [f"{k}: {v}" for k, v in started.items() if k not in done]
    return out, lost


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("query", nargs="*")
    ap.add_argument("--path", default=os.getcwd())
    ap.add_argument("--out")
    a = ap.parse_args()
    if not a.query:
        by_id = conversations(a.path)
        me = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
        print(f"recent conversations in {os.path.abspath(a.path)}:")
        show(sorted((i for i in by_id if i != me), key=lambda i: -newest(by_id[i]).stat().st_mtime), by_id)
        return
    cid, copies = find(" ".join(a.query), a.path)
    copies.sort(key=lambda f: f.stat().st_mtime, reverse=True)
    src = copies[0]
    lines, lost = digest(src)
    out = Path(a.out or Path(tempfile.gettempdir()) / "claude-takeover" / f"{cid[:8]}.txt")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(f"Conversation {cid}: {title_of(src)}\nRead from {src}\n" + "\n".join(lines) + "\n", encoding="utf-8")
    print(f"conversation  {cid}  {title_of(src)}")
    for f in copies:
        print(f"  copy  {f}  {f.stat().st_size // 1024} KB")
    print(f"digest        {out}  ({len(lines)} entries)")
    if lost:
        print("background commands with no completion notice (their results are gone; rerun if needed):")
        for x in lost:
            print(f"  {x}")
    print("\n---- tail ----")
    tail = "\n".join(lines[-60:])
    print(tail if len(tail) <= 12000 else "[…]" + tail[-12000:])


if __name__ == "__main__":
    main()
