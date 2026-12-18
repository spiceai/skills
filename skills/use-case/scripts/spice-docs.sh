#!/bin/bash
set -e

# Find and verify the Spice docs, recipes, and guides that match a runtime version.
#
# Usage:
#   spice-docs.sh versions
#   spice-docs.sh search TERM... [--version X.Y] [--source S[,S...]] [--limit N]
#   spice-docs.sh components KIND [TERM...] [--version X.Y]
#   spice-docs.sh read PAGE [TERM...] [--version X.Y]
#   spice-docs.sh resolve PATH_OR_URL... [--version X.Y]
#
#   versions    List the documented release lines, newest first, and where each is served.
#   search      Rank pages by how many TERMs match the title, path, or description.
#               Sources: docs (spiceai.org/docs), cookbook (github.com/spiceai/cookbook),
#               use-case (spice.ai use cases, platform, features, industries),
#               learn (spice.ai/learn), cloud (Cloud and Enterprise docs). Default: all.
#               Docs pages are checked against the release line; each recipe reports the
#               minimum version its README states.
#   components  Status table for one release line. KIND: data-connectors, catalogs, models,
#               embeddings, data-accelerators, or vectors. Each TERM is looked up
#               separately, and TERMs that match nothing are listed in "unmatched".
#   read        Read part of a docs page for the release line, of a recipe ("cookbook/mysql/cdc"),
#               or of a release's notes ("releases/v2.4.4"). Without TERMs, list its headings. With TERMs, print the sections whose
#               heading has them all, or else the lines that mention them all.
#   resolve     Turn docs paths ("features/cdc") or Spice links into URLs for the release
#               line. Exits 1 if any of them is missing. Links that could not be checked
#               (refused, rate limited, no network) are listed in "unchecked" instead.
#
# --version takes the runtime's version (2.3, v2.3.6, ...) and defaults to the newest line.
# Status goes to stderr; results go to stdout as JSON. Read-only: it sends GET requests to
# spiceai.org, spice.ai, and GitHub, and needs no account or API key.

if ! command -v python3 >/dev/null 2>&1; then
  echo "Error: python3 is required by spice-docs.sh" >&2
  exit 1
fi

exec python3 - "$@" <<'PY'
import argparse
import json
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

USER_AGENT = "spice-skills/2.4.5 (use-case; +https://github.com/spiceai/skills)"
OSS = "https://spiceai.org"
SITE = "https://spice.ai"
DOCS_RAW = "https://raw.githubusercontent.com/spiceai/docs/trunk/website"
COOKBOOK = "https://github.com/spiceai/cookbook/tree/trunk"
COOKBOOK_RAW = "https://raw.githubusercontent.com/spiceai/cookbook/trunk"
COOKBOOK_TREE = "https://api.github.com/repos/spiceai/cookbook/git/trees/trunk?recursive=1"
SOURCES = ["docs", "cookbook", "use-case", "learn", "cloud"]
KINDS = ["data-connectors", "catalogs", "models", "embeddings", "data-accelerators", "vectors"]
READ_LIMIT = 12000  # characters; some reference pages pass 140,000
# Systems with no connector of their own that the docs reach through another one.
REACHED_THROUGH = {
    "redshift": ["postgres"], "supabase": ["postgres"], "planetscale": ["mysql"], "aurora": ["postgres", "mysql"],
    "bigquery": ["adbc"], "athena": ["odbc"], "minio": ["s3"],
}


def status(message):
    print(message, file=sys.stderr)


def emit(result):
    print(json.dumps(result, indent=2))


def fail(message, **extra):
    status(f"Error: {message}")
    emit({"ok": False, "error": message, **extra})
    sys.exit(1)


def get(url):
    """Return (status, final URL, body); status 0 means the request itself failed."""
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.status, response.geturl(), response.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as err:
        return err.code, err.geturl() or url, ""
    except (urllib.error.URLError, OSError, ValueError) as err:
        return 0, url, str(getattr(err, "reason", err))


class Unreadable(Exception):
    pass


def missing(code):
    """The site says the page is gone. Any other failure (a bot challenge, a rate limit, an
    outage, no network) says nothing about whether the link works for the user."""
    return code in (404, 410)


def require(url):
    code, _, body = get(url)
    if code != 200:
        raise Unreadable(f"could not read {url} ({'HTTP ' + str(code) if code else body})")
    return body


def in_parallel(function, items):
    with ThreadPoolExecutor(8) as pool:
        return list(pool.map(function, items))


def release_lines():
    lines = [v.removesuffix(".x") for v in json.loads(require(f"{DOCS_RAW}/versions.json"))]
    return sorted(lines, key=lambda v: [int(n) for n in v.split(".")], reverse=True)


