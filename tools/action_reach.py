#!/usr/bin/env python3
"""Code action reach probe: drives ./ols over stdio, as an editor does, and asks for code actions at many
cursors of real Odin files. It reports where an action is offered at one cursor but missing at a nearby one.

Usage: tools/action_reach.py [--root DIR] [--lines N] [--seed S] [--apply-check] [--examples K] PATH...

Each PATH is a file or a directory; directories are walked for .odin files, hidden directories skipped. --root
is the workspace, default the first directory PATH. In each file, N lines with code (default 15) are sampled
with a fixed seed. On each sampled line the probe asks at the start of every token, after every word, and with
every word selected, the range a double-click sends, and at the end of the line's code. Titles are grouped into families by blanking their
quoted names and numbers. Kinds of finding:

  edge    a family offered at the start of a word but not right after it, or the reverse
  select  a family offered with the cursor in a word but not with the word selected
  eol     a family offered at the first token of a line but not at the end of its code, where End puts the cursor
  line    a family offered at some tokens of a line but not at others (expected for expression actions,
          a lead for statement actions)
  crash   the server stopped or answered with an error

The report prints, per family and kind, the count and up to K examples (default 3) as FILE:LINE with the line
marked: `^` where the family is offered, `.` where it is missing. --apply-check also applies the first offered
action of each family, once per run, with `ols query actions --apply` on a scratch copy of the root, and reports
every apply that `odin check` rolled back (exit 4) or that was refused (exit 1). Exits 1 when it found an edge,
select, eol, crash or apply finding, else 0.
"""
import argparse
import collections
import json
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

TOKEN = re.compile(
    r"""(?P<word>[A-Za-z_#@][A-Za-z0-9_]*)|(?P<num>\d[\w.]*)|(?P<str>"(?:\\.|[^"\\])*"|`[^`]*`|'(?:\\.|[^'\\])*')"""
    r"""|(?P<op>:=|::|->|\.\.[<=]|[-+*/%&|~!<>=]=?|[(){}\[\],.;:?^$])"""
)
QUOTED = re.compile(r"'[^']*'|`[^`]*`|\"[^\"]*\"")
DISTINCT = re.compile(r" \(.*\)$| #\d+$", re.S)
NUMBER = re.compile(r"\d+")
# Titles that end in a bare name: the name after the prefix is blanked like a quoted one.
NAMED = re.compile(r"^(Move to|Lift using|Create struct|Create [a-z]+|Rename to|Use) \S+$")


def family(title):
    title = DISTINCT.sub("", title)
    title = QUOTED.sub("'_'", title)
    title = NAMED.sub(r"\1 _", title)
    return NUMBER.sub("N", title)


