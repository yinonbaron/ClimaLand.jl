#!/usr/bin/env python3
"""Run one command with durable start/exit or signal evidence."""

import argparse
import hashlib
import json
import os
import signal
import subprocess
import sys
import time


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def append(path, record):
    with open(path, "a", encoding="utf-8") as stream:
        json.dump(record, stream, sort_keys=True)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())


def read_first_line(path):
    try:
        with open(path, encoding="utf-8") as stream:
            return stream.readline().strip()
    except OSError:
        return None


def memory_snapshot():
    status = ""
    try:
        with open("/proc/self/status", encoding="utf-8") as stream:
            status = stream.read()
    except OSError:
        pass
    values = {}
    for line in status.splitlines():
        if line.startswith(("VmRSS:", "VmHWM:")):
            name, value, _units = line.split()
            values[name.rstrip(":")] = int(value)
    cgroup_line = read_first_line("/proc/self/cgroup")
    relative = cgroup_line.split(":", 2)[-1] if cgroup_line else None
    root = (
        os.path.normpath(os.path.join("/sys/fs/cgroup", relative.lstrip("/")))
        if relative is not None
        else None
    )
    events = {}
    events_path = os.path.join(root, "memory.events") if root else None
    if events_path and os.path.isfile(events_path):
        with open(events_path, encoding="utf-8") as stream:
            for line in stream:
                name, value = line.split()
                events[name] = int(value)
    return {
        "wrapper_rss_kib": values.get("VmRSS"),
        "wrapper_peak_rss_kib": values.get("VmHWM"),
        "process_memory_units": "KiB",
        "cgroup_path": root,
        "cgroup_memory_current_bytes": read_first_line(
            os.path.join(root, "memory.current")
        )
        if root
        else None,
        "cgroup_memory_max_bytes": read_first_line(
            os.path.join(root, "memory.max")
        )
        if root
        else None,
        "cgroup_memory_units": "bytes",
        "cgroup_memory_events": events,
    }


def main(arguments=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--wrapper-log", required=True)
    parser.add_argument("--stdout", required=True)
    parser.add_argument("--stderr", required=True)
    parser.add_argument("--source", action="append", default=[])
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args(arguments)
    if args.command[:1] == ["--"]:
        args.command = args.command[1:]
    if not args.command:
        raise ValueError("logged subprocess command is empty")
    log = os.path.abspath(args.wrapper_log)
    stdout_path = os.path.abspath(args.stdout)
    stderr_path = os.path.abspath(args.stderr)
    evidence_paths = (log, stdout_path, stderr_path)
    if len(set(evidence_paths)) != len(evidence_paths):
        raise ValueError("logged subprocess evidence paths must be distinct")
    if any(os.path.exists(path) for path in evidence_paths):
        raise ValueError("refusing to reuse logged subprocess evidence")
    source = []
    for path in args.source:
        path = os.path.abspath(path)
        source.append({"path": path, "sha256": sha256(path)})
    common = {
        "schema": "climaland-logged-subprocess-v1",
        "command": args.command,
        "wrapper_path": os.path.abspath(__file__),
        "wrapper_sha256": sha256(__file__),
        "source": source,
        "stdout": stdout_path,
        "stderr": stderr_path,
    }
    stdout = open(stdout_path, "xb", buffering=0)
    stderr = open(stderr_path, "xb", buffering=0)
    process = subprocess.Popen(args.command, stdout=stdout, stderr=stderr)
    append(
        log,
        {
            **common,
            "sequence": 1,
            "status": "started",
            "unix_time_seconds": time.time(),
            "wrapper_pid": os.getpid(),
            "child_pid": process.pid,
            "memory": memory_snapshot(),
        },
    )
    try:
        returncode = process.wait()
    finally:
        os.fsync(stdout.fileno())
        os.fsync(stderr.fileno())
        stdout.close()
        stderr.close()
    signal_number = -returncode if returncode < 0 else None
    append(
        log,
        {
            **common,
            "sequence": 2,
            "status": "ended",
            "unix_time_seconds": time.time(),
            "child_pid": process.pid,
            "wrapper_pid": os.getpid(),
            "memory": memory_snapshot(),
            "stdout_sha256": sha256(stdout_path),
            "stderr_sha256": sha256(stderr_path),
            "returncode": returncode,
            "exit_code": returncode if returncode >= 0 else None,
            "signal_number": signal_number,
            "signal_name": signal.Signals(signal_number).name
            if signal_number is not None
            else None,
        },
    )
    return returncode if returncode >= 0 else 128 + signal_number


if __name__ == "__main__":
    sys.exit(main())
