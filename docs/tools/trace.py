#!/usr/bin/env python3
"""Requirement <-> verification traceability for the docs site.

Requirements (GRPR-*) are defined in the first cell of a table row in a
spec.md, or by a line that starts with the backticked ID and a colon.
Verification items (V-*) are defined in the first cell of a table row in a
verification.md. Every other mention of either kind of ID, anywhere in
docs/, is a reference.

    python3 docs/tools/trace.py          # rewrite the docs in place
    python3 docs/tools/trace.py --check  # rewrite nothing; exit 1 on a problem

Rewriting is idempotent. It:
  * puts an anchor on each definition: []{#GRPR-SPIM-024}`GRPR-SPIM-024`
  * turns each reference into a link to its definition: [`GRPR-SPIM-024`](../spi_m/spec.md#GRPR-SPIM-024)
  * fills the "Verified by" column of every requirement table from the
    verification items that cite each requirement (the column is added if
    missing), so the two directions cannot drift apart
  * writes verification/traceability.md

A requirement is *retired* if its row says "Retired", and *waived* if its
Verified-by cell starts with "Waived:" (kept as written). The check fails on
a duplicate or undefined ID, or on an active requirement in docs/system or
docs/blocks that no verification item cites and no waiver covers.
"""
import os
import re
import sys
from collections import defaultdict
from pathlib import Path

DOCS = Path(__file__).resolve().parent.parent
REQ = r"GRPR-[A-Z0-9]+(?:-INFO)?-\d+"
VER = r"V-[A-Z0-9]+-[A-Z]+-\d+[a-z]?"
ANY = re.compile(rf"(?<![\w#-])({REQ}|{VER})(?![\w-])")
LINKED = re.compile(rf"\[`({REQ}|{VER})`\]\([^)]*#\1\)")
ANCHOR = re.compile(rf"\[\]\{{#({REQ}|{VER})\}}")
HTML_A = re.compile(r'<a id="[^"]*"></a>')
DEF_HEADERS = {"spec.md": ("ID",), "verification.md": ("Item", "Verification Item")}
VB = "Verified by"
GENERATED = {"verification/traceability.md"}


def md_files():
    for p in sorted(DOCS.rglob("*.md")):
        rel = p.relative_to(DOCS).as_posix()
        if rel.startswith(("_site/", "tools/")) or rel in GENERATED:
            continue
        yield p


def cells(line):
    """Split a pipe-table row into its cells (without the outer pipes)."""
    s = line.strip()
    if not (s.startswith("|") and s.endswith("|")):
        return None
    out, cur, depth, i = [], "", 0, 1
    while i < len(s) - 1:
        c = s[i]
        if c == "`":
            depth ^= 1
        if c == "\\" and i + 1 < len(s) - 1 and s[i + 1] == "|":
            cur += "\\|"
            i += 2
            continue
        if c == "|" and not depth:
            out.append(cur)
            cur = ""
        else:
            cur += c
        i += 1
    out.append(cur)
    return [c.strip() for c in out]


def join(cs):
    return "| " + " | ".join(cs) + " |"


def is_sep(cs):
    return cs is not None and all(re.fullmatch(r":?-{2,}:?", c or "--") for c in cs)


def plain(text):
    """Undo the rewrite: links and anchors back to bare backticked IDs."""
    text = LINKED.sub(r"`\1`", text)
    text = ANCHOR.sub("", text)
    text = HTML_A.sub("", text)
    return text


def first_id(cell, pattern):
    m = re.search(rf"`?({pattern})`?", plain(cell))
    return m.group(1) if m and plain(cell).strip().strip("`").startswith(m.group(1)) else None


def scan():
    """Find definitions. Returns defs {id: (path, line_no, kind, row_text)}."""
    defs, dups = {}, []
    for p in md_files():
        name = p.name
        fence, hdr = False, None
        for n, line in enumerate(p.read_text().splitlines()):
            if line.lstrip().startswith("```"):
                fence = not fence
            if fence:
                continue
            cs = cells(line)
            found = None
            if cs is None:
                hdr = None
            elif hdr is None:
                hdr = cs
                continue
            if cs and not is_sep(cs) and is_def_table(name, hdr):
                if name == "spec.md":
                    found = first_id(cs[0], REQ)
                elif name == "verification.md":
                    found = first_id(cs[0], VER)
            elif name == "spec.md":
                m = re.match(rf"^(?:\[\]\{{#{REQ}\}})?`({REQ})`[: ]", line)
                found = m.group(1) if m else None
            if found:
                if found in defs:
                    dups.append((found, p, defs[found][0]))
                else:
                    defs[found] = (p, n, "req" if found.startswith("GRPR") else "ver", line, hdr)
    return defs, dups


