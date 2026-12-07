#!/usr/bin/env python3
"""Repository integrity checks (stdlib only).

    python scripts/validate.py             check skills, tools, links and the README catalog
    python scripts/validate.py --catalog   regenerate the skill catalog in README.md
"""

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SKILLS = ROOT / "agents" / "skills"
TOOLS = ROOT / "agents" / "tools"
PI = ROOT / "agents" / "config" / "pi"
BEGIN, END = "<!-- skills:begin -->", "<!-- skills:end -->"
DOMAINS = {
    "engineering": "Software engineering",
    "compute": "GPU compute",
    "data": "Data and ML",
}
TOOL_KEYS = ("name", "kind", "repo", "license", "reviewed")


def read(path):
    return path.read_text(encoding="utf-8")


def frontmatter(path):
    """Minimal YAML frontmatter reader: scalars, folded blocks and one level of nesting."""
    match = re.match(r"---\n(.*?)\n---\n", read(path), re.S)
    if not match:
        return None
    data, key = {}, None
    for line in match.group(1).splitlines():
        top = re.match(r"([A-Za-z_-]+):\s*(.*)$", line)
        if top:
            key, value = top.group(1), top.group(2).strip()
            data[key] = "" if value in (">", ">-", "|", "|-") else value
        elif key and line.strip():
            nested = re.match(r"\s+([A-Za-z_-]+):\s*(.*)$", line)
            if key == "metadata" and nested:
                data[nested.group(1)] = nested.group(2).strip()
            else:
                data[key] = f"{data[key]} {line.strip()}".strip()
    return data


def catalog():
    """One line per domain, linking each skill; the descriptions live in the SKILL.md files."""
    skills = [(p.parent.name, frontmatter(p) or {}) for p in sorted(SKILLS.glob("*/SKILL.md"))]
    lines = [BEGIN, ""]
    for domain, title in DOMAINS.items():
        links = ", ".join(
            f"[{name}](agents/skills/{name}/SKILL.md)"
            for name, meta in skills
            if meta.get("domain") == domain
        )
        lines.append(f"- **{title}:** {links}")
    return "\n".join(lines + ["", END])


def check_skills(errors):
    names = {}
    for directory in sorted(p for p in SKILLS.iterdir() if p.is_dir()):
        skill = directory / "SKILL.md"
        rel = skill.relative_to(ROOT).as_posix()
        if not skill.is_file():
            errors.append(f"{directory.name}: no SKILL.md")
            continue
        meta = frontmatter(skill)
        if meta is None:
            errors.append(f"{rel}: no frontmatter")
            continue
        for key in ("name", "description"):
            if not meta.get(key):
                errors.append(f"{rel}: missing {key}")
        if meta.get("name") != directory.name:
            errors.append(f"{rel}: name '{meta.get('name')}' differs from the directory")
        if meta.get("name") in names:
            errors.append(f"{rel}: duplicate name, also in {names[meta['name']]}")
        names[meta.get("name")] = rel
        if meta.get("domain") not in DOMAINS:
            errors.append(f"{rel}: metadata.domain must be one of {', '.join(DOMAINS)}")


def check_references(errors):
    """Markdown links, and `templates/...` / `references/...` paths named in a skill."""
    for md in [ROOT / "README.md", PI / "README.md", *SKILLS.glob("**/*.md"), *TOOLS.glob("**/*.md")]:
        if not md.is_file() or "templates" in md.relative_to(ROOT).parts:
            continue  # templates describe files of the target project
        rel = md.relative_to(ROOT).as_posix()
        text = re.sub(r"^ *(```|~~~).*?^ *\1", "", read(md), flags=re.S | re.M)
        for target in re.findall(r"\]\(([^)\s]+)\)", re.sub(r"`[^`\n]*`", "", text)):
            if re.match(r"[a-z]+:|#", target) or any(c in target for c in "<{") or target == "URL":
                continue
            if not (md.parent / target.split("#")[0]).exists():
                errors.append(f"{rel}: broken link {target}")
        if not md.is_relative_to(SKILLS):
            continue
        skill_dir = SKILLS / md.relative_to(SKILLS).parts[0]
        for path in re.findall(r"`((?:templates|references)/[^`\s]*)`", text):
            if any(c in path for c in "<*{…"):
                continue
            if not (skill_dir / path).exists():
                errors.append(f"{rel}: missing file {path}")


def check_tools(errors):
    index = read(TOOLS / "README.md")
    for directory in sorted(p for p in TOOLS.iterdir() if p.is_dir()):
        name = directory.name
        tool = directory / "TOOL.md"
        if not tool.is_file():
            errors.append(f"agents/tools/{name}: no TOOL.md")
            continue
        meta = frontmatter(tool) or {}
        errors += [f"agents/tools/{name}/TOOL.md: missing {k}" for k in TOOL_KEYS if not meta.get(k)]
        if meta.get("source") and not (directory / "source.snapshot").is_file():
            errors.append(f"agents/tools/{name}: source without source.snapshot")
        if f"({name}/TOOL.md)" not in index:
            errors.append(f"agents/tools/README.md: no row for {name}")


def check_pi(errors):
    """The managed Pi packages are pinned, match the README table and are not also optional."""
    rel = "agents/config/pi"
    try:
        packages = json.loads(read(PI / "settings.json"))["packages"]
    except (OSError, ValueError, KeyError) as error:
        errors.append(f"{rel}/settings.json: {error!r}")
        return
    names = set()
    for spec in packages:
        match = re.fullmatch(r"npm:((?:@[^/@]+/)?[^/@]+)@\d+\.\d+\.\d+", str(spec))
        if not match:
            errors.append(f"{rel}/settings.json: '{spec}' is not npm:<name>@<exact version>")
            continue
        names.add(match.group(1))
    readme = read(PI / "README.md")
    rows = set(re.findall(r"^\| \[([^\]`]+)\]\(https://github", readme, re.M))
    if names != rows:
        errors.append(f"{rel}/README.md: package table differs from settings.json: {sorted(names ^ rows)}")
    optional = set(re.findall(r"^\| \[`npm:(.+?)@[\d.]+`\]", readme, re.M))
    for name in sorted(names & optional):
        errors.append(f"{rel}/README.md: {name} is listed as optional but is a default package")


def main():
    readme = ROOT / "README.md"
    block = re.compile(re.escape(BEGIN) + ".*?" + re.escape(END), re.S)
    if sys.argv[1:] == ["--catalog"]:
        text, count = block.subn(lambda _: catalog(), read(readme))
        if not count:
            sys.exit("README.md has no catalog markers")
        readme.write_bytes(text.encode("utf-8"))
        return

    errors = []
    check_skills(errors)
    check_references(errors)
    check_tools(errors)
    check_pi(errors)
    current = block.search(read(readme)) if readme.is_file() else None
    if not current or current.group(0) != catalog():
        errors.append("README.md: skill catalog is stale (python scripts/validate.py --catalog)")
    for error in errors:
        print(error)
    if errors:
        sys.exit(1)
    print("OK: repository checks passed")


if __name__ == "__main__":
    main()
