"""Cross-platform runner for local SDK pre-commit and pre-push hooks.

Discovers ``dotnet``, ``dart``, and ``flutter`` from documented environment
variables or ``PATH`` (never hardcoded machine-specific paths), runs each gate
in strict mode, and propagates non-zero exit codes.

Supported environment variables:
  - ``COMMAND_DOTNET_BIN`` / ``DOTNET_ROOT``
  - ``COMMAND_DART_BIN`` / ``COMMAND_FLUTTER_BIN`` / ``FLUTTER_ROOT``
"""

import os
import shutil
import subprocess
import sys
from collections.abc import Mapping
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent


def _candidate_names(tool: str, is_windows: bool) -> tuple[str, ...]:
    if not is_windows:
        return (tool,)
    if tool in ("flutter", "dart"):
        return (f"{tool}.bat", f"{tool}.exe", f"{tool}.cmd", tool)
    return (f"{tool}.exe", f"{tool}.cmd", f"{tool}.bat", tool)


def _find_in_dir(directory: Path, tool: str, is_windows: bool) -> str | None:
    for name in _candidate_names(tool, is_windows):
        candidate = directory / name
        if candidate.is_file():
            return str(candidate)
    return None


def _missing_sdk_message(tool: str, env_hint: str, install_hint: str) -> str:
    return (
        f"Error: '{tool}' executable not found on PATH.\n"
        f"To fix this locally without editing tracked config files:\n"
        f"  1. Add '{tool}' to your PATH, or\n"
        f"  2. Set {env_hint} to point to your local SDK.\n"
        f"  ({install_hint})"
    )


def resolve_tool(
    tool: str,
    *,
    env: Mapping[str, str] | None = None,
    is_windows: bool | None = None,
) -> tuple[str | None, str | None]:
    """Return ``(executable_path, error_message)`` for ``dotnet``, ``dart``, or ``flutter``."""
    env_map = os.environ if env is None else env
    windows = (os.name == "nt") if is_windows is None else is_windows

    explicit_var = f"COMMAND_{tool.upper()}_BIN"
    explicit = env_map.get(explicit_var, "").strip()
    if explicit:
        path = Path(explicit)
        if path.is_file():
            return str(path), None
        return (
            None,
            f"Error: {explicit_var} is set to '{explicit}', but that file does not exist.",
        )

    if tool == "dotnet":
        dotnet_root = env_map.get("DOTNET_ROOT", "").strip()
        if dotnet_root:
            found = _find_in_dir(Path(dotnet_root), "dotnet", windows)
            if found:
                return found, None
        found = shutil.which("dotnet", path=env_map.get("PATH"))
        if found:
            return found, None
        return (
            None,
            _missing_sdk_message(
                "dotnet",
                "COMMAND_DOTNET_BIN (path to dotnet) or DOTNET_ROOT (SDK directory)",
                "Requires .NET 8 SDK: https://dotnet.microsoft.com/download/dotnet/8.0",
            ),
        )

    if tool in ("dart", "flutter"):
        if tool == "dart":
            flutter_bin = env_map.get("COMMAND_FLUTTER_BIN", "").strip()
            if flutter_bin:
                found = _find_in_dir(Path(flutter_bin).parent, "dart", windows)
                if found:
                    return found, None

        flutter_root = env_map.get("FLUTTER_ROOT", "").strip()
        if flutter_root:
            found = _find_in_dir(Path(flutter_root) / "bin", tool, windows)
            if found:
                return found, None

        found = shutil.which(tool, path=env_map.get("PATH"))
        if found:
            return found, None

        hint = (
            "COMMAND_DART_BIN, COMMAND_FLUTTER_BIN, or FLUTTER_ROOT"
            if tool == "dart"
            else "COMMAND_FLUTTER_BIN or FLUTTER_ROOT"
        )
        return (
            None,
            _missing_sdk_message(
                tool,
                hint,
                "Requires Flutter SDK (includes Dart): https://docs.flutter.dev/get-started/install",
            ),
        )

    return None, f"Error: unsupported tool '{tool}'."


def run_dotnet_format() -> int:
    dotnet, err = resolve_tool("dotnet")
    if err or dotnet is None:
        print(err, file=sys.stderr)
        return 1

    env = os.environ.copy()
    env.setdefault("EnableWindowsTargeting", "true")
    result = subprocess.run(
        [dotnet, "format", "Command.sln", "--verify-no-changes"],
        cwd=REPO_ROOT,
        env=env,
        check=False,
    )
    return result.returncode


def run_dart_format(files: list[str]) -> int:
    dart, err = resolve_tool("dart")
    if err or dart is None:
        print(err, file=sys.stderr)
        return 1

    targets = files or ["app/lib", "app/test"]
    result = subprocess.run(
        [dart, "format", "--output=none", "--set-exit-if-changed", *targets],
        cwd=REPO_ROOT,
        check=False,
    )
    return result.returncode


def run_flutter_analyze() -> int:
    flutter, err = resolve_tool("flutter")
    if err or flutter is None:
        print(err, file=sys.stderr)
        return 1

    result = subprocess.run(
        [flutter, "analyze"],
        cwd=REPO_ROOT / "app",
        check=False,
    )
    return result.returncode


def main(argv: list[str]) -> int:
    if not argv:
        print(
            "Usage: python scripts/pre_commit_hooks.py "
            "<dotnet-format|dart-format|flutter-analyze> [files...]",
            file=sys.stderr,
        )
        return 2

    command, *args = argv
    if command == "dotnet-format":
        return run_dotnet_format()
    if command == "dart-format":
        return run_dart_format(args)
    if command == "flutter-analyze":
        return run_flutter_analyze()

    print(f"Error: unknown hook command '{command}'.", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
