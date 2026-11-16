#!/usr/bin/env python3
"""Publish local QA data through standard Android run-as; never builds an APK."""
from __future__ import annotations

import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import shlex
import subprocess

MAX_WORLD = 32 * 1024 * 1024
MAX_MANIFEST = 8 * 1024
CASE_ID = re.compile(r"[a-z0-9][a-z0-9_-]{0,47}\Z")
MODEL_ID = re.compile(r"model\.[a-z][a-z0-9_-]{0,47}\Z")
PACKAGE = re.compile(r"[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)+\Z")
QA_PACKAGE = "com.example.vrlizate_ceiba_probe"


def exact_keys(value, keys):
    if not isinstance(value, dict) or set(value) != set(keys):
        raise ValueError("Unexpected graphics case fields")
    return value


def vector(value, color=False):
    if not isinstance(value, list) or len(value) != 3:
        raise ValueError("Expected three vector components")
    for v in value:
        if (type(v) not in (int, float) or not math.isfinite(v)
                or (not 0 <= v <= 1 if color else abs(v) > 1024)):
            raise ValueError("Vector outside QA bounds")
    return value


def validate_config(value):
    cfg = exact_keys(value, {"modelId", "camera", "light"})
    if not isinstance(cfg["modelId"], str) or not MODEL_ID.fullmatch(cfg["modelId"]):
        raise ValueError("Invalid model ID")
    cam = exact_keys(cfg["camera"], {"eye", "secondEye", "target", "modelPosition"})
    for v in cam.values():
        vector(v)
    for name in ("eye", "secondEye"):
        delta = [a - b for a, b in zip(cam[name], cam["target"])]
        pitch = math.atan2(abs(delta[1]), math.hypot(delta[0], delta[2]))
        if sum(v * v for v in delta) < 1e-8 or pitch > 1.45:
            raise ValueError("Camera direction exceeds the fixed QA rig pitch")
    light = exact_keys(cfg["light"], {"color", "direction", "intensity"})
    vector(light["color"], color=True)
    vector(light["direction"])
    intensity = light["intensity"]
    if (sum(v * v for v in light["direction"]) < 1e-8
            or type(intensity) not in (int, float) or not math.isfinite(intensity)
            or not 0 <= intensity <= 8):
        raise ValueError("Invalid QA light")
    return cfg


def bounded_file(path, maximum=MAX_WORLD):
    path = Path(path)
    if not path.is_file() or path.stat().st_size > maximum:
        raise ValueError("Missing or oversized local file")
    with path.open("rb") as f:
        data = f.read(maximum + 1)
    if not data or len(data) > maximum:
        raise ValueError("Empty or growing local file")
    return data


def build_case(case_id, config, before, after, before_model, after_model):
    if not isinstance(case_id, str) or not CASE_ID.fullmatch(case_id):
        raise ValueError("Invalid immutable generation ID")
    cfg = validate_config(config)
    payloads = {}
    manifest = {"formatVersion": 1, "caseId": case_id,
                "modelId": cfg["modelId"], "camera": cfg["camera"], "light": cfg["light"]}
    for stage, world, model in [("before", before, before_model), ("after", after, after_model)]:
        data = bounded_file(world)
        # Identification only: the device SDK performs full admission before GPU.
        if not data.startswith(b"VRLW0001"):
            raise ValueError("Expected a raw .vrlw file")
        name = stage + ".vrlw"
        payloads[name] = data
        manifest[stage] = {"file": name, "bytes": len(data),
                           "sha256": hashlib.sha256(data).hexdigest(),
                           "modelSha256": hashlib.sha256(bounded_file(model)).hexdigest()}
    encoded = json.dumps(manifest, allow_nan=False, separators=(",", ":")).encode()
    if len(encoded) > MAX_MANIFEST:
        raise ValueError("Manifest exceeds 8 KiB")
    return manifest, payloads, encoded


class AndroidPublisher:
    def __init__(self, serial, package=QA_PACKAGE, adb="adb", runner=subprocess.run):
        if not serial or not re.fullmatch(r"[A-Za-z0-9_.:-]{1,128}", serial):
            raise ValueError("Expected an explicit ADB serial")
        if not PACKAGE.fullmatch(package):
            raise ValueError("Invalid Android package")
        self.serial, self.package, self.adb, self.runner = serial, package, str(adb), runner

    def _run_as(self, script, data=None):
        remote = shlex.join(["run-as", self.package, "sh", "-c", script])
        result = self.runner([self.adb, "-s", self.serial, "exec-in", remote],
                             input=data, capture_output=True, timeout=120, check=False)
        if result.returncode:
            error = result.stderr[:1024].decode(errors="replace")
            raise RuntimeError("QA transfer failed: " + error)
        return result

    def publish(self, manifest, payloads, encoded):
        case_id = manifest["caseId"]
        if (not isinstance(case_id, str) or not CASE_ID.fullmatch(case_id)
                or not 0 < len(encoded) <= MAX_MANIFEST
                or json.loads(encoded) != manifest
                or set(payloads) != {"before.vrlw", "after.vrlw"}):
            raise ValueError("Invalid publication")
        # Complete local integrity checks before any remote mutation.
        for name, data in payloads.items():
            entry = manifest[name.split(".")[0]]
            if (entry["file"] != name or not 0 < len(data) <= MAX_WORLD
                    or len(data) != entry["bytes"]
                    or hashlib.sha256(data).hexdigest() != entry["sha256"]):
                raise ValueError("Publication bytes changed after manifest creation")
        # Create, never reuse, a generation. Failed attempts leave active.json intact.
        directory = "files/qa_models/" + case_id
        self._run_as("id")
        self._run_as("umask 077; mkdir -p files/qa_models; mkdir " + shlex.quote(directory))
        for name in ("before.vrlw", "after.vrlw"):
            data = payloads[name]
            path = directory + "/" + name
            self._run_as("umask 077; cat > " + shlex.quote(path + ".part"), data)
            self._run_as("mv " + shlex.quote(path + ".part") + " " + shlex.quote(path))
        temporary = "files/qa_models/active." + case_id + ".json.part"
        self._run_as("umask 077; cat > " + shlex.quote(temporary), encoded)
        self._run_as("mv " + shlex.quote(temporary) + " files/qa_models/active.json")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial", required=True)
    parser.add_argument("--adb", default="adb")
    parser.add_argument("--package", default=QA_PACKAGE)
    parser.add_argument("--case-id", required=True)
    parser.add_argument("--config", type=Path, default=Path(__file__).with_name("case_config.example.json"))
    for name in ("before", "after", "before-model", "after-model"):
        parser.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    try:
        cfg = json.loads(bounded_file(args.config, MAX_MANIFEST))
        manifest, payloads, encoded = build_case(args.case_id, cfg, args.before, args.after,
                                                args.before_model, args.after_model)
        AndroidPublisher(args.serial, args.package, args.adb).publish(manifest, payloads, encoded)
    except (ValueError, OSError, RuntimeError, subprocess.SubprocessError) as error:
        parser.exit(1, str(error) + "\n")
    print(json.dumps({"publishedCase": args.case_id,
                      "manifestSha256": hashlib.sha256(encoded).hexdigest(),
                      "status": "published-not-loaded; press Recargar in the QA host"}))


if __name__ == "__main__":
    main()
