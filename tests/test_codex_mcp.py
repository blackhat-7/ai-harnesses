"""Exercise stdio calls against an in-memory Codex app server."""

import io
import json
import runpy
import sys
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

bridge = runpy.run_path(str(Path(__file__).parents[1] / "scripts/codex-mcp.py"))


def messages(*rows):
    return io.StringIO("".join(json.dumps(row) + "\n" for row in rows))


class ConnectorTest(unittest.TestCase):
    def test_cached_read_and_unlisted_write(self):
        def call(seq, name):
            return {"id": seq, "method": "tools/call", "params": {"name": name}}

        # A client with a cached schema can skip tools/list entirely.
        incoming = messages(call(1, "gmail_send_email"), call(2, "gmail_get_profile"))
        replies = messages(
            {"id": 1, "result": {}},
            {"id": 2, "result": {"thread": {"id": "test"}}},
            {"method": "thread/started"},
            {
                "id": 3,
                "result": {
                    "data": [
                        {"tools": {"gmail.get_profile": {}, "gmail.send_email": {}}}
                    ]
                },
            },
            {"id": 4, "result": {"content": [], "structuredContent": None}},
        )
        proc = SimpleNamespace(stdin=io.StringIO(), stdout=replies)
        with (
            patch.object(sys, "stdin", incoming),
            patch.object(sys, "stdout", io.StringIO()) as out,
        ):
            bridge["serve"](
                proc,
                {
                    "codex_apps": [
                        "gmail." + t for t in bridge["READS"]["gmail"].split()
                    ]
                },
            )
        blocked, ok = map(json.loads, out.getvalue().splitlines())
        self.assertIn("error", blocked)
        self.assertEqual(ok["result"], {"content": []})
        calls = [json.loads(line) for line in proc.stdin.getvalue().splitlines()]
        self.assertEqual(
            [
                r["params"]["tool"]
                for r in calls
                if r["method"] == "mcpServer/tool/call"
            ],
            ["gmail.get_profile"],
        )
