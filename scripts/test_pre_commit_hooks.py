"""Tests for scripts/pre_commit_hooks.py. Usage: python scripts/test_pre_commit_hooks.py"""

import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))

import pre_commit_hooks


class ResolveToolTests(unittest.TestCase):
    def test_explicit_env_var_takes_precedence(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake_bin = Path(tmp) / "dotnet.exe"
            fake_bin.write_text("", encoding="utf-8")
            path, err = pre_commit_hooks.resolve_tool(
                "dotnet",
                env={"COMMAND_DOTNET_BIN": str(fake_bin), "PATH": ""},
                is_windows=True,
            )
            self.assertEqual(path, str(fake_bin))
            self.assertIsNone(err)

    def test_invalid_explicit_env_var_reports_clear_error(self):
        path, err = pre_commit_hooks.resolve_tool(
            "flutter",
            env={"COMMAND_FLUTTER_BIN": "/nonexistent/flutter", "PATH": ""},
            is_windows=False,
        )
        self.assertIsNone(path)
        self.assertIsNotNone(err)
        self.assertIn("COMMAND_FLUTTER_BIN", err)

    def test_dotnet_root_discovers_windows_executable(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake_bin = Path(tmp) / "dotnet.exe"
            fake_bin.write_text("", encoding="utf-8")
            path, err = pre_commit_hooks.resolve_tool(
                "dotnet",
                env={"DOTNET_ROOT": tmp, "PATH": ""},
                is_windows=True,
            )
            self.assertEqual(path, str(fake_bin))
            self.assertIsNone(err)

    def test_flutter_root_discovers_flutter_and_dart(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            flutter_bin = bin_dir / "flutter.bat"
            dart_bin = bin_dir / "dart.bat"
            flutter_bin.write_text("", encoding="utf-8")
            dart_bin.write_text("", encoding="utf-8")

            f_path, f_err = pre_commit_hooks.resolve_tool(
                "flutter",
                env={"FLUTTER_ROOT": tmp, "PATH": ""},
                is_windows=True,
            )
            d_path, d_err = pre_commit_hooks.resolve_tool(
                "dart",
                env={"FLUTTER_ROOT": tmp, "PATH": ""},
                is_windows=True,
            )
            self.assertEqual(f_path, str(flutter_bin))
            self.assertIsNone(f_err)
            self.assertEqual(d_path, str(dart_bin))
            self.assertIsNone(d_err)

    def test_dart_uses_command_flutter_bin_sibling(self):
        with tempfile.TemporaryDirectory() as tmp:
            flutter_bin = Path(tmp) / "flutter.bat"
            dart_bin = Path(tmp) / "dart.bat"
            flutter_bin.write_text("", encoding="utf-8")
            dart_bin.write_text("", encoding="utf-8")

            path, err = pre_commit_hooks.resolve_tool(
                "dart",
                env={"COMMAND_FLUTTER_BIN": str(flutter_bin), "PATH": ""},
                is_windows=True,
            )
            self.assertEqual(path, str(dart_bin))
            self.assertIsNone(err)

    def test_missing_sdk_returns_actionable_instructions(self):
        for tool, expected_var in [
            ("dotnet", "DOTNET_ROOT"),
            ("dart", "FLUTTER_ROOT"),
            ("flutter", "FLUTTER_ROOT"),
        ]:
            with self.subTest(tool=tool):
                path, err = pre_commit_hooks.resolve_tool(
                    tool,
                    env={"PATH": ""},
                    is_windows=False,
                )
                self.assertIsNone(path)
                self.assertIsNotNone(err)
                self.assertIn("PATH", err)
                self.assertIn(expected_var, err)


class HookExecutionTests(unittest.TestCase):
    def test_dotnet_format_sets_enable_windows_targeting_and_propagates_exit(self):
        fake_result = mock.Mock(returncode=2)
        with (
            mock.patch.object(
                pre_commit_hooks, "resolve_tool", return_value=("/usr/bin/dotnet", None)
            ),
            mock.patch.object(
                pre_commit_hooks.subprocess, "run", return_value=fake_result
            ) as run_mock,
        ):
            rc = pre_commit_hooks.run_dotnet_format()
            self.assertEqual(rc, 2)
            args, kwargs = run_mock.call_args
            self.assertEqual(
                args[0],
                ["/usr/bin/dotnet", "format", "Command.sln", "--verify-no-changes"],
            )
            self.assertEqual(kwargs["env"]["EnableWindowsTargeting"], "true")

    def test_dart_format_passes_strict_flags_and_files(self):
        fake_result = mock.Mock(returncode=1)
        with (
            mock.patch.object(
                pre_commit_hooks, "resolve_tool", return_value=("/usr/bin/dart", None)
            ),
            mock.patch.object(
                pre_commit_hooks.subprocess, "run", return_value=fake_result
            ) as run_mock,
        ):
            rc = pre_commit_hooks.run_dart_format(["app/lib/main.dart"])
            self.assertEqual(rc, 1)
            self.assertEqual(
                run_mock.call_args.args[0],
                [
                    "/usr/bin/dart",
                    "format",
                    "--output=none",
                    "--set-exit-if-changed",
                    "app/lib/main.dart",
                ],
            )

    def test_flutter_analyze_runs_in_app_directory(self):
        fake_result = mock.Mock(returncode=0)
        with (
            mock.patch.object(
                pre_commit_hooks,
                "resolve_tool",
                return_value=("/usr/bin/flutter", None),
            ),
            mock.patch.object(
                pre_commit_hooks.subprocess, "run", return_value=fake_result
            ) as run_mock,
        ):
            rc = pre_commit_hooks.run_flutter_analyze()
            self.assertEqual(rc, 0)
            self.assertEqual(
                run_mock.call_args.args[0], ["/usr/bin/flutter", "analyze"]
            )
            self.assertEqual(
                run_mock.call_args.kwargs["cwd"], pre_commit_hooks.REPO_ROOT / "app"
            )


if __name__ == "__main__":
    unittest.main()