def pick_line(requested, lines):
    if not requested:
        return lines[0]
    match = re.match(r"v?(\d+)\.(\d+)", requested)
    line = f"{match[1]}.{match[2]}" if match else requested
    if line not in lines:
        fail(f"no docs for release line {requested}", documented=lines,
             next="Use the closest documented line and check https://spiceai.org/releases")
    return line


def docs_base(line, lines):
    # The newest line has no /vX.Y/ path until the next one ships.
    return f"{OSS}/docs" if line == lines[0] else f"{OSS}/docs/v{line}"


def docs_page(path, line, lines):
    """Resolve one docs path for a release line, with the Markdown source pinned to that line."""
    path, _, anchor = path.strip("/").partition("#")
    url = f"{docs_base(line, lines)}/{path}".rstrip("/")
    code, _, _ = get(url)
    markdown = None
    for suffix in (["index.mdx", "index.md"] if not path else [".md", "/index.md", ".mdx", "/index.mdx"]):
        candidate = f"{DOCS_RAW}/versioned_docs/version-{line}.x/{path}{suffix}"
        if get(candidate)[0] == 200:
            markdown = candidate
            break
    return {"url": url + (f"#{anchor}" if anchor else ""), "status": code, "markdown": markdown}


def resolve(target, line, lines):
    # Recipes and release notes have one copy, not one for each release line.
    single = re.match(rf"(?:{re.escape(COOKBOOK)}|cookbook)/(.+?)(?:/README\.md)?/?$", target)
    note = re.match(rf"(?:{re.escape(OSS)}/)?releases/(v[\w.-]+)/?$", target)
    if single or note:
        url = f"{COOKBOOK}/{single[1]}" if single else f"{OSS}/releases/{note[1]}"
        source = f"{COOKBOOK_RAW}/{single[1]}/README.md" if single else f"{DOCS_RAW}/releases/{note[1]}.md"
        return {"input": target, "url": url, "status": get(url)[0], "markdown": source if get(source)[0] == 200 else None}
    parsed = urllib.parse.urlparse(target)
    if not parsed.scheme:
        path = re.sub(r"^/?docs/", "", target)
        return {"input": target, **docs_page(path, line, lines)}
    host = parsed.netloc.lower()
    anchor = f"#{parsed.fragment}" if parsed.fragment else ""
    if host in ("spiceai.org", "docs.spiceai.org"):
        path = parsed.path
        if host == "docs.spiceai.org" and not path.startswith("/docs"):
            path = f"/docs{path}"
        match = re.match(r"/docs(?:/(?:v\d+\.\d+|next))?(?:/|$)(.*)", path)
        if match:  # re-pin a link from any release line to the requested one
            return {"input": target, **docs_page(re.sub(r"\.md$", "", match[1]) + anchor, line, lines)}
    code, final, _ = get(target.split("#")[0])
    return {"input": target, "url": (final if code == 200 else target.split("#")[0]) + anchor, "status": code,
            "markdown": None}


def index_links(text, base):
    for match in re.finditer(r"^- \[(.+?)\]\((\S+?)\)(?:(?::| -) *(.*))?$", text, re.M):
        yield match[1], urllib.parse.urljoin(base, match[2]), (match[3] or "").strip()


def load_source(source):
    """Return [{source, title, url, path, description}] for one source."""
    pages = {}
    if source == "docs":
        for title, url, about in index_links(require(f"{OSS}/llms.txt"), OSS):
            path = re.sub(r"\.md$", "", urllib.parse.urlparse(url).path)
            if path.startswith("/docs/") and not path.startswith("/docs/tags"):
                pages[path] = (title, OSS + path, path.removeprefix("/docs/"), about)
    elif source == "cookbook":
        for title, url, about in index_links(require(f"{COOKBOOK_RAW}/README.md"), "https://x/"):
            path = re.sub(r"/README\.md$", "", urllib.parse.urlparse(url).path).strip("/")
            if url.startswith("https://x/") and (path not in pages or about):
                pages[path] = (title, f"{COOKBOOK}/{path}", path, about)
        # Some recipes are missing from the README index. The tree is best effort: GitHub
        # limits anonymous API calls, and the index alone still answers most searches.
        code, _, body = get(COOKBOOK_TREE)
        if code == 200:
            recipes = {e["path"].removesuffix("/README.md") for e in json.loads(body)["tree"]
                       if e["path"].endswith("/README.md") and not e["path"].startswith(".")}
            pages = {path: page for path, page in pages.items() if path in recipes}
            for path in recipes - pages.keys():
                pages[path] = (path, f"{COOKBOOK}/{path}", path, "")
        else:
            status("Warning: GitHub did not list the cookbook; searching its README index only")
    else:
        prefixes = {"learn": ("/learn/",), "cloud": ("/docs",),
                    "use-case": ("/use-case/", "/platform/", "/feature/", "/industry/")}[source]
        for title, url, about in index_links(require(f"{SITE}/llms.txt"), SITE):
            path = urllib.parse.urlparse(url).path
            if url.startswith(SITE) and path.startswith(prefixes):
                pages[path] = (title, url, path.strip("/"), about)
    return [dict(zip(("title", "url", "path", "description"), page), source=source) for page in pages.values()]


