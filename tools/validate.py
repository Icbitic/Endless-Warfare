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
import sys
import tempfile
import time
import stat
import zipfile
from test_persistence_faults import run_suite as persistence_faults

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

    def run(name, options, graphical=False, timeout=90, packed=False, executable=None):
        log = logs / f"{name}.log"
        with log.open("w") as output:
            command = ([str(executable or args.godot)] if packed else base) + ([] if graphical else ["--headless"]) + options
            result = subprocess.run(command, cwd=logs if packed else ROOT,
                                    stdout=output, stderr=subprocess.STDOUT, timeout=timeout)
        text = log.read_text()
        if result.returncode or ERROR.search(text):
            raise RuntimeError(f"{name} failed:\n{text[-12000:]}")
        print(f"PASS {name}", flush=True)
        for line in text.splitlines():
            if line.startswith(("SHADOW_", "INFINITE_", "OCEAN_RENDER_", "OCEAN_WATER_", "NETWORK_INFINITE_", "VEGETATION_", "SOIL_", "SHRUB_ZOOM_", "BATHYMETRY_")) or line.startswith(("PERSISTENCE_RESULT:", "PERSISTENCE_BENCHMARK:", "BENCHMARK:", "BEACH_ART_RESULT:", "BEACHES_RESULT:", "BEACHES_ATLAS:", "BEACH_RENDER_RESULT:", "BEACH_PIXELS:", "MUD_RENDER_RESULT:", "CORE_RESULT:", "GENERATION_RESULT:", "OCEAN_RESULT:", "OCEAN_SAMPLE:", "TERRAIN_STREAM_RESULT:", "GENERATION_SAMPLE:", "SMOKE_RESULT:", "CAMERA_RESULT:", "CAMERA_RENDER_RESULT:", "DESKTOP_RESULT:", "RENDERER_RESULT:", "TERRAIN_RENDER_RESULT:", "TERRAIN_PIXELS:", "ENVIRONMENT_RESULT:", "FOLIAGE_RESULT:", "FOLIAGE_ART ", "OBJECT_COVERAGE ", "OBJECT_SHADOW_RESULT:", "DEAD_TREE_SHADOW_RESULT:", "DEAD_TREE_CONTACT ", "CLOUD_", "SERVICES_RESULT:", "MODS_RESULT:", "PACKED_MODS_RESULT:", "NETWORK_MODS_RESULT", "STREAM_BENCHMARK", "STREAM_STRESS")):
                print(line, flush=True)

    run("import", ["--import"])
    run("resources", ["--script", "tests/check_resources.gd"])
    run("shadow-assets", ["--script", "tools/remove_baked_shadows.gd", "--", "--check"])
    run("beach-art", ["--script", "tools/build_beach_art.gd", "--", "--check"])
    run("core", ["--script", "tests/core_test.gd"])
    run("persistence", ["--script", "tests/persistence_test.gd"])
    persistence_faults(args.godot, logs / "persistence-faults")
    run("persistence-benchmark", ["--script", "tests/persistence_benchmark.gd"])
    run("generation", ["--script", "tests/generation_test.gd"])
    run("soil", ["--script", "tests/soil_test.gd"])
    run("vegetation", ["--script", "tests/vegetation_test.gd"])
    run("ocean-generation", ["--script", "tests/ocean_generation_test.gd"], timeout=180)
    run("terrain-stream", ["--script", "tests/terrain_stream_test.gd"], timeout=180)
    run("bathymetry", ["--script", "tests/bathymetry_test.gd"])
    run("infinite-ocean", ["--script", "tests/infinite_ocean_test.gd"], timeout=240)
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
        run("mud-pixels", ["--resolution", "600x600", "--script", "tests/mud_render_test.gd", "--", str(logs / "mud-pixels")], True)
        run("environment-animation", ["--resolution", "600x600", "--script", "tests/environment_animation_test.gd", "--", str(logs / "animation-pixels")], True)
        run("foliage-lighting", ["--resolution", "600x600", "--script", "tests/foliage_lighting_test.gd", "--", str(logs / "foliage-pixels")], True)
        run("object-shadows", ["--resolution", "600x600", "--script", "tests/object_shadow_test.gd", "--", str(logs / "object-shadows")], True)
        run("dead-tree-shadows", ["--resolution", "600x600", "--script", "tests/dead_tree_shadow_test.gd", "--", str(logs / "dead-tree-shadows")], True)
        run("shrub-zoom", ["--resolution", "600x600", "--script", "tests/shrub_zoom_test.gd", "--", str(logs / "shrub-zoom")], True)
        run("cloud-scale", ["--resolution", "768x576", "--script", "tests/cloud_scale_test.gd", "--", str(logs / "cloud-scale")], True)
        run("clouds", ["--resolution", "600x600", "--script", "tests/cloud_render_test.gd", "--", str(logs / "cloud-pixels")], True)
        run("visual", ["--resolution", "1280x800", "--script", "tests/smoke_test.gd", "--", "--visual"], True)
        run("streaming-stress", ["--resolution", "1280x800", "--disable-vsync", "--script", "tests/streaming_stress.gd"], True)
        run("ocean-travel", ["--resolution", "1024x768", "--script", "tests/ocean_render_test.gd"], True, timeout=240)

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
            # Native extensions must be exported for the platform running the
            # packed tests; a Linux PCK is not executable on macOS anymore.
            preset = "macOS" if sys.platform == "darwin" else "Windows Desktop" if sys.platform == "win32" else "Linux"
            run("export", ["--export-pack", preset, str(pack)])
            # A PCK cannot contain loadable native libraries. Stage the pinned
            # platform libraries alongside it; the release app is tested below.
            native = logs / "addons" / "godot-sqlite" / "bin"
            native.mkdir(parents=True)
            platform = "macos" if sys.platform == "darwin" else "windows" if sys.platform == "win32" else "linux"
            for source in (ROOT / "addons" / "godot-sqlite" / "bin").glob(f"libgdsqlite.{platform}.*"):
                if source.is_dir():
                    shutil.copytree(source, native / source.name)
                else:
                    shutil.copy2(source, native / source.name)
            run("packed-persistence", ["--main-pack", str(pack), "--script", str(ROOT / "tests" / "persistence_test.gd")], packed=True)
            run("packed-ocean", ["--main-pack", str(pack), "--script", str(ROOT / "tests" / "packed_ocean_check.gd")], packed=True)
            run("packed-mods", ["--main-pack", str(pack), "--script", str(ROOT / "tests" / "packed_mods_check.gd"), "--", f"res://mods/{fixture_name}"], packed=True)
            if sys.platform == "darwin":
                # Release templates ignore --script. Export the identical game
                # code with a test-only entry scene and isolated user data.
                stage = logs / "release-project"
                shutil.copytree(ROOT, stage, ignore=shutil.ignore_patterns(
                    ".git", ".godot", "builds", "tests", "__pycache__"))
                (stage / "tests").mkdir()
                for name in ("persistence_suite.gd", "persistence_entry.tscn"):
                    shutil.copy2(ROOT / "tests" / name, stage / "tests" / name)
                config = stage / "project.godot"
                config.write_text(config.read_text().replace('run/main_scene="res://Main.tscn"',
                    'run/main_scene="res://tests/persistence_entry.tscn"').replace(
                    'config/custom_user_dir_name=".endlesswarfare"',
                    f'config/custom_user_dir_name=".endlesswarfare-verification-{os.getpid()}"'))
                presets = stage / "export_presets.cfg"
                presets.write_text(presets.read_text().replace("tests/*,", ""))
                bundle_zip = logs / "EndlessWarfare.zip"
                run("macos-release-export", ["--path", str(stage), "--export-release", "macOS", str(bundle_zip)], packed=True, timeout=180)
                with zipfile.ZipFile(bundle_zip) as archive:
                    archive.extractall(logs / "release")
                    for entry in archive.infolist():
                        path = logs / "release" / entry.filename
                        if path.is_file() and (entry.external_attr >> 16) & stat.S_IXUSR:
                            path.chmod(path.stat().st_mode | stat.S_IXUSR)
                binaries = list((logs / "release").glob("*.app/Contents/MacOS/*"))
                if len(binaries) != 1:
                    raise RuntimeError("Unexpected macOS release executable layout")
                report = logs / "release-persistence.json"
                run("macos-release-persistence", ["--", "--persistence-report", str(report)], packed=True, executable=binaries[0])
                if not report.is_file():
                    raise RuntimeError("Release test entry did not execute")
                status = json.loads(report.read_text())
                if status["failures"] or status["debug_build"] or f".endlesswarfare-verification-{os.getpid()}" not in status["user_directory"]:
                    raise RuntimeError(f"Invalid release verification result: {status}")
            if args.visual:
                run("packed-beaches", ["--main-pack", str(pack), "--resolution", "1048x1048", "--script", str(ROOT / "tests" / "beach_render_test.gd"), "--", str(logs / "packed-beaches")], graphical=True, packed=True)
                run("packed-mud", ["--main-pack", str(pack), "--resolution", "600x600", "--script", str(ROOT / "tests" / "mud_render_test.gd"), "--", str(logs / "packed-mud")], graphical=True, packed=True)
                run("packed-foliage", ["--main-pack", str(pack), "--resolution", "600x600", "--script", str(ROOT / "tests" / "foliage_lighting_test.gd"), "--", str(logs / "packed-foliage")], graphical=True, packed=True)
                run("packed-object-shadows", ["--main-pack", str(pack), "--resolution", "600x600", "--script", str(ROOT / "tests" / "object_shadow_test.gd"), "--", str(logs / "packed-object-shadows")], graphical=True, packed=True)
                run("packed-dead-tree-shadows", ["--main-pack", str(pack), "--resolution", "600x600", "--script", str(ROOT / "tests" / "dead_tree_shadow_test.gd"), "--", str(logs / "packed-dead-tree-shadows")], graphical=True, packed=True)
                run("packed-shrub-zoom", ["--main-pack", str(pack), "--resolution", "600x600", "--script", str(ROOT / "tests" / "shrub_zoom_test.gd"), "--", str(logs / "packed-shrub-zoom")], graphical=True, packed=True)
                run("packed-cloud-scale", ["--main-pack", str(pack), "--resolution", "768x576", "--script", str(ROOT / "tests" / "cloud_scale_test.gd"), "--", str(logs / "packed-cloud-scale")], graphical=True, packed=True)
                run("packed-clouds", ["--main-pack", str(pack), "--resolution", "600x600", "--script", str(ROOT / "tests" / "cloud_render_test.gd"), "--", str(logs / "packed-cloud-pixels")], graphical=True, packed=True)
        finally:
            shutil.rmtree(fixture)

    for suite, script, modes, marker in [
            ("network", "tests/network_peer.gd", ["client", "late"], "NETWORK_RESULT"),
            ("network-ocean", "tests/network_ocean_peer.gd", ["client", "late"], "NETWORK_OCEAN_RESULT"),
            ("network-stream", "tests/network_stream_peer.gd", ["client", "late"], "NETWORK_STREAM_RESULT"),
            ("network-infinite", "tests/network_infinite_peer.gd", ["client", "rejoin", "late"], "NETWORK_INFINITE_RESULT"),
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
                    run(f"{suite}-{mode}", ["--script", script, "--", mode, port], timeout=60 if suite == "network-infinite" else 40 if suite == "network-stream" else 20)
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
