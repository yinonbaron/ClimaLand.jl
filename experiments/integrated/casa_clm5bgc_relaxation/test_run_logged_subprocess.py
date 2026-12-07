#!/usr/bin/env python3

import json
import os
import signal
import sys
import tempfile
import unittest

from run_logged_subprocess import main


class LoggedSubprocessTest(unittest.TestCase):
    def test_records_exact_exit_and_refuses_reuse(self):
        with tempfile.TemporaryDirectory() as directory:
            log = os.path.join(directory, "exit.jsonl")
            stdout = os.path.join(directory, "stdout.log")
            stderr = os.path.join(directory, "stderr.log")
            self.assertEqual(
                main(
                    [
                        "--wrapper-log",
                        log,
                        "--stdout",
                        stdout,
                        "--stderr",
                        stderr,
                        "--source",
                        __file__,
                        "--",
                        sys.executable,
                        "-c",
                        "raise SystemExit(7)",
                    ]
                ),
                7,
            )
            with open(log, encoding="utf-8") as stream:
                records = [json.loads(line) for line in stream]
            self.assertEqual([record["status"] for record in records], ["started", "ended"])
            self.assertEqual(records[-1]["exit_code"], 7)
            self.assertIsNone(records[-1]["signal_number"])
            self.assertEqual(records[-1]["stdout"], stdout)
            self.assertEqual(records[-1]["stderr"], stderr)
            self.assertRegex(records[-1]["stdout_sha256"], r"^[0-9a-f]{64}$")
            self.assertRegex(records[-1]["stderr_sha256"], r"^[0-9a-f]{64}$")
            self.assertEqual(records[-1]["source"][0]["path"], os.path.abspath(__file__))
            self.assertEqual(records[0]["child_pid"], records[1]["child_pid"])
            self.assertGreater(records[0]["wrapper_pid"], 0)
            self.assertGreater(records[0]["memory"]["wrapper_rss_kib"], 0)
            self.assertIsInstance(
                records[0]["memory"]["cgroup_memory_events"], dict
            )
            with self.assertRaisesRegex(ValueError, "reuse"):
                main(
                    [
                        "--wrapper-log",
                        log,
                        "--stdout",
                        os.path.join(directory, "new-stdout.log"),
                        "--stderr",
                        os.path.join(directory, "new-stderr.log"),
                        "--",
                        sys.executable,
                        "-c",
                        "pass",
                    ]
                )

    def test_records_signal_mapping(self):
        with tempfile.TemporaryDirectory() as directory:
            log = os.path.join(directory, "signal.jsonl")
            stdout = os.path.join(directory, "stdout.log")
            stderr = os.path.join(directory, "stderr.log")
            code = "import os,signal; os.kill(os.getpid(), signal.SIGTERM)"
            self.assertEqual(
                main(
                    [
                        "--wrapper-log",
                        log,
                        "--stdout",
                        stdout,
                        "--stderr",
                        stderr,
                        "--",
                        sys.executable,
                        "-c",
                        code,
                    ]
                ),
                128 + signal.SIGTERM,
            )
            with open(log, encoding="utf-8") as stream:
                record = json.loads(stream.readlines()[-1])
            self.assertIsNone(record["exit_code"])
            self.assertEqual(record["signal_number"], signal.SIGTERM)
            self.assertEqual(record["signal_name"], "SIGTERM")


if __name__ == "__main__":
    unittest.main()
