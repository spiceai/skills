"""spice-launch.sh reaches Spice Cloud only through `spice cloud api`, never with a credential of its own.

Each test runs the script's Python against a stub `spice` executable that records its arguments and standard
input and answers as the CLI does: with `--include`, a status line, headers, a blank line, and the body on
stdout; with `--machine`, a JSON error on stderr when no response came back.
"""

import json
import os
from pathlib import Path
import stat
import tempfile
from types import SimpleNamespace
import unittest
from unittest import mock


SCRIPT = Path(__file__).resolve().parents[1] / "skills/launch/scripts/spice-launch.sh"

STUB = r"""#!/usr/bin/env python3
import json, os, sys
here = os.path.dirname(os.path.abspath(__file__))
args = sys.argv[1:]
if args[:3] == ["cloud", "api", "--help"]:
    sys.exit(0 if os.path.exists(os.path.join(here, "supported")) else 2)
with open(os.path.join(here, "calls.jsonl"), "a") as log:
    log.write(json.dumps({"args": args, "stdin": sys.stdin.read()}) + "\n")
answers = json.load(open(os.path.join(here, "answers.json")))
answer = answers.pop(0) if len(answers) > 1 else answers[0]
json.dump(answers, open(os.path.join(here, "answers.json"), "w"))
sys.stdout.write(answer.get("stdout", ""))
sys.stderr.write(answer.get("stderr", ""))
sys.exit(answer.get("exit", 0))
"""


class CommandResult(Exception):
    def __init__(self, data, ok):
        self.data = data
        self.ok = ok


def response(status, body="", headers=("content-type: application/json",)):
    head = "".join(f"{h}\n" for h in headers)
    return {"stdout": f"HTTP/1.1 {status}\n{head}\n{body}", "exit": 0 if status.startswith("2") else 1}


def cli_error(code, message):
    return {"stderr": json.dumps({"status": "error", "error": {"code": code, "message": message}}) + "\n", "exit": 1}