def is_def_table(name, hdr):
    """Tables that define IDs: 'ID | Requirement ...' in a spec, and
    'Item | ... | Req' in a plan (summary tables without a Req column only
    refer back to items defined above)."""
    if not hdr or plain(hdr[0]).strip("` ") not in DEF_HEADERS.get(name, ()):
        return False
    return name == "spec.md" or any(plain(h).startswith("Req") for h in hdr)


def link_to(src, target, ident):
    if src == target:
        return f"#{ident}"
    rel = os.path.relpath(target, src.parent).replace(os.sep, "/")
    return f"{rel}#{ident}"


def relink(text, src, defs, missing):
    """Link every ID mention in one line of prose (outside code spans that
    hold more than the ID itself)."""
    def sub(m):
        ident = m.group(1)
        if ident not in defs:
            missing.add((ident, src))
            return m.group(0)
        return f"[`{ident}`]({link_to(src, defs[ident][0], ident)})"

    # Work on backticked IDs and bare IDs; leave other code spans alone.
    parts = re.split(r"(`[^`]*`)", text)
    for i, part in enumerate(parts):
        if part.startswith("`"):
            inner = part[1:-1]
            if re.fullmatch(rf"{REQ}|{VER}", inner):
                parts[i] = sub(ANY.match(inner))
        else:
            parts[i] = ANY.sub(sub, part)
    return "".join(parts)


