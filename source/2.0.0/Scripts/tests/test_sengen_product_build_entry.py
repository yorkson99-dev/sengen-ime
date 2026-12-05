"""S9.1 product entry guard tests; no macOS build or installation."""
import os
from pathlib import Path
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / "Scripts/build-sengen-local.sh"
PREPARE = ROOT / "Scripts/prepare-sengen-test.sh"


class ProductBuildEntry(unittest.TestCase):
    def test_shell_syntax(self):
        for script in (BUILD, PREPARE, ROOT / "Scripts/build-sengen-s8-trial.sh"):
            subprocess.run(["bash", "-n", str(script)], check=True)

    def test_signed_and_invalid_modes_fail_before_build(self):
        env = os.environ.copy()
        for key in ("SENGEN_S8_TRIAL_BUILD", "SENGEN_BUILD_CHANNEL"):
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
            self.assertIn("SENGEN_S8_TRIAL_BUILD=1", line)
            self.assertIn("-DSENGEN_S8_TRIAL", line)
            self.assertIn("-DSENGEN_YUKIBA_EXCLUSIVE_BUILD", line)
            self.assertIn("/.build/s9-product-tests", line)
        self.assertIn("Sengen|exclusive|YukibaLocalMemoryScope", commands[0])
        self.assertNotIn("--skip", commands[0])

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

    def test_retired_web_config_assistant_has_no_tracked_sources(self):
        # The old local directory may survive an upgrade as ignored build
        # output; check tracked paths rather than deleting local files.
        result = subprocess.run(["git", "ls-files", "--", "ValueAdd/WebConfigAssistant/"],
                                cwd=ROOT, capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), "")
        for path in ("Plugins/BundleApps/plugin.swift",
                     "vChewing.xcodeproj/project.pbxproj"):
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
                     "Plugins/BundleApps/plugin.swift",
                     "vChewing.xcodeproj/project.pbxproj"):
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
        base = ROOT / "Packages/vChewing_MainAssembly4Darwin"
        source = base / "Sources/MainAssembly4Darwin"
        for path in (base / "Package.swift", base / "Package@swift-5.10.swift",
                     source / "_ModuleReexport.swift",
                     ROOT / "vChewing.xcodeproj/project.pbxproj"):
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
                 "Sources/vChewingIME_macOS/Resources/Images.xcassets/AboutBanner.imageset/",
                 "Sources/vChewingIME_macOS/Resources/Images.xcassets/PrefBanner.imageset/",
                 "Sources/vChewingIME_macOS/Resources/Images.xcassets/PrefToolbar-*")
        result = subprocess.run(["git", "ls-files", "--", *paths], cwd=ROOT,
                                capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), "")
        for script in (BUILD, ROOT / "Scripts/build-sengen-s8-trial.sh"):
            self.assertNotIn("generate-sengen-icons.swift", script.read_text())
        self.assertNotIn("Update-Info.plist", (ROOT / "BuildVersionSpecifier.swift").read_text())
        import hashlib
        import struct
        icons = ROOT / "Sources/vChewingIME_macOS/Resources/MenuIcons"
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
                 "Packages/vChewing_OSNeutral_LibVanguard/Tests/LibVanguardTests/SessionTests_SengenP0Replay.swift",
                 "Packages/vChewing_OSNeutral_LibVanguard/Tests/LibVanguardTests/SessionTests_SengenP2Corpus.swift")
        result = subprocess.run(["git", "ls-files", "--", *paths], cwd=ROOT,
                                capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), "")
        session = ROOT / "Packages/vChewing_OSNeutral_LibVanguard/Sources/LibVanguard/Session"
        self.assertNotIn("public var checkUpdate:", (session / "SessionHost.swift").read_text())
        self.assertNotIn("host.checkUpdate(", (session / "SessionProtocol.swift").read_text())
        self.assertNotIn("HISTORICAL_TESTS", (ROOT / "Makefile").read_text())
        for path in (ROOT / ".github/workflows").glob("*.yml"):
            source = path.read_text()
            self.assertIn("on:\n  workflow_dispatch:\n", source, str(path))
            for trigger in ("  push:", "  pull_request:", "  schedule:", "  pull_request_target:"):
                self.assertNotIn("\n" + trigger, source, str(path))

    def test_final_retirement_and_brand_source(self):
        root = ROOT / "Packages/vChewing_OSNeutral_LibVanguard/Tests/LibVanguardTests"
        self.assertFalse((root / "InputHandlerTests_POM.swift").exists())
        retained = (root / "SengenRetainedCompositionTests.swift").read_text()
        native = (root / "SengenNativeSelectionSafetyTests.swift").read_text()
        self.assertIn("testSengenConsolidationAtCursorEdge", retained)
        self.assertIn("uncommittedSplitSelectionAndCancellationLeaveNoMemory", native)
        self.assertIn("legacySuggestionCannotMutateExclusiveRoute", native)
        asset = ROOT / "Sources/vChewingIME_macOS/Resources/Images.xcassets/AppIconFallback.imageset"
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
                     "Packages/vChewing_OSNeutral_LibVanguard/Sources/Homa/Homa_MainComponents/Homa_SengenTopK.swift",
                     "Packages/vChewing_OSNeutral_LibVanguard/Tests/HomaTests/HomaTests_SengenTopK.swift",
                     "Packages/vChewing_OSNeutral_LibVanguard/Tests/HomaTests/HomaTests_SengenP0PathAudit.swift",
                     "Scripts/analyze-sengen-homa-p0.py",
                     "Packages/vChewing_OSNeutral_LibVanguard/Sources/Homa/Homa_MainComponents/Homa_PathFinder.swift",
                     "Packages/vChewing_OSNeutral_LibVanguard/Tests/HomaTests/HomaTests_SengenAppendStability.swift",
                     "Packages/vChewing_OSNeutral_LibVanguard/Tests/HomaTests/HomaTests_SengenSemanticRanking.swift"):
            self.assertFalse((ROOT / path).exists(), path)


if __name__ == "__main__":
    unittest.main()