class LaunchCloudApiTests(unittest.TestCase):
    def setUp(self):
        source = SCRIPT.read_text().split("<<'PY'\n", 1)[1].rsplit("\nPY", 1)[0]
        source = source.rsplit("\nmain()", 1)[0]
        self.ns = {"__name__": "launch_test"}
        exec(compile(source, str(SCRIPT), "exec"), self.ns)
        self.ns["emit"] = self.emit
        self.ns["status"] = lambda msg: None

        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)
        stub = self.dir / "spice"
        stub.write_text(STUB)
        stub.chmod(stub.stat().st_mode | stat.S_IXUSR)
        (self.dir / "supported").touch()
        self.ctx = SimpleNamespace(cli=str(stub), org="acme", dir=self.dir, cloud_api=None)

    def emit(self, data, ok=True):
        raise CommandResult(data, ok)

    def answer(self, *answers):
        (self.dir / "answers.json").write_text(json.dumps(list(answers)))

    def calls(self):
        log = self.dir / "calls.jsonl"
        return [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []

    def test_a_call_runs_the_cli_passthrough_with_the_org_and_no_credential(self):
        self.answer(response("200 OK", '{"projects": [{"id": 7, "name": "orders"}]}'))
        code, data = self.ns["api"](self.ctx, "GET", "/v1/projects")
        self.assertEqual(code, 200)
        self.assertEqual(data, {"projects": [{"id": 7, "name": "orders"}]})
        (call,) = self.calls()
        self.assertEqual(call["args"][:6], ["--machine", "cloud", "api", "-X", "GET", "/v1/projects"])
        self.assertIn("--include", call["args"])
        self.assertEqual(call["args"][call["args"].index("--org") + 1], "acme")
        self.assertNotIn("--input", call["args"])
        self.assertFalse(any("bearer" in a.lower() or "token" in a.lower() for a in call["args"]))

    def test_a_body_goes_to_the_cli_on_standard_input(self):
        self.answer(response("201 Created", '{"id": 3}'))
        code, data = self.ns["api"](self.ctx, "POST", "/v1/projects/7/monitors", {"name": "launch: drill"})
        self.assertEqual((code, data), (201, {"id": 3}))
        (call,) = self.calls()
        self.assertEqual(call["args"][call["args"].index("--input") + 1], "-")
        self.assertEqual(json.loads(call["stdin"]), {"name": "launch: drill"})

    def test_an_http_error_is_a_status_not_a_failure(self):
        self.answer(response("404 Not Found", '{"code": "not_found"}'))
        self.assertEqual(self.ns["api"](self.ctx, "GET", "/v1/projects/9"), (404, {"code": "not_found"}))

    def test_a_response_without_headers_or_body(self):
        self.answer(response("204 No Content", headers=()))
        self.assertEqual(self.ns["api"](self.ctx, "DELETE", "/v1/projects/7/monitors/3"), (204, None))

    def test_org_level_calls_name_no_org(self):
        self.answer(response("200 OK", '{"orgs": []}'))
        self.ns["api"](self.ctx, "GET", "/v1/orgs", org=False)
        self.assertNotIn("--org", self.calls()[0]["args"])

    def test_transient_statuses_are_retried(self):
        self.answer(response("503 Service Unavailable", "{}"), response("200 OK", '{"ok": true}'))
        with mock.patch("time.sleep"):
            self.assertEqual(self.ns["api"](self.ctx, "GET", "/v1/limits"), (200, {"ok": True}))
        self.assertEqual(len(self.calls()), 2)

    def test_a_cli_that_is_not_signed_in_is_a_blocker(self):
        self.answer(cli_error("not_authenticated", "Not logged in to Spice Cloud"))
        code, blocker = self.ns["api"](self.ctx, "GET", "/v1/orgs", org=False, soft=True)
        self.assertIsNone(code)
        self.assertEqual(blocker["blocker"], "cloud_sign_in_missing")
        self.assertEqual(blocker["cli_error"], "not_authenticated")
        self.assertEqual(len(self.calls()), 1, "a sign-in failure is not retried")
        with self.assertRaises(CommandResult) as caught:
            self.ns["api"](self.ctx, "GET", "/v1/orgs", org=False)
        self.assertFalse(caught.exception.ok)
        self.assertEqual(caught.exception.data["blocker"], "cloud_sign_in_missing")

    def test_a_rejected_sign_in_is_a_blocker(self):
        self.answer(response("401 Unauthorized", '{"error": "token expired"}'))
        code, blocker = self.ns["api"](self.ctx, "GET", "/v1/orgs", org=False, soft=True)
        self.assertIsNone(code)
        self.assertEqual(blocker["blocker"], "cloud_sign_in_missing")

    def test_a_cli_without_the_passthrough_is_a_blocker_before_any_call(self):
        (self.dir / "supported").unlink()
        code, blocker = self.ns["api"](self.ctx, "GET", "/v1/orgs", soft=True)
        self.assertIsNone(code)
        self.assertEqual(blocker["blocker"], "cli_too_old")
        self.assertEqual(self.calls(), [])

    def test_working_credential_reports_the_cli_sign_in(self):
        self.answer(response("200 OK", '{"orgs": [{"name": "acme", "role": "owner", "id": 1}]}'))
        source, orgs = self.ns["working_credential"](self.ctx)
        self.assertEqual(source, "the Spice CLI's sign-in")
        self.assertEqual(orgs, [{"name": "acme", "role": "owner"}])

    def test_local_names_never_return_values(self):
        (self.dir / ".env.local").write_text("DB_PASSWORD=hunter2\nEMPTY=\n")
        with mock.patch.dict(os.environ, {"FROM_SHELL": "value"}):
            names = self.ns["local_names"](self.dir)
        self.assertIn("DB_PASSWORD", names)
        self.assertIn("FROM_SHELL", names)
        self.assertNotIn("EMPTY", names)
        self.assertNotIn("hunter2", names)


if __name__ == "__main__":
    unittest.main()