class Server:
    def __init__(self, ols, root):
        self.ols, self.root, self.next_id = ols, root, 0
        self.start()

    def start(self):
        env = dict(os.environ, OLS_BUILTIN_FOLDER=os.path.join(REPO, "builtin"))
        self.proc = subprocess.Popen(
            [self.ols], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env
        )
        uri = "file://" + self.root
        self.request("initialize", {
            "rootUri": uri,
            "workspaceFolders": [{"uri": uri, "name": os.path.basename(self.root)}],
            "capabilities": {"textDocument": {"codeAction": {"codeActionLiteralSupport": {
                "codeActionKind": {"valueSet": ["quickfix", "refactor", "refactor.extract", "refactor.inline",
                                                "refactor.rewrite", "source", "source.organizeImports"]}}}}},
        })
        self.notify("initialized", {})
        self.opened = None

    def send(self, msg):
        data = json.dumps(msg).encode()
        self.proc.stdin.write(b"Content-Length: %d\r\n\r\n" % len(data) + data)
        self.proc.stdin.flush()

    def recv(self):
        length = None
        while True:
            line = self.proc.stdout.readline()
            if not line:
                raise EOFError
            if line == b"\r\n":
                break
            key, _, value = line.decode().partition(":")
            if key.lower() == "content-length":
                length = int(value)
        return json.loads(self.proc.stdout.read(length))

    def notify(self, method, params):
        self.send({"jsonrpc": "2.0", "method": method, "params": params})

    def request(self, method, params):
        self.next_id += 1
        self.send({"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params})
        while True:
            msg = self.recv()
            if "method" in msg:
                if "id" in msg:  # a request from the server: answer it so it does not wait
                    self.send({"jsonrpc": "2.0", "id": msg["id"], "result": None})
                continue
            if msg.get("id") == self.next_id:
                if "error" in msg:
                    raise RuntimeError(msg["error"].get("message", "error"))
                return msg.get("result")

    def open(self, path, text):
        if self.opened:
            self.notify("textDocument/didClose", {"textDocument": {"uri": self.opened}})
        self.opened = "file://" + path
        self.notify("textDocument/didOpen", {"textDocument": {
            "uri": self.opened, "languageId": "odin", "version": 1, "text": text}})

    def actions(self, line, start, end):
        self.last = "%s:%d:%d-%d" % (self.opened, line + 1, start + 1, end + 1)
        result = self.request("textDocument/codeAction", {
            "textDocument": {"uri": self.opened},
            "range": {"start": {"line": line, "character": start}, "end": {"line": line, "character": end}},
            "context": {"diagnostics": []},
        })
        return [a["title"] for a in result or [] if "title" in a]

    def stop(self):
        try:
            self.request("shutdown", None)
            self.notify("exit", None)
        except Exception:
            pass
        self.proc.kill()
        self.proc.wait()


def odin_files(paths):
    for p in paths:
        if os.path.isfile(p):
            yield os.path.abspath(p)
            continue
        for dirpath, dirs, files in os.walk(p):
            dirs[:] = sorted(d for d in dirs if not d.startswith("."))
            for f in sorted(files):
                if f.endswith(".odin"):
                    yield os.path.abspath(os.path.join(dirpath, f))


def code_lines(text):
    """Indices of lines with code outside block comments, ASCII only, so byte and UTF-16 columns agree."""
    result, depth = [], 0
    for i, line in enumerate(text.split("\n")):
        opened = depth > 0
        depth += line.count("/*") - line.count("*/")
        stripped = line.strip()
        if opened or depth > 0 or not stripped or stripped.startswith("//") or not line.isascii():
            continue
        if stripped.startswith("package ") or stripped.startswith("#+"):
            continue
        result.append(i)
    return result


def tokens(line):
    code = line.split("//", 1)[0]
    return [(m.start(), m.end(), m.lastgroup) for m in TOKEN.finditer(code)]


def marked(line, cols):
    marks = [" "] * (len(line) + 1)
    for col, offered in cols:
        marks[col] = "^" if offered else (marks[col] if marks[col] == "^" else ".")
    return line + "\n" + "".join(marks).rstrip()


def probe_file(server, path, text, args, rng, findings, offered_at):
    lines = text.split("\n")
    candidates = code_lines(text)
    sample = sorted(rng.sample(candidates, min(args.lines, len(candidates))))
    server.open(path, text)
    for li in sample:
        line = lines[li]
        toks = tokens(line)
        at_start, at_end, selected = {}, {}, {}

        def ask(start, end):
            fams = {family(t): t for t in server.actions(li, start, end)}
            for fam, title in fams.items():
                offered_at.setdefault(fam, (path, li, start, end, title))
            return fams

        for start, end, kind in toks:
            at_start[start] = ask(start, start)
            if kind == "word":
                at_end[end] = ask(end, end)
                selected[start] = ask(start, end)
        where = "%s:%d" % (path, li + 1)

        for start, end, kind in toks:
            if kind != "word":
                continue
            a, b, s = set(at_start[start]), set(at_end[end]), set(selected[start])
            for fam in a ^ b:
                findings["edge", fam].append((where, marked(line, [(start, fam in a), (end, fam in b)])))
            inside = a | b
            for fam in inside - s:
                findings["select", fam].append((where, marked(line, [(start, True)]) + "  (word selected: missing)"))

        eol = len(line.split("//", 1)[0].rstrip())
        if toks and eol not in at_end:
            at_end[eol] = ask(eol, eol)
        if toks:
            first = toks[0][0]
            for fam in set(at_start[first]) - set(at_end[eol]):
                findings["eol", fam].append((where, marked(line, [(first, True), (eol, False)])))

        starts = sorted(at_start)
        everywhere = set.intersection(*(set(at_start[c]) for c in starts)) if starts else set()
        for fam in set().union(*(set(at_start[c]) for c in starts)) - everywhere if starts else ():
            findings["line", fam].append((where, marked(line, [(c, fam in at_start[c]) for c in starts])))


def apply_check(args, offered_at, findings):
    scratch = tempfile.mkdtemp(prefix="rols-reach-")
    copy = os.path.join(scratch, os.path.basename(args.root))
    try:
        for fam, (path, li, start, end, title) in sorted(offered_at.items()):
            if os.path.exists(copy):
                shutil.rmtree(copy)
            shutil.copytree(args.root, copy, symlinks=True)
            rel = os.path.relpath(path, args.root)
            target = "%s:%d:%d" % (os.path.join(copy, rel), li + 1, start + 1)
            if end != start:
                target += "-%d:%d" % (li + 1, end + 1)
            env = dict(os.environ, OLS_BUILTIN_FOLDER=os.path.join(REPO, "builtin"))
            run = subprocess.run([args.ols, "query", "--root", copy, "actions", target, "--apply", title],
                                 capture_output=True, text=True, env=env, timeout=900)
            if run.returncode == 4:
                findings["apply-broke", fam].append(("%s:%d" % (path, li + 1), run.stderr.strip()[-600:]))
            elif run.returncode == 1 and "no action" not in run.stderr:
                findings["apply-refused", fam].append(("%s:%d" % (path, li + 1), run.stderr.strip()[-600:]))
    finally:
        shutil.rmtree(scratch, ignore_errors=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("paths", nargs="+")
    parser.add_argument("--root")
    parser.add_argument("--lines", type=int, default=15)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--examples", type=int, default=3)
    parser.add_argument("--apply-check", action="store_true")
    parser.add_argument("--ols", default=os.path.join(REPO, "ols"))
    args = parser.parse_args()
    args.root = os.path.realpath(args.root or next(p for p in args.paths if os.path.isdir(p)))
    args.ols = os.path.abspath(args.ols)

    rng = random.Random(args.seed)
    findings = collections.defaultdict(list)
    offered_at = {}
    server = Server(args.ols, args.root)
    files = 0
    for path in odin_files(args.paths):
        path = os.path.realpath(path)
        try:
            text = open(path, encoding="utf-8").read()
        except (OSError, UnicodeDecodeError):
            continue
        files += 1
        try:
            probe_file(server, path, text, args, rng, findings, offered_at)
        except (EOFError, BrokenPipeError, RuntimeError) as e:
            findings["crash", type(e).__name__].append((getattr(server, "last", path), str(e)))
            server.proc.kill()
            server.start()
    server.stop()

    if args.apply_check:
        apply_check(args, offered_at, findings)

    failing = 0
    order = {"crash": 0, "apply-broke": 1, "apply-refused": 2, "edge": 3, "select": 4, "eol": 5, "line": 6}
    for (kind, fam), hits in sorted(findings.items(), key=lambda kv: (order[kv[0][0]], -len(kv[1]))):
        if kind != "line":
            failing += 1
        print("REACH %s %s: %d" % (kind, fam, len(hits)))
        for where, detail in hits[: args.examples]:
            print("  " + where)
            for d in detail.split("\n"):
                print("    " + d)
    families = len(offered_at)
    print("action-reach: %d files, %d families offered, %d findings outside `line`" % (files, families, failing))
    return 1 if failing else 0


if __name__ == "__main__":
    sys.exit(main())
