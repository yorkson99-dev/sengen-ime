"""S9.1 product entry guard tests; no macOS build or installation."""
import os
import hashlib
import importlib.util
import shutil
import json
import plistlib
import tempfile
import sys
from pathlib import Path
import subprocess
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / "Scripts/build-sengen-local.sh"
PREPARE = ROOT / "Scripts/prepare-sengen-test.sh"


class ProductBuildEntry(unittest.TestCase):
    def test_public_product_links(self):
        public = "https://github.com/yorkson99-dev/sengen-ime"
        preferences = (ROOT / "Packages/SengenMacOS/Sources/SengenMacOS/SengenPreferences.swift").read_text()
        self.assertIn(f'URL(string: "{public}" + suffix)', preferences)
        self.assertIn('openProject("")', preferences)
        self.assertIn('openProject("/releases")', preferences)
        self.assertNotIn(public + "-macos", preferences)
        uninstall = (ROOT / "Packages/Uninstaller/Sources/Uninstaller/Uninstaller.swift").read_text()
        self.assertIn(f'uninstallGuideURL = "{public}/blob/main/docs/USER_GUIDE.md"', uninstall)
        self.assertNotIn("vChewing-macOS/wiki/HOW_TO_UNINSTALL", uninstall)
        for language, name in (("en", "Sengen"), ("zh-Hant", "川源")):
            strings = (ROOT / f"Sources/SengenIME_macOS/Resources/{language}.lproj/Localizable.strings").read_text()
            guidance = next(line for line in strings.splitlines() if line.startswith('"i18n:Uninstaller.failureGuidance"'))
            self.assertIn(name, guidance)
            self.assertNotIn("wiki", guidance.lower())
            self.assertNotIn("唯音", guidance)
            self.assertNotIn("vChewing", guidance)

    def test_sengen_product_entry_and_package_roots(self):
        entry = ROOT / "Sources/SengenIME_macOS"
        self.assertTrue((entry / "Modules/main.swift").is_file())
        self.assertTrue((entry / "Resources/Info.plist").is_file())
        self.assertIn("Sources/SengenIME_macOS", (ROOT / "Package.swift").read_text())
        self.assertIn("Sources/SengenIME_macOS/Resources",
                      (ROOT / "Plugins/BundleApps/plugin.swift").read_text())
        self.assertFalse((ROOT / "Sources" / ("vChewing" + "IME_macOS")).exists())
        for name in ("FolderMonitor", "Hotenka", "ModifierKeyHitChecker",
                     "OtherIMEDataReader", "Uninstaller"):
            self.assertTrue((ROOT / "Packages" / name / "Package.swift").is_file())
            self.assertFalse((ROOT / "Packages" / ("vChewing_" + name)).exists())
            for manifest in ("Package.swift", "Package@swift-5.10.swift"):
                source = (ROOT / "Packages/SengenMacOS" / manifest).read_text()
                self.assertIn(f'path: "../{name}"', source)
                self.assertIn(f'package: "{name}"', source)
        self.assertTrue((ROOT / "Packages/Hotenka/LICENSE").is_file())
        self.assertIn("Packages/Hotenka/LICENSE",
                      (ROOT / "Plugins/BundleApps/plugin.swift").read_text())

    def test_shell_syntax(self):
        for script in (BUILD, PREPARE, ROOT / "Scripts/build-sengen-s8-trial.sh"):
            subprocess.run(["bash", "-n", str(script)], check=True)

    def test_signed_and_invalid_modes_fail_before_build(self):
        env = os.environ.copy()
        for key in ("SENGEN_YUKIBA_RUNTIME_BUILD", "SENGEN_BUILD_CHANNEL"):
            env.pop(key, None)
        for args in (["--signed"], ["--signed", "--exclusive"], ["--old"],
                     ["--app", "--mixed"], ["--app", "--exclusive", "extra"]):
            with self.subTest(args=args):
                result = subprocess.run(["bash", str(BUILD), *args], env=env,
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 2)

    def test_external_channel_rejected(self):
        env = {**os.environ, "SENGEN_BUILD_CHANNEL": "yukiba-s8-mixed-beta"}
        result = subprocess.run(["bash", str(BUILD), "--app"], env=env,
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn("externally supplied build channel", result.stderr)

    def test_only_exclusive_source_and_payload(self):
        source = BUILD.read_text()
        self.assertEqual(source.count("bash Scripts/build-sengen-s8-trial.sh --exclusive"), 1)
        self.assertIn('SOURCE_APP="$ROOT_DIR/dist/s8-exclusive/Sengen.app"', source)
        self.assertNotIn("Build/Products/Release/Sengen.app", source)
        self.assertIn('diff -qr "$SOURCE_APP" "$PAYLOAD_APP"', source)
        self.assertIn('--require-beta --channel "$EXPECTED_CHANNEL"', source)

    def test_prepare_does_not_use_old_candidate(self):
        source = PREPARE.read_text()
        self.assertIn('SOURCE="$ROOT_DIR/dist/s8-exclusive/Sengen.app"', source)
        self.assertNotIn('SOURCE="$ROOT_DIR/dist/Sengen.app"', source)
        self.assertIn("--require-beta --channel yukiba-s8-exclusive-beta", source)

    def test_old_runner_cannot_install_or_send_keys(self):
        runner = ROOT / "Scripts/run-sengen-codex-autotest.sh"
        subprocess.run(["bash", "-n", str(runner)], check=True)
        for mode in ("--install", "--ui", "--all"):
            result = subprocess.run(["bash", str(runner), mode],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)
            self.assertIn("retired runner", result.stderr)
        source = runner.read_text()
        self.assertIn('app="$root/dist/s8-exclusive/Sengen.app"', source)
        self.assertNotIn('app="$root/dist/Sengen.app"', source)

    def test_product_test_plan_uses_exclusive_flags(self):
        result = subprocess.run(["make", "-n", "test"], cwd=ROOT,
                                capture_output=True, text=True, check=True)
        commands = [line for line in result.stdout.splitlines()
                    if "swift test --package-path" in line]
        self.assertEqual(len(commands), 3)
        for line in commands:
            self.assertIn("SENGEN_YUKIBA_RUNTIME_BUILD=1", line)
            self.assertIn("-DSENGEN_YUKIBA_RUNTIME", line)
            self.assertIn("-DSENGEN_YUKIBA_EXCLUSIVE_BUILD", line)
            self.assertIn("/.build/s9-product-tests", line)
        self.assertIn("Sengen|exclusive|YukibaLocalMemoryScope", commands[0])
        self.assertNotIn("--skip", commands[0])

    def test_t0m_fixed_asset_test_plan(self):
        result = subprocess.run(["make", "-n", "t0m-test"], cwd=ROOT,
                                capture_output=True, text=True, check=True)
        plan = result.stdout
        commands = [line for line in plan.splitlines() if "swift test --package-path" in line]
        self.assertEqual(len(commands), 5)
        self.assertIn("Packages/SengenPlatformContract --configuration release", commands[0])
        for line, package in zip(commands[1:], ("SengenYukibaBridge", "SengenCore", "SengenMacOS", "SengenCandidateUI")):
            self.assertIn("--package-path Packages/" + package, line)
            for flag in ("SENGEN_YUKIBA_RUNTIME_BUILD=1", "SENGEN_SPLIT_ASSETS=1", "-DSENGEN_YUKIBA_RUNTIME", "-DSENGEN_YUKIBA_EXCLUSIVE_BUILD", "-DSENGEN_SPLIT_ASSETS", "/.build/t0m-tests/"):
                self.assertIn(flag, line)
        self.assertIn("test_IH_InputMode", commands[2])
        self.assertIn("YukibaBaseCoreTests", commands[2])
        self.assertLess(plan.index("Fixed MOE index"), plan.index("--verify-split-directory"))
        self.assertLess(plan.index("--verify-split-directory"), plan.index(commands[0]))
        for forbidden in ("ensure-lexicon-assets.sh", "ensure-moe-assets.sh", "--split-frozen-t0", "--skip", "build-sengen-local.sh"):
            self.assertNotIn(forbidden, plan)
        self.assertIn("Scripts/audit-retired-homa-module.py", plan)


    def test_t1_version_guard(self):
        script = ROOT / "Scripts/check-sengen-version.py"
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "version.plist"
            for version, build, stage, lane in (
                ("2.0.0", "16", "T0-Beta.1", "--require-t0"),
                ("2.1.0", "17", "T0-M-Beta.1", "--require-t0m"),
                ("2.1.0", "18", None, "--require-public-21"),
                ("2.2.0", "19", "T1-Beta.1", "--require-t1"),
            ):
                metadata = {"CFBundleShortVersionString": version, "CFBundleVersion": build}
                if stage is not None:
                    metadata["SengenStageVersion"] = stage
                path.write_bytes(plistlib.dumps(metadata))
                for mode in ("--require-t0", "--require-t0m", "--require-public-21", "--require-t1"):
                    result = subprocess.run([sys.executable, str(script), "--plist", str(path), mode],
                                            capture_output=True)
                    self.assertEqual(result.returncode == 0, mode == lane, (metadata, mode))
            good = {"CFBundleShortVersionString": "2.2.0", "CFBundleVersion": "19",
                    "SengenStageVersion": "T1-Beta.1"}
            for change in ({"CFBundleVersion": "18"}, {"SengenStageVersion": "T1-Beta.0"},
                           {"SengenStageVersion": "T1-Beta.01"}, {"SengenBuildChannel": "private-rc"},
                           {"CFBundleShortVersionString": "2.3.0"}):
                path.write_bytes(plistlib.dumps({**good, **change}))
                result = subprocess.run([sys.executable, str(script), "--plist", str(path), "--require-t1"],
                                        capture_output=True)
                self.assertNotEqual(result.returncode, 0, change)

    def test_t2_k_private_setup_version_guard(self):
        script = ROOT / "Scripts/check-sengen-version.py"
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "version.plist"
            product = {"CFBundleShortVersionString": "2.3.0", "CFBundleVersion": "34",
                       "SengenStageVersion": "T2-K-Beta.1"}
            for change, expected in (
                ({}, 0),
                ({"SengenStageVersion": "T2-Beta.1"}, 0),
                ({"SengenStageVersion": "T2-K-Beta.2"}, 0),
                ({"SengenStageVersion": "T2-K-Beta.0"}, 1),
                ({"SengenStageVersion": "T2-K-Beta.01"}, 1),
                ({"SengenStageVersion": "T2-X-Beta.1"}, 1),
                ({"SengenStageVersion": "T2-K-Beta.1", "CFBundleVersion": "23"}, 1),
                ({"SengenBuildChannel": "yukiba-s9-stg"}, 1),
                ({"CFBundleShortVersionString": "2.2.0"}, 1),
            ):
                path.write_bytes(plistlib.dumps({**product, **change}))
                result = subprocess.run([sys.executable, str(script), "--plist", str(path),
                                         "--require-t2"], capture_output=True)
                self.assertEqual(result.returncode, expected, (change, result.stderr))

    def test_public_23_version_guard(self):
        script = ROOT / "Scripts/check-sengen-version.py"
        public = ("--require-public-23", "--after-build", "59")
        base = {"CFBundleShortVersionString": "2.3.0", "CFBundleVersion": "60"}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "version.plist"
            for label, change, flags, expected in (
                ("stable", {}, public, 0),
                ("numeric plist build", {"CFBundleVersion": 60}, public, 0),
                ("equal build", {"CFBundleVersion": "59"}, public, 1),
                ("older build", {"CFBundleVersion": "58"}, public, 1),
                ("stale floor cannot reuse Build59", {"CFBundleVersion": "59"},
                 ("--require-public-23", "--after-build", "58"), 1),
                ("stale floor rejected even for unused build", {},
                 ("--require-public-23", "--after-build", "57"), 1),
                ("higher verified floor permits a newer build", {"CFBundleVersion": "66"},
                 ("--require-public-23", "--after-build", "65"), 0),
                ("higher verified floor", {}, ("--require-public-23", "--after-build", "65"), 1),
                ("non-ASCII build", {"CFBundleVersion": "6２"}, public, 1),
                ("private stage", {"SengenStageVersion": "T2-Beta.26"}, public, 1),
                ("empty stage", {"SengenStageVersion": ""}, public, 1),
                ("research channel", {"SengenBuildChannel": "yukiba-s9-stg"}, public, 1),
                ("empty channel", {"SengenBuildChannel": ""}, public, 1),
                ("beta version", {"CFBundleShortVersionString": "2.3.0-beta.1"}, public, 1),
                ("different release", {"CFBundleShortVersionString": "2.3.1"}, public, 1),
                ("no verified floor", {}, ("--require-public-23",), 2),
                ("malformed floor", {}, ("--require-public-23", "--after-build", "059"), 2),
                ("non-ASCII floor", {}, ("--require-public-23", "--after-build", "5９"), 2),
                ("unexpected channel option", {}, (*public, "--channel", "private-rc"), 2),
                ("equal floor option out of scope", {}, ("--require-final", "--after-build", "59"), 2),
                ("stable not valid as T2 Beta", {}, ("--require-t2",), 1),
                ("stable not valid as public 2.1", {}, ("--require-public-21",), 1),
                ("modes mutually exclusive", {}, (*public, "--require-t2"), 2),
            ):
                with self.subTest(label=label):
                    path.write_bytes(plistlib.dumps({**base, **change}))
                    result = subprocess.run([sys.executable, str(script), "--plist", str(path), *flags],
                                            capture_output=True)
                    self.assertEqual(result.returncode, expected, result.stderr)

    def test_public_23_preflight_dispatch_is_fail_closed(self):
        env = {key: value for key, value in os.environ.items() if not key.startswith("SENGEN_")}
        for phase in ("app", "setup"):
            target = f"public-23-{phase}-preflight"
            mode = f"--{target}"
            plan = subprocess.run(["make", "-n", target], cwd=ROOT, env=env, check=True,
                                  text=True, capture_output=True).stdout.strip()
            self.assertEqual(plan, f"bash Scripts/build-sengen-local.sh {mode}")
            for changes, extra, expected in (
                ({}, [], "Provide the fixed public 2.3.0 input receipt"),
                ({"SENGEN_PRIVATE_T2": "1"}, [], "rejects external lane flags: SENGEN_PRIVATE_T2"),
                ({"SENGEN_T2_ASSET_SET": "t2-split"}, [], "rejects external lane flags: SENGEN_T2_ASSET_SET"),
                ({"SENGEN_BUILD_CHANNEL": "private-rc"}, [], "SENGEN_BUILD_CHANNEL"),
                ({}, ["--private-final"], "takes no extra arguments"),
            ):
                with self.subTest(phase=phase, changes=changes, extra=extra):
                    p = subprocess.run(["bash", str(BUILD), mode, *extra], cwd=ROOT,
                                       env={**env, **changes}, text=True, capture_output=True)
                    self.assertNotEqual(p.returncode, 0)
                    self.assertIn(expected, p.stderr)
                    self.assertEqual(p.stdout, "")

    def test_public_23_preflight_pins_checkout_build_and_split_assets(self):
        path = ROOT / "Scripts/prepare-t2-assets.py"
        spec = importlib.util.spec_from_file_location("t2_public_inputs", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        sh = lambda data: hashlib.sha256(data).hexdigest()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Scripts").mkdir()
            shutil.copyfile(ROOT / "Scripts/check-sengen-version.py", root / "Scripts/check-sengen-version.py")
            version = root / "Release-Version.plist"
            version.write_bytes(plistlib.dumps({"CFBundleShortVersionString":"2.3.0","CFBundleVersion":"60"}))
            stage = root / "LexiconZone/Build/t2-split-fixture"
            stage.mkdir(parents=True)
            files = {"language_sha256": "ChihaneLanguage.txtMap",
                     "functional_sha256": "SengenFunctional.txtMap",
                     "split_receipt_sha256": "split-receipt.json"}
            for name in files.values():
                (stage / name).write_bytes(name.encode())
            (root / ".gitignore").write_text("Ignored.swift\n")
            committed = root / "Sources/SengenIME_macOS/Modules/Tracked.swift"
            committed.parent.mkdir(parents=True)
            committed.write_text("let pinned = 1\n")
            def git(*args):
                env = {k: v for k,v in os.environ.items() if not k.startswith("GIT_")}
                return subprocess.check_output(["git", *args], cwd=root, env=env, text=True).strip()

            git("init", "-q")
            git("add", "--", ".gitignore", "Release-Version.plist", "Scripts", "Sources")
            git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                "-c", "commit.gpgSign=false", "commit", "-qm", "public input fixtures")
            base = {"schema":"sengen.public-23.inputs.v1", "source_sha":git("rev-parse", "HEAD"),
                    "build":"60", "after_build":"59", "asset_set":stage.name,
                    **{field:sh((stage / name).read_bytes()) for field,name in files.items()}}
            receipt = root / "inputs.json"

            def write(obj):
                data = json.dumps(obj).encode()
                receipt.write_bytes(data)
                return sh(data)

            # Use real Git, version and stage files; only the independent split
            # asset verifier is replaced to keep this test small.
            with mock.patch.object(module, "verify_set") as verify:
                for phase in ("app", "setup"):
                    result = module.verify_public_23_inputs(phase, receipt, write(base), root=root)
                    self.assertEqual(result["phase"], phase)
                    self.assertFalse(result["build_or_publish_authorized"])
                    verify.assert_called_with(stage.name, stage.parent)
                    with self.assertRaises(subprocess.CalledProcessError):
                        module.verify_public_23_inputs(phase, receipt, write({**base, "after_build": "58"}), root=root)
                for flag in ("assume-unchanged", "skip-worktree"):
                    git("update-index", "--" + flag, "--", str(committed.relative_to(root)))
                    try:
                        for phase in ("app", "setup"):
                            with self.subTest(index_flag=flag, phase=phase), self.assertRaisesRegex(
                                ValueError, "full tracked checkout"
                            ):
                                module.verify_public_23_inputs(phase, receipt, write(base), root=root)
                    finally:
                        git("update-index", "--no-" + flag, "--", str(committed.relative_to(root)))
                for phase in ("app", "setup"):
                    self.assertFalse(module.verify_public_23_inputs(
                        phase, receipt, write(base), root=root)["build_or_publish_authorized"])
                # Generate the actual dock-icon input. The old destination
                # makes the second (post-assembly) preflight reject itself.
                brand = root / "Packages/SengenMacOS/Sources/SengenMacOS/Resources/SengenBrand.png"
                brand.parent.mkdir(parents=True)
                brand.write_bytes(b"synthetic tracked artwork")
                git("add", "--", "Packages")
                git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                    "-c", "commit.gpgSign=false", "commit", "-qm", "add brand fixture")
                base["source_sha"] = git("rev-parse", "HEAD")
                generator = ROOT / "Scripts/prepare-sengen-dock-icon.py"
                default_icon = root / "Sources/SengenIME_macOS/Resources/SengenIcon.icon"
                subprocess.run([sys.executable, str(generator), str(root)], check=True)
                self.assertTrue((default_icon / "icon.json").is_file())
                with self.assertRaisesRegex(ValueError, "untracked package inputs"):
                    module.verify_public_23_inputs("app", receipt, write(base), root=root)
                saved_json = (default_icon / "icon.json").read_bytes()
                shutil.rmtree(default_icon)
                icon = root / ".build/public-23/60/t2-split-fixture/SengenIcon.icon"
                subprocess.run([sys.executable, str(generator), str(root), str(icon)], check=True)
                self.assertFalse(default_icon.exists())
                self.assertEqual((icon / "icon.json").read_bytes(), saved_json)
                self.assertEqual((icon / "Assets/Artwork.png").read_bytes(), brand.read_bytes())
                again = subprocess.run([sys.executable, str(generator), str(root), str(icon)],
                                       capture_output=True)
                self.assertNotEqual(again.returncode, 0)
                self.assertEqual((icon / "icon.json").read_bytes(), saved_json)
                for phase in ("app", "setup"):
                    module.verify_public_23_inputs(phase, receipt, write(base), root=root)

                for relative in (
                    "Sources/SengenIME_macOS/Modules/Extra.swift",
                    "Sources/SengenIME_macOS/Modules/Ignored.swift",
                    "Packages/SengenCore/Sources/Extra.swift",
                    "Packages/HangarRash_SwiftyCapsLockToggler/Framework/Extra.swift",
                    "Plugins/BundleApps/Extra.swift",
                    "Package@swift-6.4.swift",
                    "Package.resolved",
                ):
                    extra = root / relative
                    extra.parent.mkdir(parents=True, exist_ok=True)
                    extra.write_text("let unexpected = 1\n")
                    self.assertEqual(git("diff", "--name-only", "HEAD", "--"), "")
                    if extra.name == "Ignored.swift":
                        self.assertEqual(git("check-ignore", "--", relative), relative)
                    try:
                        for phase in ("app", "setup"):
                            with self.subTest(relative=relative, phase=phase), self.assertRaisesRegex(
                                ValueError, "untracked package inputs"
                            ):
                                module.verify_public_23_inputs(phase, receipt, write(base), root=root)
                    finally:
                        extra.unlink()
                for change, expected in (
                    ({"build":"61"}, "candidate build"),
                    ({"source_sha":"b"*40}, "checkout HEAD"),
                    ({"asset_set":"../outside"}, "asset_set"),
                    ({"schema":"other"}, "input receipt"),
                    *(({key:"b"*64}, "fingerprint mismatch") for key in files),
                ):
                    with self.subTest(change=change), self.assertRaisesRegex(ValueError, expected):
                        module.verify_public_23_inputs("app", receipt, write({**base, **change}), root=root)
                write(base)
                with self.assertRaisesRegex(ValueError, "fingerprint mismatch"):
                    module.verify_public_23_inputs("setup", receipt, "b"*64, root=root)
                data = receipt.read_bytes().replace(b'{', b'{"build":"60",', 1)
                receipt.write_bytes(data)
                with self.assertRaisesRegex(ValueError, "Duplicate"):
                    module.verify_public_23_inputs("app", receipt, sh(data), root=root)
                alias = root / "linked-inputs.json"
                alias.symlink_to(receipt)
                with self.assertRaisesRegex(ValueError, "linked"):
                    module.verify_public_23_inputs("setup", alias, sh(data), root=root)

    def test_public_23_app_entry_does_not_bypass_preflight(self):
        clean = {k: v for k, v in os.environ.items() if not k.startswith("SENGEN_")}
        self.assertEqual(subprocess.check_output(["make", "-n", "public-23-app"], cwd=ROOT,
            env=clean, text=True).strip(), "bash Scripts/build-sengen-local.sh --public-23-app")
        for script in (BUILD, ROOT / "Scripts/build-sengen-s8-trial.sh"):
            for extra, flags, expected in (
                ([], {}, "Provide the fixed public 2.3.0 input receipt"),
                ([], {"SENGEN_PRIVATE_T2": "1"}, "SENGEN_PRIVATE_T2"),
                ([], {"SENGEN_APP_SIGN_ID": "a"}, "SENGEN_APP_SIGN_ID"),
                (["--exclusive"], {}, None),
            ):
                with self.subTest(script=script, extra=extra, flags=flags):
                    run = subprocess.run(["bash", str(script), "--public-23-app", *extra],
                        env={**clean, **flags}, capture_output=True, text=True)
                    self.assertNotEqual(run.returncode, 0)
                    self.assertEqual(run.stdout, "")
                    if expected:
                        self.assertIn(expected, run.stderr)

    def test_public_23_setup_requires_pinned_lane_and_final_payload_check(self):
        clean = {k: v for k, v in os.environ.items() if not k.startswith("SENGEN_")}
        self.assertEqual(subprocess.check_output(["make", "-n", "public-23-setup"], cwd=ROOT,
            env=clean, text=True).strip(), "bash Scripts/build-sengen-local.sh --public-23-setup")
        for extra, flags, error in (
            ([], {}, "Provide the fixed public 2.3.0 input receipt"),
            ([], {"SENGEN_PRIVATE_T2": "1"}, "SENGEN_PRIVATE_T2"),
            ([], {"SENGEN_APP_SIGN_ID": "a"}, "SENGEN_APP_SIGN_ID"),
            (["--exclusive"], {}, "takes no extra arguments"),
        ):
            run = subprocess.run(["bash", str(BUILD), "--public-23-setup", *extra],
                env={**clean, **flags}, capture_output=True, text=True)
            self.assertNotEqual(run.returncode, 0)
            self.assertEqual(run.stdout, "")
            self.assertIn(error, run.stderr)
        final = BUILD.read_text().split('WRAPPED_SETUP="$STAGING/setup-zip-check/SengenSetup.app"', 1)[1]
        verify = final.index("verify-public-23-payloads")
        self.assertLess(final.index('ditto -x -k "$WRAPPED_RES/SengenPayload.zip"'), verify)
        self.assertLess(final.index('pkgutil --expand-full "$WRAPPED_RES/Sengen.pkg"'), verify)
        self.assertLess(verify, final.index("exclusive_rename"))

    def test_public_23_lexicon_relay_is_closed(self):
        path = ROOT / "Scripts/prepare-t2-assets.py"
        spec = importlib.util.spec_from_file_location("t2_public_relay", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        digest = lambda data: hashlib.sha256(data).hexdigest()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "Packages/SengenMacOS/Sources/SengenMacOS/Resources"
            source.mkdir(parents=True)
            for name in module.PUBLIC_23_RELAY_TRACKED:
                (source / name).write_bytes(name.encode())
            for asset_set, idioms, r91 in (
                ("t2-split-custom", False, False),
                (module.R80_SET, True, False),
                (module.R91_RECOVERED_SET, True, True),
            ):
                base = module.PUBLIC_23_RELAY_BUNDLE
                names = ["ChihaneLanguage.txtMap", "SengenFunctional.txtMap", "split-receipt.json",
                    "SengenMOEIndex.tsv", "SengenMOEManifest.json", "dict_concised_2014_20260929.zip",
                    "MOE-Use-Statement.pdf", *module.PUBLIC_23_RELAY_TRACKED]
                if idioms:
                    names += list(module.R80_IDIOM_NAMES)
                if r91:
                    names += list(module.R91_EXTRA_NAMES)
                for nested in (False, True):
                    prefix = base + "/Contents/Resources" if nested else base
                    entries = {base: ["directory"]}
                    if nested:
                        entries.update({base+"/Contents": ["directory"], prefix: ["directory"]})
                    for name in names:
                        entries[prefix+"/"+name] = ["file", 0, digest(name.encode())]
                    for name in module.PUBLIC_23_EMPTY_TEMPLATES:
                        entries[prefix+"/"+name] = ["file", 0, digest(b"")]
                    with self.subTest(asset_set=asset_set, nested=nested):
                        module.verify_public_23_lexicon_relay(entries, asset_set, root)
                        for key, data, error in (
                            (prefix+"/private-corpus.txt", b"fixture", "Unexpected lexicon relay"),
                            (prefix+"/model.mlmodelc/weights.bin", b"fixture", "Unexpected lexicon relay"),
                            ("Contents/Resources/elsewhere/ChihaneLanguage.txtMap", b"fixture", "Duplicate or relocated"),
                            (prefix+"/template-associatedPhrases-cht.txt", b"fixture", "Nonempty"),
                            (prefix+"/convdict.stringmap", b"fixture", "differs from tracked"),
                        ):
                            with self.assertRaisesRegex(ValueError, error):
                                module.verify_public_23_lexicon_relay(
                                    {**entries, key: ["file", 0, digest(data)]}, asset_set, root)
                        absent = {k: v for k, v in entries.items() if not k.endswith("/SengenFunctional.txtMap")}
                        with self.assertRaisesRegex(ValueError, "Missing required"):
                            module.verify_public_23_lexicon_relay(absent, asset_set, root)

    def test_public_23_runtime_bundles_reject_test_and_research(self):
        path = ROOT / "Scripts/prepare-t2-assets.py"
        spec = importlib.util.spec_from_file_location("t2_public_runtime_bundles", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        data = b"fixed fixture"
        value = ["file", 0, hashlib.sha256(data).hexdigest()]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            table = root / module.PUBLIC_23_BPMFVS_INPUT
            table.parent.mkdir(parents=True)
            table.write_bytes(data)
            keylayout = root / "Sources/SengenIME_macOS/Resources/vChewingKeyLayout.bundle"
            (keylayout / "Contents").mkdir(parents=True)
            (keylayout / "Contents/version.plist").write_bytes(data)
            bpm = module.PUBLIC_23_BPMFVS_BUNDLE
            key = module.PUBLIC_23_KEYLAYOUT_BUNDLE
            for prefix in (bpm, bpm+"/Contents/Resources"):
                entries = {unit: ["directory"] for unit in (module.PUBLIC_23_RELAY_BUNDLE, bpm, key,
                    key+"/Contents")}
                if prefix != bpm:
                    entries.update({bpm+"/Contents": ["directory"], prefix: ["directory"]})
                entries[prefix+"/phonic_table_Z.txt"] = value
                entries[key+"/Contents/version.plist"] = value
                module.verify_public_23_runtime_bundles(entries, root)
                for path, entry, error in (
                    ("Contents/Resources/SengenCore_LXAssemblyMaterials4Tests.bundle", ["directory"], "bundles differ"),
                    ("Contents/Resources/SengenCore_ResourceLocatorTests.bundle", ["directory"], "bundles differ"),
                    ("Contents/Resources/stale.resources", ["directory"], "bundles differ"),
                    ("Contents/Resources/Nested/extra.BUNDLE", ["directory"], "bundles differ"),
                    ("Contents/Resources/nested/fiction.json", value, "Research model"),
                    ("Contents/Resources/nested/unknown.mlpackage", ["directory"], "Research model"),
                    (prefix+"/dev-only.tsv", value, "Unexpected BPMFVS resource"),
                    ("Contents/Resources/phonic_table_Z.txt", value, "relocated BPMFVS table"),
                    (prefix+"/phonic_table_Z.txt", ["file", 0, "a"*64], "BPMFVS table differs"),
                    (key+"/Contents/personal.keylayout", value, "Keylayout bundle differs"),
                ):
                    with self.subTest(path=path, prefix=prefix), self.assertRaisesRegex(ValueError, error):
                        module.verify_public_23_runtime_bundles({**entries, path: entry}, root)
                with self.assertRaisesRegex(ValueError, "missing"):
                    module.verify_public_23_runtime_bundles({p: v for p, v in entries.items() if p != bpm}, root)

    def test_public_23_payloads_pin_both_app_trees_and_setup(self):
        path = ROOT / "Scripts/prepare-t2-assets.py"
        spec = importlib.util.spec_from_file_location("t2_public_payloads", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        sha = lambda data: hashlib.sha256(data).hexdigest()
        manifest = json.loads((ROOT / "ModuleVersions.json").read_text())
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "source/Sengen.app"
            personal = root / "personal/Sengen.app"
            native = root / "native/Sengen.app"
            setup = root / "SengenSetup.app"
            inputs = {"source_sha": "a"*40, "receipt_sha256": "b"*64,
                      "build": "60", "asset_set": "t2-split-fixture"}
            meta = {"CFBundleShortVersionString": "2.3.0", "CFBundleVersion": inputs["build"],
                    "CFBundlePackageType": "APPL", "SengenModuleVersions": manifest}

            def bundle(app, name, identifier, **fields):
                (app / "Contents/MacOS").mkdir(parents=True)
                (app / "Contents/Resources").mkdir()
                binary = app / "Contents/MacOS" / name
                binary.write_bytes(name.encode())
                binary.chmod(0o755)
                info = app / "Contents/Info.plist"
                info.write_bytes(plistlib.dumps({**meta, "CFBundleExecutable": name,
                                                 "CFBundleIdentifier": identifier, **fields}))
                return info

            bundle(source, "Sengen", "dev.yorkson99.inputmethod.Sengen")
            (source / "Contents/Resources/marker").touch()

            notices = (
                ("AUTHORS", "AUTHORS"),
                ("docs/third-party/upstream/COPYING", "COPYING"),
                ("docs/third-party/UPSTREAM_SNAPSHOT.md", "UPSTREAM_SNAPSHOT.md"),
                ("docs/third-party/SENGEN-RELEASE-NOTICES.txt", "SENGEN-RELEASE-NOTICES.txt"),
                ("Packages/SengenCore/LICENSE", "LibVanguard-LICENSE"),
                ("Packages/SengenCore/Deps/VanguardSwiftExtension/LICENSE", "VanguardSwiftExtension-LICENSE"),
                ("Packages/Hotenka/LICENSE", "Hotenka-LICENSE"),
                ("Sources/SengenIME_macOS/Resources/MenuIcons/PROVENANCE.md", "MenuIcons-PROVENANCE.md"),
                ("Packages/SengenCore/LICENSES/Core.txt", "LibVanguard/Core.txt"),
                ("docs/third-party/licenses/Sample.txt", "licenses/Sample.txt"),
                ("docs/third-party/VanguardLexicon/LICENSE.txt", "VanguardLexicon/LICENSE.txt"),
            )
            for tracked, destination in [("LICENSE.txt", "LICENSE.txt"), *notices]:
                source_notice = root / tracked
                source_notice.parent.mkdir(parents=True, exist_ok=True)
                source_notice.write_bytes(("fixture notice: " + tracked).encode())
                target = source / "Contents/Resources" / (
                    "LICENSE.txt" if tracked == "LICENSE.txt" else "ThirdPartyNotices/" + destination
                )
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(source_notice, target)
            git_env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
            def git(*argv):
                return subprocess.check_output(["git", *argv], cwd=root, env=git_env)
            git("init", "-q")
            git("add", "--", "LICENSE.txt", *(x[0] for x in notices))
            git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                "-c", "commit.gpgSign=false", "commit", "-qm", "notice fixtures")
            inputs["source_sha"] = git("rev-parse", "HEAD").decode().strip()
            (root / "Scripts").mkdir()
            shutil.copyfile(ROOT / "Scripts/check-sengen-version.py", root / "Scripts/check-sengen-version.py")
            shutil.copyfile(ROOT / "ModuleVersions.json", root / "ModuleVersions.json")
            shutil.copytree(source, personal)
            shutil.copytree(source, native)
            tutorial = setup / "Contents/Resources/SengenActivationTutorial.mp4"
            approved_tutorial = b"synthetic approved tutorial"
            info = bundle(setup, "SengenSetup", "dev.yorkson99.Sengen.Setup",
                          SengenAppSHA256=sha(b"Sengen"), SengenPayloadSHA256=sha(b"personal"),
                          SengenPackageSHA256=sha(b"native"), SengenTutorialSHA256=sha(approved_tutorial))
            tutorial.write_bytes(approved_tutorial)
            setup_notices = setup / "Contents/Resources/ThirdPartyNotices"
            shutil.copytree(source / "Contents/Resources/ThirdPartyNotices", setup_notices)
            shutil.copyfile(root / "LICENSE.txt", setup_notices / "LICENSE.txt")
            (setup / "Contents/Resources/SengenPayload.zip").write_bytes(b"personal")
            (setup / "Contents/Resources/Sengen.pkg").write_bytes(b"native")
            receipt = root / "inputs.json"
            app_receipt = root / "app.json"
            self.assertIn(f'TUTORIAL_SHA="{module.PUBLIC_23_TUTORIAL_SHA256}"', BUILD.read_text())
            with mock.patch.object(module, "PUBLIC_23_TUTORIAL_SHA256", sha(approved_tutorial)), \
                 mock.patch.object(module, "verify_public_23_inputs", return_value=inputs), \
                 mock.patch.object(module, "verify_public_23_runtime_bundles"), \
                 mock.patch.object(module, "verify_public_23_lexicon_relay"), \
                 mock.patch.object(module, "verify_bundle_set") as verify_assets:
                app_notice = source / "Contents/Resources/LICENSE.txt"
                saved = app_notice.read_bytes()
                app_notice.unlink()
                with self.assertRaisesRegex(ValueError, "release notices"):
                    module.record_public_23_app(receipt, inputs["receipt_sha256"], source, root=root)
                app_notice.write_bytes(saved)
                app_record = module.record_public_23_app(receipt, inputs["receipt_sha256"], source, root=root)
                data = json.dumps(app_record).encode()
                app_receipt.write_bytes(data)

                def verify(*, native_path=native, fingerprint=sha(data)):
                    return module.verify_public_23_payloads(receipt, inputs["receipt_sha256"],
                        app_receipt, fingerprint, setup, personal, native_path, root=root)

                result = verify()
                self.assertEqual(result["scope"], "PUBLIC_23_EXTRACTED_PAYLOAD_PARITY_ONLY")
                self.assertFalse(result["build_or_publish_authorized"])
                self.assertEqual(result["executable_sha256"], sha(b"Sengen"))
                self.assertEqual(result["activation_tutorial_sha256"], sha(approved_tutorial))
                self.assertEqual(verify_assets.call_count, 3)
                original_info = info.read_bytes()
                for case, content, label in (
                    ("missing", None, sha(approved_tutorial)),
                    ("empty", b"", sha(approved_tutorial)),
                    ("modified", b"other bytes", sha(approved_tutorial)),
                    ("self-declared alternate", b"other bytes", sha(b"other bytes")),
                    ("wrong metadata", approved_tutorial, "f"*64),
                    ("missing metadata", approved_tutorial, None),
                ):
                    with self.subTest(tutorial=case):
                        updated = plistlib.loads(original_info)
                        if label is None:
                            del updated["SengenTutorialSHA256"]
                        else:
                            updated["SengenTutorialSHA256"] = label
                        info.write_bytes(plistlib.dumps(updated))
                        if content is None:
                            tutorial.unlink()
                        else:
                            tutorial.write_bytes(content)
                        with self.assertRaisesRegex(ValueError, "Setup activation tutorial"):
                            verify()
                        tutorial.write_bytes(approved_tutorial)
                        info.write_bytes(original_info)

                for path in (setup_notices / "licenses/Sample.txt", setup_notices / "LICENSE.txt",
                             personal / "Contents/Resources/ThirdPartyNotices/LibVanguard/Core.txt"):
                    with self.subTest(notice=path):
                        saved = path.read_bytes()
                        path.write_bytes(b"changed notice")
                        with self.assertRaisesRegex(ValueError, "release notices"):
                            verify()
                        path.unlink()
                        with self.assertRaisesRegex(ValueError, "release notices"):
                            verify()
                        path.write_bytes(saved)
                extra = setup_notices / "unlisted.txt"
                extra.write_bytes(b"untracked")
                with self.assertRaisesRegex(ValueError, "release notices"):
                    verify()
                extra.unlink()
                # A matching uncommitted local source edit must not authorize altered release notices.
                tracked = root / "docs/third-party/licenses/Sample.txt"
                shipped = setup_notices / "licenses/Sample.txt"
                saved = tracked.read_bytes()
                tracked.write_bytes(b"working tree only")
                shipped.write_bytes(tracked.read_bytes())
                with self.assertRaisesRegex(ValueError, "release notices"):
                    verify()
                tracked.write_bytes(saved)
                shipped.write_bytes(saved)
                with self.assertRaisesRegex(ValueError, "independently extracted"):
                    verify(native_path=personal)
                with self.assertRaisesRegex(ValueError, "fingerprint mismatch"):
                    verify(fingerprint="d"*64)
                for entry, replacement, message in (
                    (native / "Contents/MacOS/Sengen", b"stale-binary", "pinned candidate"),
                    (personal / "Contents/Resources/marker", b"stale-resource", "pinned candidate"),
                    (setup / "Contents/Resources/Sengen.pkg", b"stale-package", "embedded archive mismatch"),
                ):
                    with self.subTest(entry=entry):
                        saved = entry.read_bytes()
                        entry.write_bytes(replacement)
                        with self.assertRaisesRegex(ValueError, message):
                            verify()
                        entry.write_bytes(saved)
                saved = info.read_bytes()
                for field, value, message in (
                    ("CFBundleVersion", "61", "identity, build or lane"),
                    ("SengenStageVersion", "", "identity, build or lane"),
                    ("SengenBuildChannel", "private-rc", "identity, build or lane"),
                    ("SengenAppSHA256", "f"*64, "Setup App SHA-256"),
                ):
                    with self.subTest(field=field):
                        info.write_bytes(plistlib.dumps({**plistlib.loads(saved), field: value}))
                        with self.assertRaisesRegex(ValueError, message):
                            verify()
                info.write_bytes(saved)
                (native / "Contents/Resources/linked").symlink_to(source / "Contents/Resources/marker")
                with self.assertRaisesRegex(ValueError, "Unsupported entry"):
                    verify()

    def test_current_stg_version_guard(self):
        script = ROOT / "Scripts/check-sengen-version.py"
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "version.plist"
            product = {"CFBundleShortVersionString": "2.2.0", "CFBundleVersion": "19",
                       "SengenStageVersion": "T1-Beta.1"}
            for fields, channel, expected in (
                ({}, [], 0),
                ({"SengenStageVersion": "T0-M-Beta.1"}, [], 0),
                ({"SengenStageVersion": "T2-K-Beta.1"}, [], 0),
                ({"SengenStageVersion": "T1-Beta.0"}, [], 1),
                ({"CFBundleShortVersionString": "2.2.0-beta.1"}, [], 1),
                ({"SengenBuildChannel": "yukiba-s9-stg"}, [], 1),
                ({"SengenBuildChannel": "yukiba-s9-stg"}, ["--channel", "yukiba-s9-stg"], 0),
            ):
                path.write_bytes(plistlib.dumps({**product, **fields}))
                result = subprocess.run([sys.executable, str(script), "--plist", str(path),
                                         "--require-stg-current", *channel], capture_output=True)
                self.assertEqual(result.returncode, expected, (fields, channel, result.stderr))

    def test_t1_build_and_test_dry_run(self):
        for target, mode in (("t1-app", "--private-final"), ("t1-setup", "--private-final-setup")):
            plan = subprocess.run(["make", "-n", target], cwd=ROOT, capture_output=True,
                                  text=True, check=True).stdout
            self.assertEqual(plan.strip(), "SENGEN_PRIVATE_T1=1 bash Scripts/build-sengen-local.sh " + mode)
        plan = subprocess.run(["make", "-n", "t1-test"], cwd=ROOT, capture_output=True,
                              text=True, check=True).stdout
        commands = [line for line in plan.splitlines() if "swift test --package-path" in line]
        self.assertEqual(len(commands), 5)
        core_names = ["fullAndDecayedWholeMemoryActuallyChangeLexicalWinner","exactMissAdmitsBoundedGeneralWholeFallback","exclusiveUnreachableMemoryDoesNotSuppressLaterLegalMemory","manualEvidenceFollowsOriginalNodeNotRepeatedSurface","manualGlyphEligibilityAndAtomicExplicitWordRevision","manualWordRevisionWithoutLegalSurvivingGlyphPreservesOriginalGrid","negativePrefixScalarBoundariesAndNestedWeightsAreSegmentationIndependent","negativePrefixDefersPartialLearnedLockOnlyInMatchingContext","internalNegativePrefixOnlyPenalizesMatchingActualLeftPath","exclusiveNegativePrefixAcrossSplitAndCrossingEdges","exclusiveNegativePrefixIsSoftAndPreservesManualSelection","exclusiveContextFragmentOutranksOverlappingGeneralMemoryAndGlyphBias","unreachableContextualFragmentDoesNotSuppressSameSpanGeneralMemory","negativeManagementDeletesOnlyDisplayedEventAndSurvivesReopen","nativePathSwitchFlushesOriginalAndDoesNotImportIntoDestination","wholeContextKeepsGeneralFragmentForExactMissOrDecay","contextualFragmentKeepsSameSpanGeneralFallback","nativeCommitTokenIsTransientAndBoundToStore","staleImportAcrossProfiles","rejectedCorpusRootInvalidatesOldIndex","danglingCorpusLinkRejected","staleBatchDeletionPreservesDisk","batchDeletionAcrossProfiles","verifiedNegativeStoreIsBoundedIsolatedAndReversible","internalNegativeStoreRoundTripsAndRemainsSeparateFromHostContext","verifiedManualClockRollbackPreservesPendingAndLearnedMemory","internalManualRejectionCommitsAndPersistsWithoutHostSuffix","movedManualWordCommitUsesOriginalSelectionIdentity","verifiedContextManualCommitDoesNotOverwriteGeneralMemory","candidateWindowManualGlyphRejoinsWithoutConsolidatingNeighbours","deletingPartOfRejoinedWordDoesNotInventManualLocks","sequentialNativeCandidateConfirmationsKeepEarlierGlyphs","rejectedNativeWordRevisionDoesNotFallBackToConsolidation","structuralEditPreservesSurvivingManualWordGlyphs","structuralEditRejectsMissingSurvivingGlyphWithoutLosingWord","overlappingMultiwordSelectionPreservesOutsideManualGlyphs","overlappingWordSelectionBridgesTwoManualWordsAtomically","commitKeyRequiresVerifiedPrefixContext","rejectionRequiresRealContextualManualChange","singleGlyphRejectionNeedsVerifiedUnchangedPrefixWord","internalRejectionUsesActualUnchangedLeftPrefix","prefixStatePreservesLowerScoringAlternativeAndBoundedFallback"]
        mac_names = ["lexiconRollbackReloadFailureIsNotReportedAsRestored"]
        for name in core_names:
            self.assertIn(name, commands[2])
        for name in mac_names:
            self.assertIn(name, commands[3])
        self.assertNotIn("--filter", commands[1])
        for forbidden in ("ensure-lexicon-assets.sh", "ensure-moe-assets.sh", "--split-frozen-t0",
                          "--skip", "build-sengen-local.sh"):
            self.assertNotIn(forbidden, plan)

    def test_verification_runner_no_longer_runs_old_engine_replay(self):
        runner = (ROOT / "Scripts/run-sengen-codex-autotest.sh").read_text()
        self.assertNotIn("swift test --package-path", runner)
        self.assertNotIn("run-yukiba-r9-closeout.sh", runner)
        self.assertIn("make test", runner)
        self.assertIn("make app", runner)

    def test_direct_s8_build_no_longer_has_mixed_lane(self):
        script = ROOT / "Scripts/build-sengen-s8-trial.sh"
        source = script.read_text()
        self.assertNotIn("yukiba-s8-mixed-beta", source)
        self.assertIn('lane="s8-exclusive"', source)
        self.assertIn("-DSENGEN_YUKIBA_EXCLUSIVE_BUILD --arch arm64 --arch x86_64", source)
        for args in (["--mixed"], ["--exclusive", "extra"], ["--legacy"], [""]):
            result = subprocess.run(["bash", str(script), *args],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)
            self.assertIn("mixed/legacy App build retired", result.stderr)

    def test_single_build_entry_and_unified_license(self):
        retired = ("vChewing.xcodeproj/", "vChewing-Packages.code-workspace",
                   "BuildVersionSpecifier.swift", "LocalizableFileSorter.swift",
                   ".gitconfig_backup", "FUNDING.yml", "CHANGELOG",
                   "LICENSE-CHT.txt", "LICENSE-CHS.txt", "LICENSE-JPN.txt",
                   "COPYING", "CREDITS", "UPSTREAM_SNAPSHOT.md",
                   "SENGEN-RELEASE-NOTICES.txt")
        result = subprocess.run(["git", "ls-files", "--", *retired], cwd=ROOT,
                                capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), "")
        license_text = (ROOT / "LICENSE.txt").read_text()
        for marker in ("繁體中文閱讀譯文（非正文）",
                       "English authoritative text", "簡體中文正文（原始授權文字）",
                       "THE CHINESE VERSION SHALL PREVAIL",
                       "如果中英文版本存在任何冲突不一致，以中文版为准。"):
            self.assertIn(marker, license_text)
        plugin = (ROOT / "Plugins/BundleApps/plugin.swift").read_text()
        for name in ("docs/third-party/upstream/COPYING",
                     "docs/third-party/UPSTREAM_SNAPSHOT.md",
                     "docs/third-party/SENGEN-RELEASE-NOTICES.txt"):
            self.assertTrue((ROOT / name).is_file(), name)
            self.assertIn(name, plugin)
        for source in (plugin, BUILD.read_text()):
            for name in ("LICENSE-CHT.txt", "LICENSE-CHS.txt", "LICENSE-JPN.txt"):
                self.assertNotIn(name, source)
        self.assertIn('cmp "$ROOT_DIR/LICENSE.txt"', BUILD.read_text())
        self.assertIn('ThirdPartyNotices/LICENSE.txt', BUILD.read_text())
        for test in (
            "Packages/SengenMacFramework/Tests/OSFrameworkImplTests/ShellArgumentsScanTests.swift",
            "Packages/SengenMacOS/Tests/MainAssembly4DarwinTests/PerformSelectorScanTests.swift",
        ):
            source = (ROOT / test).read_text()
            self.assertNotIn('appendingPathComponent("vChewing.xcodeproj")', source)
            self.assertIn('["Package.swift", "Makefile", "Release-Version.plist"]', source)

    def test_retired_web_config_assistant_has_no_tracked_sources(self):
        # The old local directory may survive an upgrade as ignored build
        # output; check tracked paths rather than deleting local files.
        result = subprocess.run(["git", "ls-files", "--", "ValueAdd/WebConfigAssistant/"],
                                cwd=ROOT, capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), "")
        for path in ("Plugins/BundleApps/plugin.swift", "Package.swift"):
            self.assertNotIn("WebConfigAssistant", (ROOT / path).read_text(), path)

    def test_retired_installer_and_debuggable_have_no_tracked_sources(self):
        paths = ("Packages/vChewing_InstallerAssembly4Darwin/",
                 "Sources/Installer_macOS/", "Sources/vChewingDebuggable/",
                 "Plugins/BundleAppsLegacy/", "LegacyZone/InstallerLocalizations/",
                 "vChewing.xcodeproj/xcshareddata/xcschemes/vChewingInstaller.xcscheme",
                 "vChewing.xcodeproj/xcshareddata/xcschemes/vChewingDebuggable.xcscheme")
        result = subprocess.run(["git", "ls-files", "--", *paths], cwd=ROOT,
                                capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), "")
        for path in ("Package.swift", "Package@swift-5.10.swift",
                     "Plugins/BundleApps/plugin.swift"):
            source = (ROOT / path).read_text()
            for token in ("InstallerAssembly4Darwin", "Installer_macOS",
                          "vChewingInstaller", "vChewingDebuggable", "BundleAppsLegacy"):
                self.assertNotIn(token, source, path)
        self.assertIn("#error", (ROOT / "Package@swift-5.10.swift").read_text())
        plugin = (ROOT / "Plugins/BundleApps/plugin.swift").read_text()
        self.assertLess(plugin.index('arguments.contains("--archive")'),
                        plugin.index("try fm.createDirectory(at: outputDir"))
        for path in ("Scripts/SengenInstaller.swift", "Scripts/SengenUninstaller.swift",
                     "Scripts/SengenSetupPresentation.swift"):
            self.assertTrue((ROOT / path).is_file(), path)

    def test_retired_settings_and_update_modules(self):
        paths = ("Packages/vChewing_SettingsUI/", "Packages/vChewing_UpdateSputnik/")
        result = subprocess.run(["git", "ls-files", "--", *paths], cwd=ROOT,
                                capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), "")
        base = ROOT / "Packages/SengenMacOS"
        source = base / "Sources/SengenMacOS"
        for path in (base / "Package.swift", base / "Package@swift-5.10.swift",
                     source / "_ModuleReexport.swift"):
            for token in ("SettingsUI", "UpdateSputnik"):
                self.assertNotIn(token, path.read_text(), str(path))
        wiring = (source / "SengenPreferenceWiring.swift").read_text()
        self.assertIn("PrefMgr.shared.didAskForSyncingLMPrefs", wiring)
        self.assertIn("LXMgr.syncLMPrefs()", wiring)
        self.assertIn("PrefMgr.shared.didAskForSyncingShiftKeyDetectorPrefs", wiring)
        self.assertIn("SessionUI.shared.resyncShiftKeyUpCheckerSettings()", wiring)
        main = (source / "MainSputnik.swift").read_text()
        self.assertIn("SengenPreferenceWiring.wireUp()", main)
        self.assertIn("UserDef.importFromExchangeJSON(data)", main)
        self.assertNotIn("UpdateSputnik", main)
        self.assertNotIn("host.checkUpdate =", (source / "SessionHostWiring.swift").read_text())
        self.assertNotIn("updateInfoSourceURL", (source / "AppDelegate.swift").read_text())
        self.assertIn("performSyncTaskBypassingCassetteMode",
                      (source / "LXManager/LXMgr_UserDataOperations.swift").read_text())

    def test_retired_assets_and_fixed_menu_icons(self):
        paths = ("LegacyZone/", "ValueAdd/PKGInstallerAssets/",
                 "Scripts/Resources/MenuIcon-Original-TCVIM.tiff",
                 "Scripts/generate-sengen-icons.swift", "Update-Info.plist",
                 "BuildPKG.sh", "fixinstall.sh", "uninstall.sh",
                 "Sources/SengenIME_macOS/Resources/Images.xcassets/AboutBanner.imageset/",
                 "Sources/SengenIME_macOS/Resources/Images.xcassets/PrefBanner.imageset/",
                 "Sources/SengenIME_macOS/Resources/Images.xcassets/PrefToolbar-*")
        result = subprocess.run(["git", "ls-files", "--", *paths], cwd=ROOT,
                                capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), "")
        for script in (BUILD, ROOT / "Scripts/build-sengen-s8-trial.sh"):
            self.assertNotIn("generate-sengen-icons.swift", script.read_text())
        self.assertFalse((ROOT / "BuildVersionSpecifier.swift").exists())
        import hashlib
        import struct
        icons = ROOT / "Sources/SengenIME_macOS/Resources/MenuIcons"
        for name in ("MenuIcon-TCVIM", "MenuIcon-SCVIM"):
            for suffix, width, height, digest in (
                (".png", 22, 16, "94b7f80f7d19bf6d0b6ac41bc32c82c6222b6e15"),
                ("@2x.png", 44, 32, "30464bd9087d4f808895a040454f08b3d5929aa5"),
            ):
                data = (icons / (name + suffix)).read_bytes()
                self.assertEqual(data[:8], bytes.fromhex("89504e470d0a1a0a"))
                self.assertEqual(struct.unpack(">II", data[16:24]), (width, height))
                blob = b"blob " + str(len(data)).encode() + b"\0" + data
                self.assertEqual(hashlib.sha1(blob).hexdigest(), digest)

    def test_retired_research_and_update_tools(self):
        paths = ("Scripts/vchewing-update.swift", "Scripts/vchewing-update-lexicon.swift",
                 "Scripts/Markdown2HTML/", "Scripts/tests/test_sengen_p4_closeout.py",
                 "experiments/semantic/*.py", "experiments/semantic/*.txt",
                 "Packages/SengenCore/Tests/LibVanguardTests/SessionTests_SengenP0Replay.swift",
                 "Packages/SengenCore/Tests/LibVanguardTests/SessionTests_SengenP2Corpus.swift")
        result = subprocess.run(["git", "ls-files", "--", *paths], cwd=ROOT,
                                capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), "")
        session = ROOT / "Packages/SengenCore/Sources/SengenInputRuntime/Session"
        self.assertNotIn("public var checkUpdate:", (session / "SessionHost.swift").read_text())
        self.assertNotIn("host.checkUpdate(", (session / "SessionProtocol.swift").read_text())
        self.assertNotIn("HISTORICAL_TESTS", (ROOT / "Makefile").read_text())
        for path in (ROOT / ".github/workflows").glob("*.yml"):
            source = path.read_text()
            self.assertIn("on:\n  workflow_dispatch:\n", source, str(path))
            for trigger in ("  push:", "  pull_request:", "  schedule:", "  pull_request_target:"):
                self.assertNotIn("\n" + trigger, source, str(path))

    def test_folder_notifications_respect_auto_reload_preference(self):
        source = (ROOT / "Packages/SengenMacOS/Sources/SengenMacOS/AppDelegate.swift").read_text()
        self.assertIn("func reloadOnFolderChangeHappens(forced: Bool)", source)
        self.assertEqual(source.count("folderDidChange = { Self.reloadOnFolderChangeHappens(forced: false) }"), 2)
        self.assertEqual(source.count("reloadOnFolderChangeHappens(forced: true)"), 1)
        self.assertIn("if PrefMgr.shared.shouldAutoReloadUserDataFiles || forced {", source)
        self.assertIn("if PrefMgr.shared.phraseEditorAutoReloadExternalModifications {", source)

    def test_final_retirement_and_brand_source(self):
        root = ROOT / "Packages/SengenCore/Tests/LibVanguardTests"
        self.assertFalse((root / "InputHandlerTests_POM.swift").exists())
        retained = (root / "SengenRetainedCompositionTests.swift").read_text()
        native = (root / "SengenNativeSelectionSafetyTests.swift").read_text()
        self.assertIn("testSengenConsolidationAtCursorEdge", retained)
        self.assertIn("uncommittedSplitSelectionAndCancellationLeaveNoMemory", native)
        self.assertIn("legacySuggestionCannotMutateExclusiveRoute", native)
        asset = ROOT / "Sources/SengenIME_macOS/Resources/Images.xcassets/AppIconFallback.imageset"
        self.assertFalse((asset / "AppIconFallback.heic").exists())
        self.assertTrue((asset / "AppIconFallback.png").is_file())
        self.assertIn("AppIconFallback.png", (asset / "Contents.json").read_text())
        trial = (ROOT / "Scripts/build-sengen-s8-trial.sh").read_text()
        self.assertIn("Resources/SengenBrand.png", trial)
        self.assertIn('AppIconFallback.imageset/AppIconFallback.png', trial)
        self.assertIn('prepare-sengen-dock-icon.py', trial)
        self.assertNotIn('/usr/bin/sips', BUILD.read_text())

    def test_retired_model_entries_are_removed(self):
        for path in ("Install-Sengen-MacBERT.command",
                     "Scripts/build-sengen-macbert-trial.sh",
                     "Scripts/build-sengen-diagnostics.sh",
                     "Scripts/build-sengen-p4-trial.sh",
                     "Scripts/build-sengen-collocation-trial.sh",
                     "Packages/SengenCore/Sources/Homa/Homa_MainComponents/Homa_SengenTopK.swift",
                     "Packages/SengenCore/Tests/HomaTests/HomaTests_SengenTopK.swift",
                     "Packages/SengenCore/Tests/HomaTests/HomaTests_SengenP0PathAudit.swift",
                     "Scripts/analyze-sengen-homa-p0.py",
                     "Packages/SengenCore/Sources/Homa/Homa_MainComponents/Homa_PathFinder.swift",
                     "Packages/SengenCore/Sources/SengenComposition/Operations/Composition_PathFinder.swift",
                     "Packages/SengenCore/Sources/SengenComposition/Operations/Composition_SengenTopK.swift",
                     "Packages/SengenCore/Tests/HomaTests/HomaTests_SengenAppendStability.swift",
                     "Packages/SengenCore/Tests/HomaTests/HomaTests_SengenSemanticRanking.swift"):
            self.assertFalse((ROOT / path).exists(), path)


