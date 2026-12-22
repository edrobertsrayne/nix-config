#!/usr/bin/env python3
import argparse
import base64
import http.client
import json
import os
import socket
import subprocess
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


def free_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


class MockNtfy:
    def __init__(self):
        self.requests = []
        self.responses = []
        self.lock = threading.Lock()
        outer = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def do_POST(self):
                length = int(self.headers.get("Content-Length", "0") or 0)
                body = self.rfile.read(length).decode()
                with outer.lock:
                    outer.requests.append(
                        {
                            "method": self.command,
                            "path": self.path,
                            "headers": {k.lower(): v for k, v in self.headers.items()},
                            "body": body,
                        }
                    )
                    if outer.responses:
                        status, delay = outer.responses.pop(0)
                    else:
                        status, delay = 200, 0

                if delay:
                    time.sleep(delay)

                try:
                    self.send_response(status)
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                except (BrokenPipeError, ConnectionResetError):
                    pass

            def log_message(self, _format, *_args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.server.daemon_threads = True
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def plan(self, *responses):
        with self.lock:
            self.responses = list(responses)

    def __enter__(self):
        return self

    def __exit__(self, *_exc):
        self.server.shutdown()
        self.server.server_close()


class Bridge:
    def __init__(self, binary, config_dir, scenario, mock_port=None):
        self.port = free_port()
        self.dir = tempfile.TemporaryDirectory()
        config_text = Path(config_dir, f"{scenario}.yml").read_text()
        config_text = config_text.replace("__BRIDGE_PORT__", str(self.port))
        if mock_port is not None:
            config_text = config_text.replace("__MOCK_PORT__", str(mock_port))
        config_path = Path(self.dir.name, "config.yml")
        config_path.write_text(config_text)
        config_path.chmod(0o600)
        self.log_path = Path(self.dir.name, "bridge.log")
        self.log_file = open(self.log_path, "wb")
        self.proc = subprocess.Popen(
            [binary, "--configs", str(config_path)],
            stdout=self.log_file,
            stderr=subprocess.STDOUT,
        )
        try:
            self.wait_healthy()
        except Exception:
            self.stop()
            raise

    def wait_healthy(self, timeout=5):
        deadline = time.monotonic() + timeout
        last_error = None
        while time.monotonic() < deadline:
            if self.proc.poll() is not None:
                raise AssertionError(
                    f"bridge exited with {self.proc.returncode}: {self.logs()}"
                )
            try:
                status, _, _, _ = self.request("GET", "/health", timeout=0.5)
                if status == 200:
                    return
            except Exception as error:  # noqa: BLE001
                last_error = error
            time.sleep(0.05)
        raise AssertionError(f"bridge never became healthy: {last_error}; {self.logs()}")

    def request(self, method, path, payload=None, headers=None, timeout=10):
        connection = http.client.HTTPConnection(
            "127.0.0.1", self.port, timeout=timeout
        )
        try:
            request_headers = dict(headers or {})
            body = None
            if payload is not None:
                if isinstance(payload, bytes):
                    body = payload
                elif isinstance(payload, str):
                    body = payload.encode()
                else:
                    body = json.dumps(payload).encode()
                request_headers.setdefault("Content-Type", "application/json")
            started = time.monotonic()
            connection.request(method, path, body=body, headers=request_headers)
            response = connection.getresponse()
            data = response.read().decode(errors="replace")
            elapsed = time.monotonic() - started
            return (
                response.status,
                data,
                {k.lower(): v for k, v in response.getheaders()},
                elapsed,
            )
        finally:
            connection.close()

    def post_hook(self, payload, headers=None, timeout=10):
        return self.request("POST", "/hook", payload, headers, timeout)

    def logs(self):
        self.log_file.flush()
        if not self.log_path.exists():
            return ""
        return self.log_path.read_text(errors="replace")

    def alive(self):
        return self.proc.poll() is None

    def stop(self):
        if self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait(timeout=5)
        if not self.log_file.closed:
            self.log_file.close()
        self.dir.cleanup()

    def __enter__(self):
        return self

    def __exit__(self, *_exc):
        self.stop()


def alert_payload(
    status="firing",
    severity="critical",
    alertname="HostDown",
    instance="heimdallr",
    annotations=None,
    fingerprint="fp-1",
):
    if annotations is None:
        annotations = {
            "summary": "Host is down",
            "description": "Node exporter is unreachable",
        }
    alert = {
        "status": status,
        "labels": {
            "alertname": alertname,
            "instance": instance,
            "severity": severity,
            "job": "node",
        },
        "annotations": annotations,
        "startsAt": "2026-12-22T00:00:00Z",
        "endsAt": "0001-01-01T00:00:00Z",
        "generatorURL": "http://prometheus/graph",
        "fingerprint": fingerprint,
    }
    return {
        "receiver": "ntfy",
        "status": status,
        "alerts": [alert],
        "groupLabels": {"alertname": alertname},
        "commonLabels": alert["labels"],
        "commonAnnotations": annotations,
        "externalURL": "http://alertmanager:9093",
    }


class ConfigTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        fixture_path = os.environ["FIXTURE_JSON"]
        cls.fixture = json.loads(Path(fixture_path).read_text())

    def test_alertmanager_ntfy_configuration(self):
        fixture = self.fixture
        ports = fixture["ports"]
        settings = fixture["settings"]

        self.assertTrue(fixture["enable"])
        self.assertEqual(
            settings["http"]["addr"], f"127.0.0.1:{ports['alertmanagerNtfy']}"
        )
        self.assertEqual(
            settings["ntfy"]["baseurl"], f"http://127.0.0.1:{ports['ntfy']}"
        )
        self.assertEqual(settings["ntfy"]["notification"]["topic"], "thor")

        notification = settings["ntfy"]["notification"]
        self.assertEqual(
            notification["priority"].strip(),
            'labels["severity"] == "critical" ? "urgent" : "high"',
        )
        self.assertEqual(
            [tag["tag"] for tag in notification["tags"]],
            ["rotating_light", "warning", "white_check_mark"],
        )
        self.assertEqual(
            [tag["condition"].strip() for tag in notification["tags"]],
            [
                'status == "firing" && labels["severity"] == "critical"',
                'status == "firing" && labels["severity"] == "warning"',
                'status == "resolved"',
            ],
        )
        templates = notification["templates"]
        self.assertEqual(
            templates["title"].strip(),
            '{{ if eq .Status "resolved" }}[Resolved] {{ end }}'
            '{{ index .Labels "alertname" }}'
            '{{ if index .Labels "instance" }} on {{ index .Labels "instance" }}{{ end }}',
        )
        self.assertEqual(
            templates["description"].strip(),
            '{{ with index .Annotations "summary" }}{{ . }}{{ end }}'
            '{{ with index .Annotations "description" }}\n{{ . }}{{ end }}',
        )

        self.assertNotIn("auth", settings["ntfy"])
        self.assertNotIn("auth", settings["http"])
        self.assertNotIn("async", settings["ntfy"])
        self.assertNotIn("timeout", settings["ntfy"])

    def test_service_wiring(self):
        service = self.fixture["service"]
        self.assertTrue(service["exists"])
        self.assertIn("multi-user.target", service["wantedBy"])
        self.assertEqual(service["restart"], "always")
        self.assertTrue(service["dynamicUser"])
        self.assertIn("--configs", service["execStart"])
        self.assertIn("settings.yml", service["execStart"])
        self.assertNotIn("CREDENTIALS_DIRECTORY", service["execStart"])

    def test_alertmanager_routes_to_bridge(self):
        fixture = self.fixture
        ports = fixture["ports"]
        alertmanager = fixture["alertmanager"]
        self.assertTrue(alertmanager["enable"])
        self.assertEqual(alertmanager["port"], ports["alertmanager"])

        configuration = alertmanager["configuration"]
        route = configuration["route"]
        self.assertEqual(route["receiver"], "ntfy")
        self.assertEqual(
            set(route["group_by"]), {"alertname", "instance", "severity"}
        )
        self.assertEqual(route["group_wait"], "30s")
        self.assertEqual(route["group_interval"], "5m")
        self.assertEqual(route["repeat_interval"], "12h")
        critical_routes = [
            child
            for child in route["routes"]
            if child.get("matchers") == ["severity = critical"]
        ]
        self.assertEqual(len(critical_routes), 1)
        self.assertEqual(critical_routes[0]["receiver"], "ntfy")
        self.assertEqual(critical_routes[0]["repeat_interval"], "4h")

        ntfy_receivers = [
            receiver
            for receiver in configuration["receivers"]
            if receiver["name"] == "ntfy"
        ]
        self.assertEqual(len(ntfy_receivers), 1)
        webhook = ntfy_receivers[0]["webhook_configs"][0]
        self.assertEqual(
            webhook["url"],
            f"http://127.0.0.1:{ports['alertmanagerNtfy']}/hook",
        )
        self.assertTrue(webhook["send_resolved"])

        inhibit = configuration["inhibit_rules"][0]
        self.assertEqual(inhibit["source_matchers"], ["severity = critical"])
        self.assertEqual(inhibit["target_matchers"], ["severity = warning"])
        self.assertEqual(set(inhibit["equal"]), {"alertname", "instance"})

    def test_prometheus_targets_local_alertmanager(self):
        fixture = self.fixture
        self.assertTrue(fixture["prometheus"]["enable"])
        targets = [
            target
            for entry in fixture["prometheus"]["alertmanagers"]
            for config in entry["static_configs"]
            for target in config["targets"]
        ]
        self.assertIn(
            f"127.0.0.1:{fixture['ports']['alertmanager']}",
            targets,
        )

    def test_local_ntfy_listener_matches_bridge_baseurl(self):
        fixture = self.fixture
        ntfy = fixture["ntfySh"]
        self.assertTrue(ntfy["enable"])
        self.assertEqual(ntfy["listenHttp"], f":{fixture['ports']['ntfy']}")
        self.assertEqual(
            fixture["settings"]["ntfy"]["baseurl"],
            f"http://127.0.0.1:{fixture['ports']['ntfy']}",
        )

    def test_disabled_module_creates_no_service(self):
        self.assertFalse(self.fixture["disabled"]["enable"])
        self.assertFalse(self.fixture["disabled"]["hasService"])

    def test_incomplete_module_configuration_is_rejected(self):
        self.assertTrue(self.fixture["incompleteRejected"])


class BehaviourTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.binary = os.environ["ALERTMANAGER_NTFY"]
        cls.config_dir = Path(os.environ["CONFIG_DIR"])
        cls.secrets = json.loads(Path(os.environ["SECRETS_JSON"]).read_text())

    def test_firing_critical_notification_mapping(self):
        with MockNtfy() as mock, Bridge(
            self.binary, self.config_dir, "base", mock.port
        ) as bridge:
            status, _, _, _ = bridge.post_hook(alert_payload())
            self.assertEqual(status, 200)
            self.assertTrue(bridge.alive())
            self.assertEqual(len(mock.requests), 1)
            request = mock.requests[0]
            self.assertEqual(request["method"], "POST")
            self.assertEqual(request["path"], "/thor")
            self.assertEqual(request["body"], "Host is down\nNode exporter is unreachable")
            headers = request["headers"]
            self.assertEqual(headers.get("x-title"), "HostDown on heimdallr")
            self.assertEqual(headers.get("x-priority"), "urgent")
            self.assertNotIn("authorization", headers)
            tags = set(headers.get("x-tags", "").split(","))
            self.assertIn("rotating_light", tags)
            self.assertNotIn("warning", tags)
            self.assertNotIn("white_check_mark", tags)
            self.assertIn("alertname = HostDown", tags)
            self.assertIn("instance = heimdallr", tags)
            self.assertIn("severity = critical", tags)
            self.assertIn("job = node", tags)
            logs = bridge.logs()
            self.assertIn("Basic auth is disabled", logs)
            self.assertIn("Successfully forwarded alert to ntfy", logs)

    def test_warning_firing_and_resolved_mapping(self):
        with MockNtfy() as mock, Bridge(
            self.binary, self.config_dir, "base", mock.port
        ) as bridge:
            status, _, _, _ = bridge.post_hook(
                alert_payload(
                    severity="warning",
                    annotations={
                        "summary": "Memory high",
                        "description": "Available memory below 15%",
                    },
                    fingerprint="fp-warning",
                )
            )
            self.assertEqual(status, 200)

            status, _, _, _ = bridge.post_hook(
                alert_payload(
                    status="resolved",
                    severity="warning",
                    annotations={
                        "summary": "Memory high",
                        "description": "Available memory recovered",
                    },
                    fingerprint="fp-resolved",
                )
            )
            self.assertEqual(status, 200)

            status, _, _, _ = bridge.post_hook(
                alert_payload(
                    status="resolved",
                    severity="critical",
                    fingerprint="fp-resolved-critical",
                )
            )
            self.assertEqual(status, 200)

            self.assertEqual(len(mock.requests), 3)
            warning, resolved, resolved_critical = mock.requests

            self.assertEqual(warning["body"], "Memory high\nAvailable memory below 15%")
            self.assertEqual(warning["headers"].get("x-title"), "HostDown on heimdallr")
            self.assertEqual(warning["headers"].get("x-priority"), "high")
            warning_tags = set(warning["headers"].get("x-tags", "").split(","))
            self.assertIn("warning", warning_tags)
            self.assertNotIn("rotating_light", warning_tags)
            self.assertNotIn("white_check_mark", warning_tags)

            self.assertEqual(
                resolved["body"], "Memory high\nAvailable memory recovered"
            )
            self.assertEqual(
                resolved["headers"].get("x-title"),
                "[Resolved] HostDown on heimdallr",
            )
            self.assertEqual(resolved["headers"].get("x-priority"), "high")
            resolved_tags = set(resolved["headers"].get("x-tags", "").split(","))
            self.assertIn("white_check_mark", resolved_tags)
            self.assertNotIn("warning", resolved_tags)
            self.assertNotIn("rotating_light", resolved_tags)

            self.assertEqual(
                resolved_critical["headers"].get("x-title"),
                "[Resolved] HostDown on heimdallr",
            )
            self.assertEqual(resolved_critical["headers"].get("x-priority"), "urgent")
            resolved_critical_tags = set(
                resolved_critical["headers"].get("x-tags", "").split(",")
            )
            self.assertIn("white_check_mark", resolved_critical_tags)
            self.assertNotIn("rotating_light", resolved_critical_tags)

    def test_empty_annotations_fall_back_to_title_as_body(self):
        with MockNtfy() as mock, Bridge(
            self.binary, self.config_dir, "base", mock.port
        ) as bridge:
            status, _, _, _ = bridge.post_hook(
                alert_payload(annotations={}, fingerprint="fp-empty")
            )
            self.assertEqual(status, 200)
            request = mock.requests[0]
            self.assertEqual(request["body"], "HostDown on heimdallr")
            self.assertNotIn("x-title", request["headers"])

    def test_ntfy_basic_authentication_and_secret_redaction(self):
        secrets = self.secrets
        expected = base64.b64encode(
            f"{secrets['ntfyBasicUser']}:{secrets['ntfyBasicPassword']}".encode()
        ).decode()
        with MockNtfy() as mock, Bridge(
            self.binary, self.config_dir, "ntfy-basic-auth", mock.port
        ) as bridge:
            status, _, _, _ = bridge.post_hook(alert_payload())
            self.assertEqual(status, 200)
            request = mock.requests[0]
            self.assertEqual(
                request["headers"].get("authorization"), f"Basic {expected}"
            )
            logs = bridge.logs()
            self.assertNotIn(secrets["ntfyBasicPassword"], logs)
            self.assertNotIn(expected, logs)

    def test_ntfy_token_authentication_and_secret_redaction(self):
        secrets = self.secrets
        with MockNtfy() as mock, Bridge(
            self.binary, self.config_dir, "ntfy-token-auth", mock.port
        ) as bridge:
            status, _, _, _ = bridge.post_hook(alert_payload())
            self.assertEqual(status, 200)
            request = mock.requests[0]
            self.assertEqual(
                request["headers"].get("authorization"),
                f"Bearer {secrets['ntfyToken']}",
            )
            logs = bridge.logs()
            self.assertNotIn(secrets["ntfyToken"], logs)

    def test_http_basic_authentication_on_webhook(self):
        secrets = self.secrets
        expected = base64.b64encode(
            f"{secrets['httpUser']}:{secrets['httpPassword']}".encode()
        ).decode()
        with MockNtfy() as mock, Bridge(
            self.binary, self.config_dir, "http-auth", mock.port
        ) as bridge:
            status, _, _, _ = bridge.post_hook(alert_payload())
            self.assertEqual(status, 401)
            self.assertEqual(mock.requests, [])

            status, _, _, _ = bridge.post_hook(
                alert_payload(),
                headers={"Authorization": "Basic d3Jvbmc6d3Jvbmc="},
            )
            self.assertEqual(status, 401)
            self.assertEqual(mock.requests, [])

            status, _, _, _ = bridge.post_hook(
                alert_payload(),
                headers={"Authorization": f"Basic {expected}"},
            )
            self.assertEqual(status, 200)
            self.assertEqual(len(mock.requests), 1)
            self.assertNotIn("authorization", mock.requests[0]["headers"])
            logs = bridge.logs()
            self.assertNotIn(secrets["httpPassword"], logs)
            self.assertNotIn(expected, logs)

    def test_incomplete_ntfy_auth_sends_unauthenticated(self):
        with MockNtfy() as mock, Bridge(
            self.binary, self.config_dir, "ntfy-incomplete-auth", mock.port
        ) as bridge:
            status, _, _, _ = bridge.post_hook(alert_payload())
            self.assertEqual(status, 200)
            self.assertEqual(len(mock.requests), 1)
            self.assertNotIn("authorization", mock.requests[0]["headers"])
            self.assertNotIn(self.secrets["incompleteUser"], bridge.logs())

    def test_incomplete_http_auth_is_disabled(self):
        with MockNtfy() as mock, Bridge(
            self.binary, self.config_dir, "http-incomplete-auth", mock.port
        ) as bridge:
            self.assertIn("Basic auth is disabled", bridge.logs())
            status, _, _, _ = bridge.post_hook(alert_payload())
            self.assertEqual(status, 200)
            self.assertEqual(len(mock.requests), 1)
            self.assertNotIn(self.secrets["incompleteUser"], bridge.logs())

    def test_non_2xx_response_does_not_break_primary_operation(self):
        mock = MockNtfy()
        mock.plan((500, 0), (200, 0))
        with mock, Bridge(self.binary, self.config_dir, "base", mock.port) as bridge:
            status, _, _, _ = bridge.post_hook(
                alert_payload(fingerprint="fp-fail")
            )
            self.assertEqual(status, 502)
            self.assertTrue(bridge.alive())
            self.assertEqual(bridge.request("GET", "/health")[0], 200)
            logs = bridge.logs()
            self.assertIn("Failed to forward alert to ntfy", logs)
            self.assertIn("http 500", logs)

            status, _, _, _ = bridge.post_hook(
                alert_payload(fingerprint="fp-next")
            )
            self.assertEqual(status, 200)
            self.assertEqual(len(mock.requests), 2)
            self.assertIn("Successfully forwarded alert to ntfy", bridge.logs())

    def test_timeout_returns_error_and_recovers(self):
        mock = MockNtfy()
        mock.plan((200, 4.0), (200, 0))
        with mock, Bridge(self.binary, self.config_dir, "timeout", mock.port) as bridge:
            status, _, _, elapsed = bridge.post_hook(
                alert_payload(fingerprint="fp-slow"), timeout=8
            )
            self.assertEqual(status, 502)
            self.assertGreaterEqual(elapsed, 0.5)
            self.assertLess(elapsed, 3.5)
            self.assertTrue(bridge.alive())
            self.assertEqual(bridge.request("GET", "/health")[0], 200)
            logs = bridge.logs().lower()
            self.assertIn("failed to forward alert to ntfy", logs)
            self.assertTrue(
                "deadline exceeded" in logs or "timeout" in logs, logs
            )

            status, _, _, elapsed = bridge.post_hook(
                alert_payload(fingerprint="fp-fast"), timeout=5
            )
            self.assertEqual(status, 200)
            self.assertLess(elapsed, 2.0)
            self.assertEqual(len(mock.requests), 2)

    def test_transport_error_does_not_break_primary_operation(self):
        closed_port = free_port()
        with Bridge(
            self.binary, self.config_dir, "base", closed_port
        ) as bridge:
            self.assertEqual(bridge.request("GET", "/health")[0], 200)
            status, _, _, _ = bridge.post_hook(alert_payload())
            self.assertEqual(status, 502)
            self.assertTrue(bridge.alive())
            self.assertEqual(bridge.request("GET", "/health")[0], 200)
            logs = bridge.logs().lower()
            self.assertIn("failed to forward alert to ntfy", logs)
            self.assertTrue(
                "connection refused" in logs or "dial tcp" in logs, logs
            )
            empty_status, _, _, _ = bridge.post_hook({"alerts": []})
            self.assertEqual(empty_status, 200)

    def test_async_forwarding_failure_returns_accepted(self):
        mock = MockNtfy()
        mock.plan((500, 0))
        with mock, Bridge(self.binary, self.config_dir, "async", mock.port) as bridge:
            status, _, _, _ = bridge.post_hook(alert_payload())
            self.assertEqual(status, 202)
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline:
                if mock.requests and "Failed to forward alert to ntfy" in bridge.logs():
                    break
                time.sleep(0.05)
            self.assertEqual(len(mock.requests), 1)
            self.assertIn("Failed to forward alert to ntfy", bridge.logs())
            self.assertIn("http 500", bridge.logs())
            self.assertTrue(bridge.alive())
            self.assertEqual(bridge.request("GET", "/health")[0], 200)

    def test_empty_and_malformed_webhooks(self):
        with MockNtfy() as mock, Bridge(
            self.binary, self.config_dir, "base", mock.port
        ) as bridge:
            status, _, _, _ = bridge.post_hook({"alerts": []})
            self.assertEqual(status, 200)
            self.assertEqual(mock.requests, [])

            status, _, _, _ = bridge.post_hook("{not json")
            self.assertEqual(status, 400)
            self.assertEqual(mock.requests, [])
            self.assertTrue(bridge.alive())
            self.assertEqual(bridge.request("GET", "/health")[0], 200)

    def test_missing_or_malformed_config_exits_nonzero(self):
        with tempfile.TemporaryDirectory() as tmp:
            missing = subprocess.run(
                [self.binary, "--configs", Path(tmp, "missing.yml").as_posix()],
                capture_output=True,
                text=True,
                timeout=5,
            )
            self.assertNotEqual(missing.returncode, 0)
            self.assertIn("Failed to load config file", missing.stderr)

            malformed_path = Path(tmp, "malformed.yml")
            malformed_path.write_text("ntfy: [not valid\n")
            malformed = subprocess.run(
                [self.binary, "--configs", str(malformed_path)],
                capture_output=True,
                text=True,
                timeout=5,
            )
            self.assertNotEqual(malformed.returncode, 0)
            self.assertTrue(
                "Failed to load config file" in malformed.stderr
                or "Failed to parse config file" in malformed.stderr,
                malformed.stderr,
            )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("suite", choices=["config", "behaviour"])
    args = parser.parse_args()
    if args.suite == "config":
        suite = unittest.defaultTestLoader.loadTestsFromTestCase(ConfigTests)
    else:
        suite = unittest.defaultTestLoader.loadTestsFromTestCase(BehaviourTests)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    raise SystemExit(0 if result.wasSuccessful() else 1)


if __name__ == "__main__":
    main()