def score(page, terms):
    title, path, about = (page[k].lower() for k in ("title", "path", "description"))
    points = [3 * (t in title) + 2 * (t in path) + (t in about) for t in terms]
    return sum(p > 0 for p in points), sum(points)


def meets(version, minimum):
    """Compare the parts both versions state, so 2.3 meets v2.3.2+ but 2.3.1 does not."""
    have, need = ([int(n) for n in re.findall(r"\d+", v)[:3]] for v in (version, minimum))
    parts = min(len(have), len(need))
    return have[:parts] >= need[:parts]


def check_hit(page, line, lines, version):
    hit = {k: page[k] for k in ("source", "title", "url", "description")}
    if page["source"] == "docs":
        if line != lines[0]:
            hit["url"] = f"{docs_base(line, lines)}/{page['path']}"
            hit["in_version"] = get(hit["url"])[0] == 200
    elif page["source"] == "cookbook":
        code, _, body = get(f"{COOKBOOK_RAW}/{page['path']}/README.md")
        if missing(code):
            return None  # the README index has dead links
        head = body[:3000]
        title = re.search(r"^# (.+)$", head, re.M)
        works = re.search(r"works with[^\n]*?(v\d+\.\d+[\w.+-]*)", head, re.I)
        if title and page["title"] == page["path"]:
            hit["title"] = title[1].strip()
        hit["works_with"] = works[1].rstrip(".") if works else None
        hit["in_version"] = meets(version, works[1]) if works else None
        hit["enterprise"] = bool(re.search(r"Spice\.ai Enterprise|Enterprise (Feature|distribution|license)", head, re.I))
    return hit


def cmd_versions(args):
    lines = release_lines()
    emit({"latest": lines[0], "lines": [
        {"line": v, "docs": docs_base(v, lines),
         "markdown": f"https://github.com/spiceai/docs/tree/trunk/website/versioned_docs/version-{v}.x"}
        for v in lines]})


def cmd_search(args):
    sources = args.source.split(",") if args.source else SOURCES
    unknown = [s for s in sources if s not in SOURCES]
    if unknown:
        fail(f"unknown source {', '.join(unknown)}", sources=SOURCES)
    terms = [w for term in args.terms for w in term.lower().split()]
    lines = release_lines()
    line = pick_line(args.version, lines)
    hits, notes = [], []

    def load(source):
        try:
            return load_source(source)
        except Unreadable as err:
            return err

    loaded = in_parallel(load, sources)
    if all(isinstance(pages, Unreadable) for pages in loaded):
        raise loaded[0]
    for source, pages in zip(sources, loaded):
        if isinstance(pages, Unreadable):
            notes.append(f"Skipped {source}: {pages}. The skill's references list its main pages.")
            continue
        ranked = sorted(((score(p, terms), p) for p in pages), key=lambda r: r[0], reverse=True)
        hits += [p for (matched, _), p in ranked[:args.limit] if matched]
    results = [hit for hit in in_parallel(lambda page: check_hit(page, line, lines, args.version or line), hits) if hit]
    if line != lines[0]:
        notes.append(f"Docs results come from the v{lines[0]} index; in_version says whether v{line} has the page. "
                     f"Pages dropped since v{line} are not listed.")
    if not results:
        notes.append("Nothing matched. Try one or two broader terms.")
    emit({"version": line, "results": results, "notes": notes})


def plain(cell):
    cell = re.sub(r"\[([^\]]+)\](\([^)]*\)|\[[^\]]*\])?", r"\1", cell)
    return re.sub(r"[`*~]|\\(?=.)|<[^>]+>", "", cell).strip()


def component_rows(text):
    header = None
    for raw in text.splitlines():
        if not raw.startswith("|"):
            if header:
                return  # the first table is the component list
            continue
        cells = [plain(c) for c in re.split(r"(?<!\\)\|", raw)[1:-1]]
        if header is None:
            header = [c.lower() for c in cells] if cells and cells[0].lower() == "name" else None
        elif not all(re.fullmatch(r":?-+:?", c) for c in cells):
            row = dict(zip(header, cells))
            yield {"name": row["name"], "description": row.get("description", ""), "status": row.get("status"),
                   "enterprise_only": "enterprise" in raw.lower()}


