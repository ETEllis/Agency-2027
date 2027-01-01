#!/usr/bin/env python3
"""Run locally. No credentials, account changes, real VMs or root commands."""
import base64
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import subprocess
import tempfile
import threading
import unittest

HOST = Path(__file__).resolve().parent / "agency-host"


def cli(*args, ok=True):
    cmd = subprocess.run([str(HOST), *map(str, args)], capture_output=True, text=True, timeout=20)
    if (cmd.returncode == 0) != ok:
        raise AssertionError(f"command {args} exited {cmd.returncode}, {cmd.stderr}")
    return cmd.stdout


class HostTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.tmpdir = Path(self.tmp.name)

    def fixture(self, arch):
        # A minimally recognizable, non-executable ELF fixture, never run.
        hdr = bytearray(64)
        hdr[:6] = b"\x7fELF\x02\x01"
        hdr[16] = 2
        hdr[18] = {"amd64": 62, "arm64": 183}[arch]
        file = self.tmpdir / ("fixture-" + arch)
        file.write_bytes(hdr)
        return file

    def test_private_package_for_each_provider(self):
        plans = json.loads(cli("plan", "--json"))
        self.assertEqual({item["id"] for item in plans}, {"aws", "gcp", "oracle", "vps"})
        for provider in plans:
            with self.subTest(id=provider["id"]):
                self.assertTrue(provider["terms"] and provider["steps"] and provider["limits"])
                self.assertIn(provider["source"], provider["sources"])
                self.assertTrue(all(x.startswith("https://") for x in provider["sources"]))
                arch = "arm64" if provider["id"] == "oracle" else "amd64"
                binary = self.fixture(arch)
                folder = self.tmpdir / ("host " + provider["id"])
                cli("prepare", provider["id"], "--domain", "office.example.com", "--out", folder, "--binary", binary)
                result = json.loads(cli("verify", folder))
                self.assertEqual(result["binary"], "verified")
                self.assertEqual(result["provider"], provider["id"])
                self.assertEqual(folder.stat().st_mode & 0o077, 0)
                self.assertFalse((folder / "owner.token").exists())
                cloud = json.loads((folder / "cloud-init.yaml").read_text().split("\n",1)[1])
                startup = base64.b64decode(cloud["write_files"][0]["content"])
                self.assertNotIn(binary.read_bytes(), startup)
                self.assertNotIn(b"PRIVATE KEY", startup)
                for script in ("apply.sh", "remove.sh"):
                    result = subprocess.run(["bash", str(folder / script)], capture_output=True, text=True, check=True)
                    self.assertIn("--confirm", result.stdout)
                self.assertIn("No cloud resources", cli("remove", provider["id"]))
                cli("prepare", provider["id"], "--domain", "office.example.com", "--out", folder, "--binary", binary, ok=False)
                self.assertEqual(binary.read_bytes(), (folder / "agency").read_bytes())
                (folder / "agency-studio.service").write_text("changed")
                cli("verify", folder, ok=False)

    def test_digest_only_and_tampered_binary(self):
        binary = self.fixture("arm64")
        digest = hashlib.sha256(binary.read_bytes()).hexdigest()
        folder = self.tmpdir / "digest"
        cli("prepare", "oracle", "--domain", "office.example.com", "--out", folder, "--sha256", digest, "--arch", "arm64")
        self.assertEqual(json.loads(cli("verify", folder))["binary"], "missing")
        (folder / "agency").write_bytes(binary.read_bytes())
        self.assertEqual(json.loads(cli("verify", folder))["binary"], "verified")
        (folder / "agency").write_bytes(binary.read_bytes()+b"changed")
        cli("verify", folder, ok=False)

    def test_invalid_inputs_rejected_before_creation(self):
        binary = self.fixture("amd64")
        folder = self.tmpdir / "unsafe"
        for domain in ("office", "127.0.0.1", "user@host.example", "host.example; echo", "a.x\nruncmd:"):
            cli("prepare", "vps", "--domain", domain, "--out", folder, "--binary", binary, ok=False)
        cli("prepare", "vps", "--domain", "a.example", "--out", folder, "--binary", binary, "--arch", "arm64", ok=False)
        cli("prepare", "gcp", "--domain", "a.example", "--out", folder, "--binary", HOST, ok=False)
        self.assertFalse(folder.exists())
        for url in ("http://host.example", "https://user:pass@host.example", "https://host.example/path", "http://127.0.0.1/?token=no"):
            cli("doctor", url, ok=False)

    def test_doctor_rejects_exposed_state_and_redirect(self):
        class Example(BaseHTTPRequestHandler):
            state = 401
            def do_GET(self):
                if self.path == "/health":
                    self.send_response(200)
                    self.end_headers()
                    self.wfile.write(b'{"ok":true,"service":"agency","version":1}')
                    return
                self.send_response(Example.state)
                if Example.state == 302:
                    self.send_header("Location", "/health")
                self.end_headers()
            def log_message(self, *args):
                pass
        srv = HTTPServer(("127.0.0.1",0), Example)
        self.addCleanup(srv.server_close)
        thread = threading.Thread(target=srv.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(srv.shutdown)
        base = f"http://127.0.0.1:{srv.server_port}"
        self.assertEqual(json.loads(cli("doctor",base))["privateStateWithoutToken"],401)
        for status in (200,302,500):
            Example.state = status
            cli("doctor", base, ok=False)


if __name__ == "__main__":
    unittest.main(verbosity=2)
