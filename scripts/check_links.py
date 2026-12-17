#!/usr/bin/env python3
"""Load every Spice docs, cookbook, and guide link in the skills and the README.

Needs network access, so it is a maintainer command rather than part of `make check`.
Checks that each page loads, that anchors exist on spiceai.org pages, and that docs paths
in the use-case references resolve. Prints a JSON summary. Exits 1 on a dead link, and also when a
site refuses to serve one (a bot challenge or rate limit), because that link is then unverified.
spice.ai challenges bursts of requests, so its pages load one at a time.
"""

from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
VERSION = json.loads((ROOT / ".claude-plugin/plugin.json").read_text())["version"]
USER_AGENT = f"spice-skills/{VERSION} (link-check; +https://github.com/spiceai/skills)"
LINK = re.compile(r"\]\((https://(?:spiceai\.org|spice\.ai|github\.com/spiceai)[^)\s]*)\)")
# Pages that need a signed-in user or a POST request.
SKIP = re.compile(r"spice\.ai/(?:settings|account|api)/")
REFUSED = ("HTTP 403", "HTTP 429")
PATTERNS = ROOT / "skills/use-case/references/patterns.md"


def collect():
    links = {}
    for path in [ROOT / "README.md", *sorted((ROOT / "skills").glob("**/*.md"))]:
        name = str(path.relative_to(ROOT))
        for url in LINK.findall(path.read_text()):
            if not SKIP.search(url):
                links.setdefault(url, set()).add(name)
    # patterns.md lists bare paths so that they can be resolved for any release line.
    bases = {"Docs": "https://spiceai.org/docs/", "Pages": "https://spice.ai", "Guides": "https://spice.ai",
             "Recipes": "https://github.com/spiceai/cookbook/tree/trunk/"}
    for kind, items in re.findall(r"^- (Docs|Recipes|Pages|Guides): (.*)$", PATTERNS.read_text(), re.M):
        for item in re.findall(r"`([^`]+)`", items):
            url = item if item.startswith("https://") else bases[kind] + item
            links.setdefault(url, set()).add(str(PATTERNS.relative_to(ROOT)))
    return links


def check(url):
    page, _, anchor = url.partition("#")
    request = urllib.request.Request(page, headers={"User-Agent": USER_AGENT})
    for _ in range(2):  # one retry, for a timeout or a transient 5xx
        try:
            with urllib.request.urlopen(request, timeout=40) as response:
                body = response.read().decode("utf-8", "replace")
            if anchor and "spiceai.org" in page and not re.search(rf'id="?{re.escape(anchor)}["\s>]', body):
                return f"anchor #{anchor} not found"
            return None
        except urllib.error.HTTPError as err:
            problem = f"HTTP {err.code}"
            if err.code < 500 and err.code != 429:
                break
        except OSError as err:
            problem = str(getattr(err, "reason", err))
    return problem


def check_slowly(urls):
    results = {}
    for url in urls:
        results[url] = check(url)
        if results[url] in REFUSED:
            # The site is turning this client away; more requests only prolong that.
            return {**dict.fromkeys(urls, f"not checked: {results[url]} from spice.ai"), **results}
        time.sleep(1)
    return results


def main():
    links = collect()
    paced = [url for url in links if url.startswith("https://spice.ai")]
    others = [url for url in links if url not in paced]
    with ThreadPoolExecutor(8) as pool:
        slow = pool.submit(check_slowly, paced)
        results = {**dict(zip(others, pool.map(check, others))), **slow.result()}
    report = {"dead": [], "unchecked": []}
    for url, problem in results.items():
        if problem:
            kind = "unchecked" if problem in REFUSED or problem.startswith("not checked") else "dead"
            report[kind].append({"url": url, "problem": problem, "files": sorted(links[url])})
    for link in report["dead"]:
        print(f"FAIL {link['url']}: {link['problem']} ({', '.join(link['files'])})", file=sys.stderr)
    if report["unchecked"]:
        print(f"Could not check {len(report['unchecked'])} links: the site refused this client. Retry later.", file=sys.stderr)
    print(json.dumps({"links": len(links), **report}, indent=2))
    return 1 if report["dead"] or report["unchecked"] else 0


if __name__ == "__main__":
    sys.exit(main())