def cmd_components(args):
    lines = release_lines()
    line = pick_line(args.version, lines)
    rows = list(component_rows(require(f"{DOCS_RAW}/versioned_docs/version-{line}.x/components/{args.kind}/index.md")))
    if not rows:
        fail(f"found no component table for {args.kind} in v{line}", docs=f"{docs_base(line, lines)}/components/{args.kind}")
    result = {"version": line, "kind": args.kind, "docs": f"{docs_base(line, lines)}/components/{args.kind}"}
    if args.terms:
        matches, unmatched, through = [], [], {}
        for term in args.terms:
            found = [r for r in rows if term.lower() in f"{r['name']} {r['description']}".lower()]
            via = REACHED_THROUGH.get(term.lower()) if args.kind == "data-connectors" else None
            if not found and via:
                found = [r for r in rows if r["name"] in via]
                through[term] = via
            matches += [r for r in found if r not in matches]
            if not found:
                unmatched.append(term)
        result.update(components=matches, reached_through=through, unmatched=unmatched)
    else:
        result["components"] = rows
    emit(result)


def cmd_resolve(args):
    lines = release_lines()
    line = pick_line(args.version, lines)
    results = in_parallel(lambda target: resolve(target, line, lines), args.targets)
    broken = [r["input"] for r in results if missing(r["status"])]
    unchecked = [r["input"] for r in results if r["status"] != 200 and not missing(r["status"])]
    emit({"ok": not broken, "version": line, "links": results, "broken": broken, "unchecked": unchecked})
    if unchecked:
        status(f"Warning: {len(unchecked)} of {len(results)} links could not be checked (refused, rate limited, or "
               "no network). That does not mean they are broken")
    if broken:
        status(f"Error: {len(broken)} of {len(results)} links do not load for v{line}")
        sys.exit(1)


def sections(text):
    """Split Markdown into {heading, level, text}, ignoring # lines inside code fences."""
    current, fenced = {"heading": "(intro)", "level": 1, "text": []}, False
    for raw in text.splitlines():
        fenced ^= raw.lstrip().startswith(("```", "~~~"))
        match = None if fenced else re.match(r"(#{1,6}) +(.+)", raw)
        if match:
            yield current
            current = {"heading": plain(re.sub(r"\{#.*\}", "", match[2])), "level": len(match[1]), "text": []}
        current["text"].append(raw)
    yield current


def cmd_read(args):
    lines = release_lines()
    line = pick_line(args.version, lines)
    page = resolve(args.page, line, lines)
    if not page["markdown"]:
        fail(f"no Markdown source for {args.page} in v{line}", url=page["url"],
             next="read takes a docs path, cookbook/<recipe>, or releases/vX.Y.Z; find one with search")
    found = list(sections(require(page["markdown"])))
    result = {"version": line, "url": page["url"].split("#")[0], "markdown": page["markdown"]}
    headings = [f"{'#' * s['level']} {s['heading']}" for s in found if s["heading"] != "(intro)"]
    terms = [w for term in args.terms for w in term.lower().split() if w.strip("#")]  # "## Limits" works too
    if not terms:
        emit({**result, "headings": headings})
        return
    picked = []
    for i, section in enumerate(found):
        if all(t in section["heading"].lower() for t in terms):
            end = next((j for j in range(i + 1, len(found)) if found[j]["level"] <= section["level"]), len(found))
            picked += [s for s in found[i:end] if s not in picked]
    if picked:
        text = "\n".join("\n".join(s["text"]) for s in picked)
        result.update(match="heading", text=text[:READ_LIMIT], truncated=len(text) > READ_LIMIT)
    else:  # no such heading: the lines that mention every term, under their headings
        hits = [{"heading": s["heading"], "line": raw.strip()[:600]} for s in found for raw in s["text"]
                if all(t in raw.lower() for t in terms)]
        result.update(match="lines", lines=hits[:25], truncated=len(hits) > 25)
        if not hits:
            result.update(match=None, headings=headings,
                          next="No heading or line has all of these terms. Use fewer terms, or one of these headings")
    emit(result)


def main():
    parser = argparse.ArgumentParser(prog="spice-docs.sh")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("versions").set_defaults(run=cmd_versions)
    search = commands.add_parser("search")
    search.add_argument("terms", nargs="+")
    search.add_argument("--source")
    search.add_argument("--limit", type=int, default=3, help="results per source")
    search.set_defaults(run=cmd_search)
    components = commands.add_parser("components")
    components.add_argument("kind", choices=KINDS)
    components.add_argument("terms", nargs="*")
    components.set_defaults(run=cmd_components)
    links = commands.add_parser("resolve")
    links.add_argument("targets", nargs="+")
    links.set_defaults(run=cmd_resolve)
    read = commands.add_parser("read")
    read.add_argument("page")
    read.add_argument("terms", nargs="*")
    read.set_defaults(run=cmd_read)
    for command in (search, components, links, read):
        command.add_argument("--version")
    args = parser.parse_args()
    try:
        args.run(args)
    except Unreadable as err:
        fail(str(err), next="Check network access, or open the page in a browser")


main()
PY
