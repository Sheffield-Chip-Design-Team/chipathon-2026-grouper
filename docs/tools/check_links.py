#!/usr/bin/env python3
"""Check relative links and #anchors in docs/**/*.md.

Anchors follow Pandoc's rules, as Quarto renders them: a heading's id is its
text lower-cased, with everything except letters, digits, '_', '-' and '.'
removed and spaces turned into '-'. Explicit ids come from '{#id}' and
'[]{#id}'. External links (http, mailto) are not fetched.

Pages under archive/ may keep broken links to documents that no longer exist;
those are reported as warnings. Exit status is 1 on any other broken link.
"""
import re
import sys
from pathlib import Path

DOCS = Path(__file__).resolve().parent.parent
LINK = re.compile(r"!?\[(?:[^\]\[]|\[[^\]]*\])*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
HEADING = re.compile(r"^(#{1,6})\s+(.*?)\s*(\{[^}]*\})?\s*$")
EXPLICIT = re.compile(r"\{#([^}\s]+)[^}]*\}")
FENCE = re.compile(r"^\s*(```|~~~)")


def slug(text: str) -> str:
    text = re.sub(r"`([^`]*)`", r"\1", text)
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"<[^>]+>", "", text)
    text = text.lower()
    text = re.sub(r"[^\w\s.-]", "", text)
    text = re.sub(r"\s+", "-", text.strip())
    return text.lstrip("0123456789.-_") or "section"


def scan(path: Path):
    """Return (anchors, links) for one page, ignoring fenced code."""
    anchors, links, seen = set(), [], {}
    in_fence = False
    for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if FENCE.match(line):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        anchors.update(EXPLICIT.findall(line))
        m = HEADING.match(line)
        if m:
            if m.group(3) and "#" in m.group(3):
                continue
            base = slug(m.group(2))
            k = seen.get(base, 0)
            seen[base] = k + 1
            anchors.add(base if k == 0 else f"{base}-{k}")
        code_free = re.sub(r"`[^`]*`", "", line)
        for target in LINK.findall(code_free):
            links.append((n, target))
    return anchors, links


def main() -> int:
    pages = sorted(p for p in DOCS.rglob("*.md") if "_site" not in p.parts and ".quarto" not in p.parts)
    info = {p: scan(p) for p in pages}
    errors = warnings = 0
    for page, (_, links) in info.items():
        rel_page = page.relative_to(DOCS)
        archived = rel_page.parts[0] == "archive"
        for n, target in links:
            if re.match(r"^[a-z]+:", target) or target.startswith("//"):
                continue
            path_part, _, anchor = target.partition("#")
            dest = (page.parent / path_part).resolve() if path_part else page
            problem = None
            if path_part:
                if DOCS not in dest.parents and dest != DOCS:
                    # Outside docs/ (repo files): only check existence.
                    if not dest.exists():
                        problem = f"missing file {path_part}"
                elif not dest.exists():
                    problem = f"missing file {path_part}"
            if problem is None and anchor and dest.suffix == ".md":
                anchors = info.get(dest, (set(), []))[0]
                if anchor not in anchors:
                    problem = f"missing anchor #{anchor} in {dest.relative_to(DOCS) if DOCS in dest.parents else dest}"
            if problem:
                msg = f"{rel_page}:{n}: {problem}"
                if archived:
                    warnings += 1
                    print("warning:", msg)
                else:
                    errors += 1
                    print("ERROR:", msg)
    print(f"{len(pages)} pages, {errors} broken links, {warnings} archive warnings")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
