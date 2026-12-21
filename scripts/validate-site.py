#!/usr/bin/env python3
"""Fails when docs/index.html points at a local file that is not in docs/, or lost its download link."""
import pathlib
import re
import sys

docs = pathlib.Path(__file__).resolve().parent.parent / "docs"
html = (docs / "index.html").read_text()
problems = []
for target in re.findall(r'(?:href|src)="([^"#]+)"', html):
    if not re.match(r"[a-z]+:", target) and not (docs / target).is_file():
        problems.append(f"missing file: {target}")
for url in re.findall(r'content="https://left\.combinatrix\.ai/([^"]+)"', html):
    if not (docs / url).is_file():
        problems.append(f"missing file: {url}")
if "releases/latest/download/Left.dmg" not in html:
    problems.append("no download link")
if (docs / "CNAME").read_text().strip() != "left.combinatrix.ai":
    problems.append("CNAME is not left.combinatrix.ai")
print("\n".join(problems) or "site ok")
sys.exit(1 if problems else 0)