class ModuleVersionTests(unittest.TestCase):
    def setUp(self):
        self.checker = ROOT / "Scripts/check-sengen-version.py"
        self.manifest = json.loads((ROOT / "ModuleVersions.json").read_text())
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.path = Path(self.temp.name) / "Info.plist"

    def verify(self, manifest, expected, *, strict=True):
        record = {"CFBundleShortVersionString": "2.2.0",
                  "CFBundleVersion": "21", "SengenStageVersion": "T1-Beta.2"}
        if manifest is not None:
            record["SengenModuleVersions"] = manifest
        self.path.write_bytes(plistlib.dumps(record))
        args = [sys.executable, str(self.checker), "--plist", str(self.path), "--require-t1"]
        if strict:
            args.append("--verify-module-versions")
        result = subprocess.run(args, capture_output=True, text=True)
        self.assertEqual(result.returncode, expected, result.stderr)

    def test_module_metadata_roundtrip(self):
        self.verify(self.manifest, 0)

    def test_missing_or_mismatched_module_metadata(self):
        self.verify(None, 1)
        for key, record in self.manifest["modules"].items():
            with self.subTest(module=key):
                changed = json.loads(json.dumps(self.manifest))
                changed["modules"][key]["version"] = "99.0.0"
                self.verify(changed, 1)
                changed["modules"][key] = {"version": record["version"], "contract": "99"}
                self.verify(changed, 1)

    def test_legacy_product_version_check_unchanged(self):
        self.verify(None, 0, strict=False)

    def test_manifest_validation_and_independent_version(self):
        # Test the actual CLI in a temporary source root; never edit the real registry.
        root = Path(self.temp.name) / "root"
        (root / "Scripts").mkdir(parents=True)
        checker = root / "Scripts/check-sengen-version.py"
        checker.write_bytes(self.checker.read_bytes())
        registry = root / "ModuleVersions.json"
        original = self.checker
        self.checker = checker
        try:
            changed = json.loads(json.dumps(self.manifest))
            changed["modules"]["chihane"]["version"] = "1.1.0"
            registry.write_text(json.dumps(changed))
            self.verify(changed, 0)
            self.verify(self.manifest, 1)
            for name in ("ext-dev-import", "ext-n-gram", "ext-gru"):
                extended = json.loads(json.dumps(changed))
                extended["modules"][name] = {"version": "1.0.0", "contract": "1"}
                registry.write_text(json.dumps(extended))
                self.verify(extended, 0)
                self.verify(changed, 1)
                registry.write_text(json.dumps(changed))
                self.verify(extended, 1)
            for name in ("extra", "ext-", "ext-INVALID", "ext-x--y", "ext-a/", "ext-a\n"):
                bad = json.loads(json.dumps(changed))
                bad["modules"][name] = {"version": "1.0.0", "contract": "1"}
                registry.write_text(json.dumps(bad))
                self.verify(bad, 1)
            for name in changed["modules"]:
                bad = json.loads(json.dumps(changed))
                del bad["modules"][name]
                registry.write_text(json.dumps(bad))
                self.verify(bad, 1)
            for invalid in ("{}", "[]", '{"schema":"sengen.modules.v1","schema":"sengen.modules.v1","modules":{}}'):
                registry.write_text(invalid)
                self.verify(changed, 1)
            for invalid in ("01.0.0", "1.0", "1.0.0-beta.1", "1.0.0\n", 1):
                bad = json.loads(json.dumps(changed))
                bad["modules"]["chihane"]["version"] = invalid
                registry.write_text(json.dumps(bad))
                self.verify(bad, 1)
            registry.write_text(" " * 16385)
            self.verify(changed, 1)
            registry.unlink()
            self.verify(changed, 1)
        finally:
            self.checker = original


if __name__ == "__main__":
    unittest.main()
