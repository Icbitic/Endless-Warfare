#!/usr/bin/env python3
"""Real process-death and competing-writer tests against the shipped backend."""
import argparse
import json
from pathlib import Path
import re
import shutil
import sqlite3
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def run_suite(godot, logs):
    logs = Path(logs)
    logs.mkdir(parents=True, exist_ok=True)
    command = [str(godot), "--headless", "--path", str(ROOT), "--script",
               "res://tests/persistence_fault_peer.gd", "--"]

    def finish(process, output, allow_conflict=False):
        process.wait(timeout=20)
        output.close()
        text = Path(output.name).read_text()
        if process.returncode or "SCRIPT ERROR:" in text:
            raise RuntimeError(text)
        errors = [line for line in text.splitlines() if line.startswith("ERROR:")]
        if errors and not (allow_conflict and all("SQL error:" in line and
                ("locked" in line or "busy" in line) for line in errors)):
            raise RuntimeError(text)
        result = re.findall(r"PERSISTENCE_PEER: (.*)", text)
        if len(result) != 1:
            raise RuntimeError(text)
        return json.loads(result[0])

    def start(name, *arguments):
        output = (logs / f"{name}.log").open("w")
        process = subprocess.Popen(command + [str(arg) for arg in arguments],
                                   stdout=output, stderr=subprocess.STDOUT)
        return process, output

    def run(name, *arguments):
        return finish(*start(name, *arguments))

    def wait_marker(marker, process):
        deadline = time.monotonic() + 15
        while not marker.exists():
            if process.poll() is not None or time.monotonic() > deadline:
                raise RuntimeError(f"Process failed to reach {marker}")
            time.sleep(0.02)

    with tempfile.TemporaryDirectory(prefix="endless-save-faults-") as temporary:
        root = Path(temporary)
        seed = root / "seed"
        assert run("seed", "seed", seed)["error"] == 0
        for stage in ("after_chunks", "before_commit", "after_commit", "before_backup"):
            directory = root / stage
            shutil.copytree(seed, directory)
            marker = root / f"{stage}.ready"
            process, output = start(stage, "interrupt", directory, 42, stage, marker)
            try:
                wait_marker(marker, process)
                expected = 42 if stage in ("after_commit", "before_backup") else 1
                live = run(f"{stage}-reader", "read", directory)
                assert live["tick"] == expected and not live["recovered"], live
                process.kill()  # SIGKILL: no destructors, rollback or orderly shutdown.
                process.wait(timeout=10)
                recovered = run(f"{stage}-restart", "read", directory)
                assert recovered["error"] == 0 and recovered["tick"] == expected, recovered
                assert recovered["edited_cell"] == (0 if expected == 42 else 1), recovered
                assert run(f"{stage}-next-write", "write", directory, 43)["error"] == 0
                assert run(f"{stage}-next-read", "read", directory)["tick"] == 43
                with sqlite3.connect(directory / "world.ewdb") as db:
                    assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
                print(f"PERSISTENCE_FAULT: PASS {stage}", flush=True)
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait(timeout=10)
                output.close()

        directory = root / "contenders"
        shutil.copytree(seed, directory)
        go = root / "go"
        peers = []
        try:
            for index in range(2):
                marker = root / f"contender-{index}.ready"
                process, output = start(f"contender-{index}", "contender", directory,
                                        100 + index, marker, go)
                peers.append((process, output, marker))
            for process, _, marker in peers:
                wait_marker(marker, process)
            assert peers[0][2].read_text() == peers[1][2].read_text(), "different starting tokens"
            go.write_text("go")
            results = [finish(process, output, True) for process, output, _ in peers]
            assert sum(result["error"] == 0 for result in results) == 1, results
            assert all(result["error"] == 0 or result["expected_conflict"] for result in results), results
            winner = next(100 + index for index, result in enumerate(results) if result["error"] == 0)
            assert run("contender-read", "read", directory)["tick"] == winner
            print("PERSISTENCE_FAULT: PASS competing processes accept exactly one writer", flush=True)
        finally:
            for process, output, _ in peers:
                if process.poll() is None:
                    process.kill()
                    process.wait(timeout=10)
                output.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", required=True)
    parser.add_argument("--logs", default=None)
    args = parser.parse_args()
    destination = args.logs or tempfile.mkdtemp(prefix="endless-persistence-fault-logs-")
    print(f"Logs: {destination}", flush=True)
    run_suite(args.godot, destination)
