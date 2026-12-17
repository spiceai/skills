"""Exercise the use-case docs helper against canned pages; no network calls."""

from pathlib import Path
from types import SimpleNamespace
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "skills/use-case/scripts/spice-docs.sh"
RAW = "https://raw.githubusercontent.com/spiceai/docs/trunk/website"
COOKBOOK_RAW = "https://raw.githubusercontent.com/spiceai/cookbook/trunk"
CONNECTORS = """
| Name | Description | Status | Protocol/Format |
| ---- | ----------- | ------ | --------------- |
| `postgres` | PostgreSQL (with native WAL CDC) | Stable | |
| `adbc` | ADBC | Stable | Arrow |
| `databricks (mode: delta_lake)` | [Databricks][databricks] | Stable | S3/Delta Lake |
| `scylladb` | ScyllaDB (Spice.ai Enterprise) | Alpha | |

| Name | Description |
| ---- | ----------- |
| `not_a_connector` | A later table on the page |
"""


class Result(Exception):
    def __init__(self, data):
        self.data = data


class SpiceDocsTests(unittest.TestCase):
    def setUp(self):
        source = SCRIPT.read_text().split("<<'PY'\n", 1)[1].rsplit("\nPY", 1)[0]
        source = source.rsplit("\nmain()", 1)[0]
        self.ns = {"__name__": "spice_docs_test"}
        exec(compile(source, str(SCRIPT), "exec"), self.ns)
        self.pages = {
            f"{RAW}/versions.json": '["2.4.x", "2.10.x", "2.3.x"]',
            f"{RAW}/versioned_docs/version-2.10.x/components/data-connectors/index.md": CONNECTORS,
            f"{RAW}/versioned_docs/version-2.3.x/features/cdc/index.md": "# CDC",
            "https://spiceai.org/docs/features/cdc": "html",
            "https://spiceai.org/docs/v2.3/features/cdc": "html",
            "https://spiceai.org/llms.txt": "- [CDC](/docs/features/cdc.md): Streams changes.\n"
                                            "- [OTLP](/docs/features/otlp.md): Streams telemetry.\n"
                                            "- [2 docs tagged CDC](/docs/tags/cdc.md): Tag page.\n",
            f"{COOKBOOK_RAW}/README.md": "- [CDC recipe](./cdc/README.md) - Streams changes.\n"
                                         "- [Dead CDC](./gone/README.md) - Streams changes.\n",
            f"{COOKBOOK_RAW}/cdc/README.md": "# CDC recipe\n\nWorks with `v2.3.2+`\n",
            self.ns["COOKBOOK_TREE"]: '{"tree": [{"path": "cdc/README.md"}]}',
        }
        self.blocked = ("https://blocked.invalid",)
        self.ns.update(get=self.get, emit=self.emit, status=lambda message: None)

    def get(self, url):
        if url.startswith(self.blocked):
            return 403, url, ""
        return (200, url, self.pages[url]) if url in self.pages else (404, url, "")

    def emit(self, data):
        raise Result(data)

    def run_command(self, name, **args):
        args = SimpleNamespace(**{"version": None, "source": None, "limit": 5, **args})
        with self.assertRaises(Result) as caught:
            self.ns[f"cmd_{name}"](args)
        return caught.exception.data

    def test_lines_sort_by_number_and_only_the_newest_is_unversioned(self):
        result = self.run_command("versions")
        self.assertEqual([v["line"] for v in result["lines"]], ["2.10", "2.4", "2.3"])
        self.assertEqual([v["docs"] for v in result["lines"]], [
            "https://spiceai.org/docs", "https://spiceai.org/docs/v2.4", "https://spiceai.org/docs/v2.3"])

    def test_resolve_moves_a_link_to_the_requested_line(self):
        result = self.run_command("resolve", version="v2.3.6", targets=[
            "features/cdc", "https://spiceai.org/docs/v2.4/features/cdc#sources", "https://spiceai.org/docs/next/features/cdc"])
        self.assertTrue(result["ok"])
        self.assertEqual({link["url"].split("#")[0] for link in result["links"]}, {"https://spiceai.org/docs/v2.3/features/cdc"})
        self.assertTrue(result["links"][1]["url"].endswith("#sources"))
        self.assertTrue(result["links"][0]["markdown"].endswith("version-2.3.x/features/cdc/index.md"))

    def test_recipes_and_release_notes_have_short_forms(self):
        self.pages.update({
            "https://github.com/spiceai/cookbook/tree/trunk/cdc": "html", "https://spiceai.org/releases/v2.10.1": "html",
            f"{RAW}/releases/v2.10.1.md": "# v2.10.1\n\n- Debezium. Fixed decimals.\n"})
        result = self.run_command("resolve", version="2.3", targets=["cookbook/cdc", "releases/v2.10.1"])
        self.assertEqual([link["url"] for link in result["links"]],
                         ["https://github.com/spiceai/cookbook/tree/trunk/cdc", "https://spiceai.org/releases/v2.10.1"])
        note = self.run_command("read", version="2.3", page="releases/v2.10.1", terms=["debezium"])
        self.assertEqual([hit["line"] for hit in note["lines"]], ["- Debezium. Fixed decimals."])

    def test_resolve_reports_a_dead_link(self):
        result = self.run_command("resolve", targets=["features/cdc", "https://spice.ai/learn/nope"])
        self.assertFalse(result["ok"])
        self.assertEqual(result["broken"], ["https://spice.ai/learn/nope"])

    def test_a_refused_link_is_unchecked_not_broken(self):
        self.blocked = ("https://spice.ai",)
        result = self.run_command("resolve", targets=["features/cdc", "https://spice.ai/use-case/analytics"])
        self.assertTrue(result["ok"])
        self.assertEqual((result["broken"], result["unchecked"]), ([], ["https://spice.ai/use-case/analytics"]))

    def test_search_survives_a_blocked_site_and_a_rate_limited_tree(self):
        self.blocked = ("https://spice.ai", self.ns["COOKBOOK_TREE"])
        result = self.run_command("search", terms=["cdc"], source="cookbook,learn")
        self.assertEqual([hit["title"] for hit in result["results"]], ["CDC recipe"])  # not the dead index entry
        self.assertTrue(result["notes"][0].startswith("Skipped learn"))

    def test_read_returns_one_section_with_its_subsections(self):
        self.pages[f"{RAW}/versioned_docs/version-2.3.x/features/cdc/index.md"] = (
            "# CDC\n\n## Limits\n\nNo XA.\n\n```bash\n# not a heading\n```\n\n### Types\n\nNo enums.\n\n## Metrics\n\nLag in ms.\n")
        page = dict(version="2.3", page="features/cdc")
        self.assertEqual(self.run_command("read", terms=[], **page)["headings"], ["# CDC", "## Limits", "### Types", "## Metrics"])
        section = self.run_command("read", terms=["limits"], **page)
        self.assertEqual(section["match"], "heading")
        self.assertIn("No enums.", section["text"])
        self.assertNotIn("Lag in ms.", section["text"])
        self.assertEqual(self.run_command("read", terms=["xa"], **page)["lines"], [{"heading": "Limits", "line": "No XA."}])
        self.assertEqual(self.run_command("read", terms=["## Limits"], **page)["text"], section["text"])
        self.assertIn("## Metrics", self.run_command("read", terms=["xa", "lag"], **page)["headings"])

    def test_undocumented_version_is_an_error(self):
        result = self.run_command("resolve", version="1.4", targets=["features/cdc"])
        self.assertFalse(result["ok"])
        self.assertIn("2.3", result["documented"])

    def test_components_flags_editions_aliases_and_gaps(self):
        result = self.run_command("components", kind="data-connectors", terms=["bigquery", "scylla", "salesforce"])
        self.assertEqual([(c["name"], c["enterprise_only"]) for c in result["components"]], [("adbc", False), ("scylladb", True)])
        self.assertEqual(result["reached_through"], {"bigquery": ["adbc"]})
        self.assertEqual(result["unmatched"], ["salesforce"])

    def test_components_reads_only_the_component_table(self):
        names = [c["name"] for c in self.run_command("components", kind="data-connectors", terms=[])["components"]]
        self.assertEqual(names, ["postgres", "adbc", "databricks (mode: delta_lake)", "scylladb"])

    def test_search_marks_pages_and_recipes_the_version_lacks(self):
        result = self.run_command("search", version="2.3.1", terms=["streams"], source="docs,cookbook")
        found = {hit["title"]: hit["in_version"] for hit in result["results"]}
        self.assertEqual(found, {"CDC": True, "OTLP": False, "CDC recipe": False})  # the recipe needs v2.3.2


if __name__ == "__main__":
    unittest.main()
