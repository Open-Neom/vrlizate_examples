"""Host-only tests. subprocess is always replaced; no ADB/device is accessed."""
import copy
import importlib.util
import json
from pathlib import Path
import shlex
import subprocess
import tempfile
import unittest


TOOLS = Path(__file__).resolve().parents[1] / "tool"


def load(name):
    spec = importlib.util.spec_from_file_location(name, TOOLS / (name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


stage = load("stage_case")
sdk = load("use_sdk")


class PublicationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.world = self.root / "source.vrlw"
        self.world.write_bytes(b"VRLW0001fixture-only-not-structurally-admitted")
        self.model = self.root / "source.glb"
        self.model.write_bytes(b"fixture-model")
        self.config = json.loads((TOOLS / "case_config.example.json").read_text())
        self.case = stage.build_case("fern-035-01", self.config, self.world, self.world,
                                     self.model, self.model)
        self.calls = []

    def runner(self, args, **kwargs):
        self.calls.append((args, kwargs))
        return subprocess.CompletedProcess(args, 0, b"", b"")

    def publisher(self, runner=None):
        return stage.AndroidPublisher("serial-123", adb="/tool with spaces/adb",
                                      runner=runner or self.runner)

    def script(self, call):
        args, options = call
        self.assertEqual(args[:4], ["/tool with spaces/adb", "-s", "serial-123", "exec-in"])
        remote = shlex.split(args[4])
        self.assertEqual(remote[:4], ["run-as", stage.QA_PACKAGE, "sh", "-c"])
        self.assertEqual(len(remote), 5)
        self.assertIsNone(options.get("shell"))
        return remote[4]

    def test_atomic_activation_is_last_and_bytes_go_through_stdin(self):
        manifest, payloads, encoded = self.case
        self.publisher().publish(manifest, payloads, encoded)
        scripts = [self.script(call) for call in self.calls]
        self.assertEqual(scripts[0], "id")
        self.assertIn("mkdir files/qa_models/fern-035-01", scripts[1])
        self.assertNotIn("mkdir -p files/qa_models/fern-035-01", scripts[1])
        self.assertEqual(scripts[-1],
                         "mv files/qa_models/active.fern-035-01.json.part files/qa_models/active.json")
        sent = [options["input"] for _, options in self.calls if options["input"] is not None]
        self.assertEqual(sent, [payloads["before.vrlw"], payloads["after.vrlw"], encoded])

    def test_failed_transfer_cannot_publish_active_manifest(self):
        def failing(args, **kwargs):
            self.calls.append((args, kwargs))
            return subprocess.CompletedProcess(args, 1 if len(self.calls) == 3 else 0, b"", b"storage full")
        with self.assertRaisesRegex(RuntimeError, "storage full"):
            self.publisher(failing).publish(*self.case)
        self.assertFalse(any(" files/qa_models/active.json" in self.script(c) for c in self.calls))

    def test_mutated_payload_is_rejected_before_any_remote_call(self):
        manifest, payloads, encoded = self.case
        changed = dict(payloads, **{"after.vrlw": b"mutated"})
        with self.assertRaises(ValueError):
            self.publisher().publish(manifest, changed, encoded)
        self.assertEqual(self.calls, [])

    def test_mismatched_encoded_manifest_rejected_before_remote_call(self):
        manifest, payloads, encoded = self.case
        changed = dict(manifest, caseId="different")
        with self.assertRaises(ValueError):
            self.publisher().publish(changed, payloads, encoded)
        self.assertEqual(self.calls, [])

    def test_case_identity_cannot_escape_or_inject_remote_shell(self):
        for case_id in ["../escape", "x;id", "$(id)", "x'", "A", "x" * 49]:
            with self.subTest(case=case_id), self.assertRaises(ValueError):
                stage.build_case(case_id, self.config, self.world, self.world, self.model, self.model)
        for serial in ["x;id", "$(id)", "", "x y"]:
            with self.assertRaises(ValueError):
                stage.AndroidPublisher(serial, runner=self.runner)
        with self.assertRaises(ValueError):
            stage.AndroidPublisher("serial", package="a.b;id", runner=self.runner)

    def test_nonfinite_degenerate_and_extra_fields_are_rejected(self):
        configs = []
        for value in [float("nan"), float("inf"), True, 2048]:
            c = copy.deepcopy(self.config)
            c["camera"]["eye"][0] = value
            configs.append(c)
        c = copy.deepcopy(self.config)
        c["camera"]["eye"] = c["camera"]["target"]
        configs.append(c)
        c = copy.deepcopy(self.config)
        c["light"]["intensity"] = 9
        configs.append(c)
        configs.append(dict(self.config, remoteUrl="https://invalid.test"))
        for config in configs:
            with self.subTest(config=config), self.assertRaises(ValueError):
                stage.validate_config(config)

    def test_builder_bounds_actual_bytes_and_identifies_raw_container_only(self):
        self.world.write_bytes(b"ZIP-not-a-world")
        with self.assertRaises(ValueError):
            stage.build_case("case", self.config, self.world, self.world, self.model, self.model)
        with self.world.open("wb") as f:
            f.truncate(stage.MAX_WORLD + 1)
        with self.assertRaises(ValueError):
            stage.bounded_file(self.world)


    def test_both_camera_rays_reject_vertical_and_nearly_vertical_pitch(self):
        for name in ("eye", "secondEye"):
            for dx, dy in [(0, 10), (.01, 10), (0, -10), (.01, -10)]:
                config = copy.deepcopy(self.config)
                target = config["camera"]["target"]
                config["camera"][name] = [target[0] + dx, target[1] + dy, target[2]]
                with self.subTest(name=name, dx=dx, dy=dy), self.assertRaises(ValueError):
                    stage.validate_config(config)
        config = copy.deepcopy(self.config)
        config["camera"]["eye"] = [1, 8.2, -5]
        stage.validate_config(config)  # Steep but below the rig's 1.45 rad clamp.


class SdkHelperTests(unittest.TestCase):
    def test_portable_manifest_generates_only_ignored_local_override_content(self):
        with tempfile.TemporaryDirectory(prefix="SDK with spaces ") as root:
            root = Path(root)
            names = ["vrlizate", "vrlizate_apps", "vrlizate_scene", "vrlizate_world"]
            (root / "sdk.manifest.json").write_text(json.dumps({"packages": names}))
            for name in names:
                (root / name).mkdir()
                (root / name / "pubspec.yaml").write_text("name: " + name + "\n")
            output = sdk.configure(root)
            self.assertIn("dependency_overrides:", output)
            self.assertEqual(output.count("    path: "), 4)
            self.assertIn(json.dumps(str(root.resolve() / "vrlizate")), output)
            (root / "vrlizate" / "pubspec.yaml").write_text("name: wrong\n")
            with self.assertRaises(ValueError):
                sdk.configure(root)


if __name__ == "__main__":
    unittest.main()