def main():
    check = "--check" in sys.argv
    defs, dups = scan()
    problems = [f"duplicate {i}: {a.relative_to(DOCS)} and {b.relative_to(DOCS)}" for i, a, b in dups]

    # Who verifies what: every requirement cited in a V item's row.
    verifiers = defaultdict(set)
    vrows = {}
    for ident, (p, n, kind, line, hdr) in defs.items():
        if kind == "ver":
            cs = cells(line)
            vrows[ident] = cs
            rc = [k for k, h in enumerate(hdr) if plain(h).startswith("Req")]
            for r in re.findall(REQ, plain(" ".join(cs[k] for k in rc if k < len(cs)))):
                verifiers[r].add(ident)

    missing = set()
    changed = []
    status = {}
    for p in md_files():
        old = p.read_text()
        lines = old.splitlines()
        out, fence, header, vb_col = [], False, None, None
        for line in lines:
            if line.lstrip().startswith("```"):
                fence = not fence
            if fence:
                out.append(line)
                continue
            cs = cells(line)
            if cs is None:
                header, vb_col = None, None
                m = re.match(rf"^(?:\[\]\{{#{REQ}\}})?`({REQ})`([: ].*)$", line) if p.name == "spec.md" else None
                if m and defs.get(m.group(1), (None,))[0] == p:
                    ident = m.group(1)
                    rest = relink(plain(m.group(2)), p, defs, missing)
                    out.append(f"[]{{#{ident}}}`{ident}`{rest}")
                    status.setdefault(ident, "active")
                else:
                    out.append(relink(plain(line), p, defs, missing))
                continue
            if is_sep(cs):
                if header is not None and vb_col is not None and len(cs) < len(header):
                    cs = cs + ["---"] * (len(header) - len(cs))
                out.append(join(cs))
                continue
            if header is None:
                # Header row. A requirement table gets a Verified-by column.
                header = cs
                vb_col = None
                if p.name == "spec.md" and is_def_table(p.name, cs):
                    if VB not in cs:
                        cs = cs + [VB]
                        header = cs
                    vb_col = cs.index(VB)
                out.append(join(cs))
                continue
            ident = first_id(cs[0], REQ if p.name == "spec.md" else VER) if is_def_table(p.name, header) else None
            defined_here = ident and defs.get(ident, (None,))[0] == p
            new = []
            for k, c in enumerate(cs):
                if k == 0 and defined_here:
                    rest = plain(c).replace(f"`{ident}`", "", 1).replace(ident, "", 1)
                    new.append(f"[]{{#{ident}}}`{ident}`{relink(rest, p, defs, missing)}")
                elif k == vb_col:
                    continue
                else:
                    new.append(relink(plain(c), p, defs, missing))
            if vb_col is not None:
                while len(new) < vb_col:
                    new.append("")
                old_vb = plain(cs[vb_col]) if vb_col < len(cs) else ""
                if defined_here and ident.startswith("GRPR"):
                    retired = "Retired" in plain(" ".join(cs))
                    if retired:
                        cell, st = "Retired", "retired"
                    elif old_vb.startswith("Waived:"):
                        cell, st = relink(old_vb, p, defs, missing), "waived"
                    elif verifiers.get(ident):
                        cell = ", ".join(relink(f"`{v}`", p, defs, missing)
                                         for v in sorted(verifiers[ident]))
                        st = "covered"
                    else:
                        cell, st = "**gap**", "gap"
                    status[ident] = st
                else:
                    cell = relink(old_vb, p, defs, missing)
                new.insert(vb_col, cell)
            out.append(join(new))
        text = "\n".join(out) + ("\n" if old.endswith("\n") else "")
        if text != old:
            changed.append(p)
            if not check:
                p.write_text(text)

    for ident, (p, *_rest) in defs.items():
        if ident.startswith("GRPR"):
            status.setdefault(ident, "active")

    for ident, src in sorted(missing, key=lambda x: (x[0], str(x[1]))):
        problems.append(f"undefined {ident} (referenced in {src.relative_to(DOCS)})")
    gaps = sorted(i for i, s in status.items()
                  if s in ("gap", "active") and not verifiers.get(i)
                  and defs[i][0].relative_to(DOCS).parts[0] in ("system", "blocks"))
    for g in gaps:
        problems.append(f"no verification item or waiver for {g} ({defs[g][0].relative_to(DOCS)})")

    matrix = render_matrix(defs, verifiers, vrows, status)
    mpath = DOCS / "verification/traceability.md"
    if not mpath.exists() or mpath.read_text() != matrix:
        changed.append(mpath)
        if not check:
            mpath.write_text(matrix)

    reqs = [i for i in defs if i.startswith("GRPR")]
    print(f"{len(reqs)} requirements, {len(defs) - len(reqs)} verification items, "
          f"{sum(1 for s in status.values() if s == 'covered')} covered, "
          f"{sum(1 for s in status.values() if s == 'waived')} waived, "
          f"{sum(1 for s in status.values() if s == 'retired')} retired")
    if check and changed:
        problems.append("out of date (run docs/tools/trace.py): "
                        + ", ".join(str(c.relative_to(DOCS)) for c in changed))
    errors = [pr for pr in problems if not re.search(r"\barchive/", pr) or "out of date" in pr]
    for pr in problems:
        print("ERROR:" if pr in errors else "warning (archive):", pr)
    return 1 if (check and errors) else 0


def render_matrix(defs, verifiers, vrows, status):
    rows = ["# Traceability matrix", "",
            "Generated by `docs/tools/trace.py` from the specifications and verification plans: do not edit.",
            "Each requirement links to its definition, and each verification item to its row in the plan,",
            "which names the test or check and its status.", ""]
    groups = defaultdict(list)
    for ident, (p, *_r) in defs.items():
        if ident.startswith("GRPR"):
            groups[p.relative_to(DOCS).parent.as_posix()].append(ident)

    def key(i):
        return [int(x) if x.isdigit() else x for x in re.split(r"(\d+)", i)]

    here = DOCS / "verification/traceability.md"
    for grp in sorted(groups, key=lambda g: (g.startswith("archive"), g != "system", g)):
        title = grp.split("/")[-1]
        rows += [f"## {title}{' (archive)' if grp.startswith('archive') else ''}", "",
                 "| Requirement | Status | Verified by |", "|---|---|---|"]
        for ident in sorted(groups[grp], key=key):
            st = status.get(ident, "active")
            vs = ", ".join(f"[`{v}`]({link_to(here, defs[v][0], v)})"
                           for v in sorted(verifiers.get(ident, ()), key=key)) or "—"
            rows.append(f"| [`{ident}`]({link_to(here, defs[ident][0], ident)}) | {st} | {vs} |")
        rows.append("")
    return "\n".join(rows)


if __name__ == "__main__":
    sys.exit(main())
