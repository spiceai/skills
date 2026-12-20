#!/bin/bash
set -e

# Check that the skills stay aligned with the Spice runtime version they target.
#
#   1. Every plugin manifest carries the version in .claude-plugin/plugin.json.
#   2. Every Spice skill has a "## Version Compatibility" section naming the
#      target release line and the exact release it was checked against
#      (e.g. "Spice v2.3.x" and "v2.3.1" for plugin version 2.3.1).
#   3. No skill links trunk docs (spiceai.org/docs/next/), which match no release.
#   4. Every skill ends with a "## Documentation" section that pins the target release
#      line and links the runtime docs, cookbook, guides, and Cloud docs.
#   5. Every skill script that makes HTTP requests sends "spice-skills/<version> (<skill>; ...)"
#      as its User-Agent, so that Spice services can recognize and allow the skills' clients.
#
# Usage:
#   ./scripts/check_versions.sh     # prints a JSON summary; exits 1 on any problem

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

python3 - <<'EOF'
import json
import pathlib
import re
import sys

root = pathlib.Path(".")
version = json.loads((root / ".claude-plugin/plugin.json").read_text())["version"]
line = ".".join(version.split(".")[:2])  # 2.3.1 -> 2.3
problems = []


def versions_in(node):
    if isinstance(node, dict):
        for key, value in node.items():
            if key == "version" and isinstance(value, str):
                yield value
            else:
                yield from versions_in(value)
    elif isinstance(node, list):
        for value in node:
            yield from versions_in(value)


manifests = [
    ".github/plugin/marketplace.json",
    ".claude-plugin/marketplace.json",
    ".codex-plugin/plugin.json",
    ".cursor-plugin/plugin.json",
    ".cursor-plugin/marketplace.json",
    ".grok-plugin/plugin.json",
    ".grok-plugin/marketplace.json",
    "plugin.json",
]
for path in manifests:
    manifest = root / path
    if not manifest.exists():
        continue
    for found in versions_in(json.loads(manifest.read_text())):
        if found != version:
            problems.append(f"{path}: version {found} != {version}")

skills = sorted((root / "skills").glob("*/SKILL.md"))
for skill in skills:
    text = skill.read_text()
    section = re.search(r"^## Version Compatibility\n(.*?)(?=^## )", text, re.S | re.M)
    if not section:
        problems.append(f"{skill}: missing '## Version Compatibility' section")
    else:
        if f"v{line}.x" not in section.group(1):
            problems.append(f"{skill}: Version Compatibility does not name Spice v{line}.x")
        if f"checked against v{version}" not in section.group(1):
            problems.append(f"{skill}: Version Compatibility is not checked against v{version}")
    docs = re.search(r"^## Documentation\n(.*?)(?=^## |\Z)", text, re.S | re.M)
    if not docs:
        problems.append(f"{skill}: missing '## Documentation' section")
    else:
        required = {
            "the target line's Markdown": f"github.com/spiceai/docs/tree/trunk/website/versioned_docs/version-{line}.x",
            "the newest-line note": f"404 (v{line} today)",
            "runtime docs": "](https://spiceai.org/docs/",
            "cookbook recipes": "](https://github.com/spiceai/cookbook",
            "Cloud docs": "](https://spice.ai/docs",
        }
        for label, link in required.items():
            if link not in docs.group(1):
                problems.append(f"{skill}: Documentation does not link {label} ({link})")
        if not set(re.findall(r"spiceai\.org/docs/v(\d+\.\d+)/<path>", docs.group(1))) - {line}:
            problems.append(f"{skill}: Documentation shows no earlier line's docs path (spiceai.org/docs/vX.Y/<path>)")
        if not re.search(r"\]\(https://spice\.ai/(use-case|learn|platform)", docs.group(1)):
            problems.append(f"{skill}: Documentation links no spice.ai use case or guide")
    if "docs.spice.ai/" in text:
        problems.append(f"{skill}: links docs.spice.ai, which redirects; use https://spice.ai/docs/...")
    if "spiceai.org/docs/next/" in text:
        problems.append(f"{skill}: links trunk docs (spiceai.org/docs/next/)")

for problem in problems:
    print(f"FAIL {problem}", file=sys.stderr)
for script in sorted((root / "skills").glob("*/scripts/*")):
    if not script.is_file():
        continue
    code = script.read_text()
    if not re.search(r"urllib\.request\.Request\(|^\s*curl ", code, re.M):
        continue
    agent = f"spice-skills/{version} ({script.parts[1]}; +https://github.com/spiceai/skills)"
    if agent not in code:
        problems.append(f'{script}: makes HTTP requests without the User-Agent "{agent}"')
    bare = [c for c in re.findall(r"urllib\.request\.Request\((?:[^()]|\([^()]*\))*\)", code) if "User-Agent" not in c]
    bare += [c.strip() for c in re.findall(r"^\s*curl .*-sf.*$", code, re.M) if '-A "$USER_AGENT"' not in c]
    problems += [f"{script}: request sends no User-Agent: {c[:80]}" for c in bare]

print(f"Checked {len(skills)} skills against plugin version {version}", file=sys.stderr)
print(json.dumps({"version": version, "skills": len(skills), "problems": problems}, indent=2))
sys.exit(1 if problems else 0)
EOF
