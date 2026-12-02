#!/usr/bin/env python3
"""Dependency-free checks suitable for Linux CI."""

from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
errors: list[str] = []

text_extensions = {".md", ".ps1", ".psm1", ".psd1", ".yml", ".yaml", ".json"}


def candidate_files() -> list[Path]:
    """Tracked plus untracked-but-not-ignored files.

    Asking git avoids walking large git-ignored trees (work/, dist/, mount/)
    while still covering every file that could be committed.
    """
    listed = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        cwd=ROOT, check=True, capture_output=True,
    ).stdout.split(b"\0")
    paths = {ROOT / raw.decode() for raw in listed if raw}
    return sorted(p for p in paths if p.is_file())


for path in candidate_files():
    if ".git" in path.parts or path.suffix.lower() not in text_extensions:
        continue
    data = path.read_bytes()
    if b"\x00" in data:
        errors.append(f"{path.relative_to(ROOT)}: unexpected NUL byte")
        continue
    text = data.decode("utf-8-sig")
    if not text.endswith("\n"):
        errors.append(f"{path.relative_to(ROOT)}: missing final newline")
    if path.suffix.lower() == ".md":
        for target in re.findall(r"\[[^]]+\]\(([^)]+)\)", text):
            if "://" in target or target.startswith(("#", "mailto:")):
                continue
            resolved = (path.parent / target.split("#", 1)[0]).resolve()
            if not resolved.exists():
                errors.append(f"{path.relative_to(ROOT)}: broken local link {target}")
    else:
        for number, line in enumerate(text.splitlines(), start=1):
            if line.endswith((" ", "\t")):
                errors.append(f"{path.relative_to(ROOT)}:{number}: trailing whitespace")

    relative = path.relative_to(ROOT)
    if path.suffix.lower() in {".ps1", ".psm1", ".psd1"}:
        normalized = text.replace("\\", "/").lower()
        if relative.parts[0] == "src" and re.search(
            r"(?:^|[/'\"`])build/", normalized
        ):
            errors.append(f"{relative}: runtime code must not depend on build/")
        if relative.parts[0] == "plugins" and re.search(
            r"(?:^|[/'\"`])build/", normalized
        ):
            errors.append(f"{relative}: plugin code must not depend on build/")

tracked = subprocess.run(
    ["git", "ls-files", "-z"], cwd=ROOT, check=True, capture_output=True
).stdout.split(b"\0")
prohibited_artifact_suffixes = {
    ".wim", ".iso", ".vhd", ".vhdx", ".esd", ".swm", ".cab", ".mrimg"
}
prohibited_generated_directories = {
    "artifacts", "mount", "out", "staging", "work", "testresults"
}
for raw in filter(None, tracked):
    path = Path(raw.decode())
    if path.suffix.lower() in prohibited_artifact_suffixes:
        errors.append(f"{path}: generated/proprietary image artifact is tracked")
    if any(part.lower() in prohibited_generated_directories for part in path.parts):
        errors.append(f"{path}: generated workspace content is tracked")

if errors:
    print("\n".join(errors), file=sys.stderr)
    raise SystemExit(1)
print("Repository validation passed.")
