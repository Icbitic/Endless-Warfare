#!/usr/bin/env python3
"""Run Godot architecture, modding, and real multi-process ENet checks."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
ERROR = re.compile(r"SCRIPT ERROR:|^ERROR:", re.M)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", default=os.environ.get("GODOT_BIN", "godot"))
    parser.add_argument("--visual", action="store_true")
    parser.add_argument("--export", action="store_true", help="Verify raw mod files against an exported PCK")
    args = parser.parse_args()
    base = [args.godot, "--path", str(ROOT)]
    logs = Path(tempfile.mkdtemp(prefix="endless-validation-"))
    print(f"Logs: {logs}", flush=True)

    def run(name, options, graphical=False, timeout=90, packed=False):
        log = logs / f"{name}.log"
        with log.open("w") as output:
            command = ([args.godot] if packed else base) + ([] if graphical else ["--headless"]) + options
            result = subprocess.run(command, cwd=logs if packed else ROOT,
                                    stdout=output, stderr=subprocess.STDOUT, timeout=timeout)
        text = log.read_text()
        if result.returncode or ERROR.search(text):
            raise RuntimeError(f"{name} failed:\n{text[-12000:]}")
        print(f"PASS {name}", flush=True)
        for line in text.splitlines():
            if line.startswith("SHADOW_") or line.startswith(("BENCHMARK:", "BEACH_ART_RESULT:", "BEACHES_RESULT:", "BEACHES_ATLAS:", "BEACH_RENDER_RESULT:", "BEACH_PIXELS:", "CORE_RESULT:", "GENERATION_RESULT:", "GENERATION_SAMPLE:", "SMOKE_RESULT:", "CAMERA_RESULT:", "CAMERA_RENDER_RESULT:", "DESKTOP_RESULT:", "RENDERER_RESULT:", "TERRAIN_RENDER_RESULT:", "TERRAIN_PIXELS:", "ENVIRONMENT_RESULT:", "FOLIAGE_RESULT:", "FOLIAGE_ART ", "OBJECT_COVERAGE ", "OBJECT_SHADOW_RESULT:", "CLOUD_", "SERVICES_RESULT:", "MODS_RESULT:", "PACKED_MODS_RESULT:", "NETWORK_MODS_RESULT", "STREAM_BENCHMARK", "STREAM_STRESS")):
                print(line, flush=True)

    run("import", ["--import"])
    run("resources", ["--script", "tests/check_resources.gd"])
    run("shadow-assets", ["--script", "tools/remove_baked_shadows.gd", "--", "--check"])
    run("beach-art", ["--script", "tools/build_beach_art.gd", "--", "--check"])
    run("core", ["--script", "tests/core_test.gd"])
    run("generation", ["--script", "tests/generation_test.gd"])
    run("beaches", ["--script", "tests/beaches_test.gd"])
    run("camera", ["--script", "tests/camera_test.gd"])
    run("desktop-controls", ["--script", "tests/desktop_controls_test.gd"])
    run("services", ["--script", "tests/services_test.gd"])
    run("mods", ["--script", "tests/mods_test.gd"])
    run("renderer", ["--script", "tests/renderer_test.gd"])
    run("smoke", ["--script", "tests/smoke_test.gd"])
    if args.visual:
        run("camera-window", ["--resolution", "1280x800", "--script", "tests/camera_test.gd"], True)
        run("camera-pixels", ["--resolution", "1280x800", "--script", "tests/camera_render_test.gd"], True)
        run("terrain-pixels", ["--resolution", "1040x1040", "--script", "tests/terrain_render_test.gd", "--", str(logs / "terrain-pixels")], True)
        run("beach-pixels", ["--resolution", "1048x1048", "--script", "tests/beach_render_test.gd", "--", str(logs / "beach-pixels")], True)
        run("environment-animation", ["--resolution", "600x600", "--script", "tests/environment_animation_test.gd", "--", str(logs / "animation-pixels")], True)
        run("foliage-lighting", ["--resolution", "600x600", "--script", "tests/foliage_lighting_test.gd", "--", str(logs / "foliage-pixels")], True)
        run("object-shadows", ["--resolution", "600x600", "--script", "tests/object_shadow_test.gd", "--", str(logs / "object-shadows")], True)
        run("clouds", ["--resolution", "600x600", "--script", "tests/cloud_render_test.gd", "--", str(logs / "cloud-pixels")], True)
        run("visual", ["--resolution", "1280x800", "--script", "tests/smoke_test.gd", "--", "--visual"], True)
        run("streaming-stress", ["--resolution", "1280x800", "--disable-vsync", "--script", "tests/streaming_stress.gd"], True)

    if args.export:
        fixture_name = f"export-test-{os.getpid()}"
        fixture = ROOT / "mods" / fixture_name
        if fixture.exists():
            raise RuntimeError(f"Unexpected existing export fixture: {fixture}")
        fixture.mkdir()
        try:
            for mod_id in ("orchard", "beacon"):
                shutil.copytree(ROOT / "examples" / "mods" / mod_id, fixture / mod_id)
                info = fixture / mod_id / "info.json"
                manifest = json.loads(info.read_text())
                manifest["enabled"] = True
                info.write_text(json.dumps(manifest, indent=2) + "\n")
            pack = logs / "modding.pck"
            run("export", ["--export-pack", "Linux", str(pack)])
            run("packed-mods", ["--main-pack", str(pack), "--script", str(ROOT / "tests" / "packed_mods_check.gd"), "--", f"res://mods/{fixture_name}"], packed=True)
            if args.visual:
                run("packed-beaches", ["--main-pack", str(pack), "--resolution", "1048x1048", "--script", str(ROOT / "tests" / "beach_render_test.gd"), "--", str(logs / "packed-beaches")], graphical=True, packed=True)
                run("packed-foliage", ["--main-pack", str(pack), "--resolution", "600x600", "--script", str(ROOT / "tests" / "foliage_lighting_test.gd"), "--", str(logs / "packed-foliage")], graphical=True, packed=True)
                run("packed-object-shadows", ["--main-pack", str(pack), "--resolution", "600x600", "--script", str(ROOT / "tests" / "object_shadow_test.gd"), "--", str(logs / "packed-object-shadows")], graphical=True, packed=True)
                run("packed-clouds", ["--main-pack", str(pack), "--resolution", "600x600", "--script", str(ROOT / "tests" / "cloud_render_test.gd"), "--", str(logs / "packed-cloud-pixels")], graphical=True, packed=True)
        finally:
            shutil.rmtree(fixture)

    for suite, script, modes, marker in [
            ("network", "tests/network_peer.gd", ["client", "late"], "NETWORK_RESULT"),
            ("network-mods", "tests/network_mod_peer.gd", ["client", "late", "mismatch"], "NETWORK_MODS_RESULT")]:
        # Reserve an ephemeral UDP port just long enough to select an unused one.
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.bind(("127.0.0.1", 0))
            port = str(sock.getsockname()[1])
        host_log = logs / f"{suite}-host.log"
        with host_log.open("w") as output:
            host = subprocess.Popen(base + ["--headless", "--script", script, "--", "host", port], stdout=output, stderr=subprocess.STDOUT)
            try:
                deadline = time.monotonic() + 20
                while "HOST_READY" not in host_log.read_text():
                    if host.poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError("Host failed to start:\n" + host_log.read_text())
                    time.sleep(0.05)
                for mode in modes:
                    run(f"{suite}-{mode}", ["--script", script, "--", mode, port], timeout=20)
                host.wait(timeout=15)
                text = host_log.read_text()
                if host.returncode or ERROR.search(text) or f"{marker} host: PASS" not in text:
                    raise RuntimeError("Host verification failed:\n" + text)
                print(f"PASS {suite}-host", flush=True)
            finally:
                if host.poll() is None:
                    host.terminate()
                    host.wait(timeout=5)
    print("All checks passed.", flush=True)


if __name__ == "__main__":
    main()
