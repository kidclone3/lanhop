import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import failover


class TestFailover(unittest.TestCase):
    def test_selection(self):
        with patch.object(failover, "discover", return_value=["new"]), \
             patch.object(failover, "reachable") as check:
            for active, online, wanted in [
                ("dock", ["wifi"], "wifi"), ("wifi", ["wifi", "dock"], "dock"),
                ("dock", [], "dock"), ("dock", ["new"], "new")]:
                check.side_effect = lambda ip, port: ip in online
                self.assertEqual(failover.alternative(active, "dock", "wifi", "mac", 24745), wanted)

    def test_roundtrip(self):
        with tempfile.TemporaryDirectory() as home:
            p = Path(home) / "peers.json"
            peers = {"peers": [{"name": "mac", "fingerprint": "test", "address": "wifi:24745"},
                               {"name": "other"}]}
            p.write_text(json.dumps(peers))
            for ip in ["dock", "wifi", "dock"]:
                failover.select_peer(p, "mac", ip + ":24745")
                self.assertEqual(json.loads(p.with_name("peers.json.before-failover").read_text()), peers)
                expected = json.loads(json.dumps(peers))
                expected["peers"][0]["address"] = ip + ":24745"
                self.assertEqual(json.loads(p.read_text()), expected)
                self.assertEqual(p.stat().st_mode & 0o777, 0o600)
