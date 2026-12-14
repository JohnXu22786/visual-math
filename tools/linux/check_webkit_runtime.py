#!/usr/bin/env python3
"""Smoke-check an extracted Linux runtime containing WebKitGTK 4.1.

The check starts MiniBrowser on a generated local page and verifies that the
page loads with this runtime's WebKitGTK library, web process, and network
process. It does not install or modify either package.
"""

from __future__ import annotations

import argparse
import ctypes
import math
import os
from pathlib import Path
import secrets
import shutil
import signal
import subprocess
import tempfile
import threading
import time


def require_before_deadline(deadline: float) -> None:
    if time.monotonic() >= deadline:
        raise TimeoutError("runtime smoke-check deadline expired")


def find_runtime(root: Path, deadline: float) -> tuple[Path, Path, Path, Path] | None:
    """Find matching runtime components sharing one install-tree layout."""
    def contained_files(name: str) -> list[Path]:
        files = []
        pending = [root]
        while pending:
            require_before_deadline(deadline)
            current = pending.pop()
            try:
                entries = os.scandir(current)
            except OSError:
                continue
            with entries:
                for entry in entries:
                    require_before_deadline(deadline)
                    try:
                        if entry.is_dir(follow_symlinks=False):
                            pending.append(Path(entry.path))
                        elif entry.name == name:
                            candidate = Path(entry.path)
                            resolved = candidate.resolve(strict=True)
                            if resolved.is_relative_to(root) and resolved.is_file():
                                files.append(candidate)
                    except (OSError, RuntimeError):
                        continue
        return files

    def matching(candidates: list[Path], parent: Path) -> Path | None:
        for candidate in candidates:
            require_before_deadline(deadline)
            if candidate.parent == parent:
                return candidate
        return None

    libraries = contained_files("libwebkit2gtk-4.1.so.0")
    web_processes = contained_files("WebKitWebProcess")
    network_processes = contained_files("WebKitNetworkProcess")
    browsers = contained_files("MiniBrowser")

    for web_process in web_processes:
        require_before_deadline(deadline)
        helper_dir = web_process.parent
        if helper_dir.name != "webkit2gtk-4.1":
            continue
        runtime_dir = helper_dir.parent
        library = matching(libraries, runtime_dir)
        network_process = matching(network_processes, helper_dir)
        browser = matching(browsers, helper_dir)
        require_before_deadline(deadline)
        if (
            library
            and network_process
            and browser
            and not library.samefile(web_process)
            and not library.samefile(network_process)
            and not library.samefile(browser)
            and not web_process.samefile(network_process)
            and not browser.samefile(web_process)
            and not browser.samefile(network_process)
            and all(
                os.access(candidate, os.X_OK)
                for candidate in (web_process, network_process, browser)
            )
        ):
            return library, web_process, network_process, browser
    return None


def is_process(pid: int, expected: Path, deadline: float | None = None) -> bool:
    """Match the actual executable file by device and inode."""
    if deadline is not None:
        require_before_deadline(deadline)
    try:
        expected_stat = expected.resolve().stat()
        process_stat = Path(f"/proc/{pid}/exe").stat()
        matched = (expected_stat.st_dev, expected_stat.st_ino) == (
            process_stat.st_dev,
            process_stat.st_ino,
        )
        if deadline is not None:
            require_before_deadline(deadline)
        return matched
    except OSError:
        return False


def maps_library(pid: int, library: Path, deadline: float | None = None) -> bool:
    if deadline is not None:
        require_before_deadline(deadline)
    try:
        stat = library.resolve().stat()
        device = f"{os.major(stat.st_dev):02x}:{os.minor(stat.st_dev):02x}"
        inode = str(stat.st_ino)
        with Path(f"/proc/{pid}/maps").open("rb") as mappings:
            for line in mappings:
                if deadline is not None:
                    require_before_deadline(deadline)
                fields = line.split()
                if (
                    len(fields) >= 5
                    and fields[3] == device.encode("ascii")
                    and fields[4] == inode.encode("ascii")
                ):
                    if deadline is not None:
                        require_before_deadline(deadline)
                    return True
    except OSError:
        return False
    return False


def display_environment(pid: int) -> dict[str, str]:
    """Use the launcher's display and Xauthority, including xvfb-run's child env."""
    try:
        entries = Path(f"/proc/{pid}/environ").read_bytes().split(b"\0")
    except OSError:
        return {}
    result = {}
    for entry in entries:
        key, separator, value = entry.partition(b"=")
        if separator and key in (b"DISPLAY", b"XAUTHORITY"):
            result[key.decode()] = value.decode(errors="replace")
    return result


def process_snapshot(deadline: float | None = None) -> tuple[dict[int, str], dict[int, list[int]]]:
    """Read PID start times and a parent index, bounded by an optional deadline."""
    start_times: dict[int, str] = {}
    children: dict[int, list[int]] = {}
    with os.scandir("/proc") as entries:
        for entry in entries:
            if deadline is not None:
                require_before_deadline(deadline)
            if not entry.name.isdigit():
                continue
            try:
                pid = int(entry.name)
                stat = Path(entry.path, "stat").read_bytes().decode(errors="replace")
                fields = stat[stat.rfind(")") + 1 :].split()
                ppid, start_time = int(fields[1]), fields[19]
                start_times[pid] = start_time
                children.setdefault(ppid, []).append(pid)
            except (OSError, ValueError, IndexError):
                continue
    return start_times, children


def descendants(
    root_pid: int, deadline: float | None = None
) -> list[tuple[int, str]]:
    """Return PID/start-time pairs for the launcher's current descendants."""
    start_times, children = process_snapshot(deadline)
    result: list[tuple[int, str]] = []
    if root_pid in start_times:
        result.append((root_pid, start_times[root_pid]))
    parents = [root_pid]
    while parents:
        if deadline is not None:
            require_before_deadline(deadline)
        parents = children_for(parents, children, deadline)
        for pid in parents:
            if deadline is not None:
                require_before_deadline(deadline)
            if pid in start_times:
                result.append((pid, start_times[pid]))
    return result


def children_for(
    parents: list[int],
    children: dict[int, list[int]],
    deadline: float | None = None,
) -> list[int]:
    result = []
    for parent in parents:
        if deadline is not None:
            require_before_deadline(deadline)
        for pid in children.get(parent, []):
            if deadline is not None:
                require_before_deadline(deadline)
            result.append(pid)
    return result


def process_tree(root_pid: int, deadline: float | None = None) -> list[tuple[int, str]]:
    return descendants(root_pid, deadline)


def direct_children(
    parent_pid: int, deadline: float | None = None
) -> set[tuple[int, str]]:
    start_times, children = process_snapshot(deadline)
    result = set()
    for pid in children.get(parent_pid, []):
        if deadline is not None:
            require_before_deadline(deadline)
        if pid in start_times:
            result.add((pid, start_times[pid]))
    return result


def enable_child_subreaper() -> bool:
    """Adopt orphaned probe descendants so session detachment cannot leak them."""
    libc = ctypes.CDLL(None, use_errno=True)
    return libc.prctl(36, 1, 0, 0, 0) == 0  # PR_SET_CHILD_SUBREAPER


def signal_if_same_process(pid: int, start_time: str, sig: int) -> None:
    """Avoid signaling a reused PID after a process exits."""
    try:
        stat = Path(f"/proc/{pid}/stat").read_bytes().decode(errors="replace")
        fields = stat[stat.rfind(")") + 1 :].split()
        if len(fields) > 19 and fields[19] == start_time and fields[0] != "Z":
            os.kill(pid, sig)
    except (OSError, ValueError):
        pass


def stop_process_group(
    process: subprocess.Popen,
    tracked_processes: list[tuple[int, str]] | None = None,
    original_children: set[tuple[int, str]] | None = None,
) -> bool:
    """Stop and reap the launcher, including survivors after its own exit."""
    cleanup_deadline = getattr(process, "_cleanup_deadline", None)
    if cleanup_deadline is None:
        cleanup_deadline = time.monotonic() + 6
        process._cleanup_deadline = cleanup_deadline
    scans_succeeded = True
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    try:
        tracked = set(process_tree(process.pid, cleanup_deadline))
    except TimeoutError:
        tracked = set()
        scans_succeeded = False
    tracked.update(tracked_processes or [])
    tracked = list(tracked)
    for pid, start_time in reversed(tracked):
        if time.monotonic() >= cleanup_deadline:
            scans_succeeded = False
            break
        if pid != process.pid:
            signal_if_same_process(pid, start_time, signal.SIGTERM)
    try:
        process.wait(timeout=min(3, max(0, cleanup_deadline - time.monotonic())))
    except subprocess.TimeoutExpired:
        pass
    for pid, start_time in reversed(tracked):
        if time.monotonic() >= cleanup_deadline:
            scans_succeeded = False
            break
        signal_if_same_process(pid, start_time, signal.SIGKILL)
    if original_children is not None:
        reap_deadline = min(time.monotonic() + 1, cleanup_deadline)
        while time.monotonic() < reap_deadline:
            try:
                adopted = direct_children(os.getpid(), cleanup_deadline) - original_children
            except TimeoutError:
                scans_succeeded = False
                break
            if not adopted:
                break
            for pid, start_time in adopted:
                if time.monotonic() >= cleanup_deadline:
                    scans_succeeded = False
                    break
                signal_if_same_process(pid, start_time, signal.SIGKILL)
                try:
                    os.waitpid(pid, os.WNOHANG)
                except ChildProcessError:
                    pass
            remaining = cleanup_deadline - time.monotonic()
            if remaining <= 0:
                scans_succeeded = False
                break
            time.sleep(min(0.01, remaining))
    try:
        os.killpg(process.pid, 0)
    except ProcessLookupError:
        pass
    else:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    if process.poll() is None:
        try:
            process.wait(timeout=min(1, max(0, cleanup_deadline - time.monotonic())))
        except subprocess.TimeoutExpired:
            return False
    try:
        os.killpg(process.pid, 0)
        group_alive = True
    except ProcessLookupError:
        group_alive = False
    try:
        if original_children is None:
            adopted_alive = False
        elif time.monotonic() >= cleanup_deadline:
            adopted_alive = True
            scans_succeeded = False
        else:
            adopted_alive = bool(
                direct_children(os.getpid(), cleanup_deadline) - original_children
            )
    except TimeoutError:
        adopted_alive = True
        scans_succeeded = False
    return process.poll() is not None and not group_alive and not adopted_alive and scans_succeeded


def inspect_x_windows(
    env: dict[str, str], deadline: float, title_marker: bytes
) -> tuple[bool, bool, bool, bool]:
    """Run xwininfo with bounded output capture and terminate timed-out children."""
    if time.monotonic() >= deadline:
        return False, True, True, False
    try:
        original_children = direct_children(os.getpid(), deadline)
    except TimeoutError:
        return False, True, True, False
    if time.monotonic() >= deadline:
        return False, True, True, False
    output: list[str] = []
    title_found = threading.Event()
    probe = subprocess.Popen(
        ["xwininfo", "-root", "-tree"],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env=env,
        start_new_session=True,
    )
    assert probe.stdout is not None
    try:
        reader = threading.Thread(
            target=drain_output,
            args=(probe.stdout, output),
            kwargs={"marker": title_marker, "marker_found": title_found},
            daemon=True,
        )
        reader.start()
    except BaseException:
        stop_process_group(probe, original_children=original_children)
        raise
    try:
        tracked: set[tuple[int, str]] = set()
        snapshot_timed_out = False
        while probe.poll() is None and time.monotonic() < deadline:
            try:
                tracked.update(process_tree(probe.pid, deadline))
            except TimeoutError:
                snapshot_timed_out = True
                break
            time.sleep(min(0.05, max(0, deadline - time.monotonic())))
        timed_out = snapshot_timed_out or probe.poll() is None
        cleanup_ok = True
        if timed_out:
            cleanup_ok = stop_process_group(probe, list(tracked), original_children)
        else:
            probe.wait()
            reader.join(timeout=0.1)
            if reader.is_alive():
                cleanup_ok = stop_process_group(probe, list(tracked), original_children)
                timed_out = True
        reader.join(timeout=1)
        if reader.is_alive():
            cleanup_ok = False
        succeeded = probe.returncode == 0
        return title_found.is_set(), timed_out, cleanup_ok, succeeded
    except BaseException:
        stop_process_group(probe, original_children=original_children)
        raise


def positive_finite_timeout(value: str) -> float:
    try:
        timeout = float(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError("timeout must be a number") from error
    if not math.isfinite(timeout) or timeout <= 0:
        raise argparse.ArgumentTypeError("timeout must be finite and greater than zero")
    return timeout


def drain_output(
    stream,
    result: list[str],
    limit: int = 64 * 1024,
    marker: bytes = b"",
    marker_found: threading.Event | None = None,
) -> None:
    """Drain a child pipe, retaining a prefix and searching the full stream."""
    retained = bytearray()
    overlap = b""
    while True:
        chunk = stream.read(8192)
        if not chunk:
            break
        if marker and marker_found is not None and marker in overlap + chunk:
            marker_found.set()
        overlap = (overlap + chunk)[-(len(marker) - 1) :] if marker else b""
        if len(retained) < limit:
            retained.extend(chunk[: limit - len(retained)])
    result.append(bytes(retained).decode(errors="replace"))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "runtime_root",
        type=Path,
        help="root of an extracted AppDir or the Flatpak /usr tree",
    )
    parser.add_argument(
        "--timeout",
        type=positive_finite_timeout,
        default=15,
        help="seconds to wait for the page and both helpers (default: 15)",
    )
    parser.add_argument(
        "--no-xvfb",
        action="store_true",
        help="use the current display instead of starting xvfb-run (for Flatpak)",
    )
    parser.add_argument(
        "--preserve-library-path",
        action="store_true",
        help="keep LD_LIBRARY_PATH order for testing a system runtime with an application environment",
    )
    args = parser.parse_args()
    deadline = time.monotonic() + args.timeout
    root = args.runtime_root.resolve()
    if not root.is_dir():
        parser.error(f"runtime root is not a directory: {root}")

    try:
        runtime = find_runtime(root, deadline)
    except TimeoutError:
        print("FAIL: timeout expired during runtime discovery")
        return 1
    if runtime is None:
        print("FAIL: no matching WebKitGTK 4.1 library, helper pair, and MiniBrowser were found")
        print("The components must use the expected WebKitGTK 4.1 install-tree layout.")
        return 1

    library, web_process, network_process, browser = runtime
    missing_executables = [
        str(path)
        for path in (web_process, network_process, browser)
        if not os.access(path, os.X_OK)
    ]
    if missing_executables:
        print("FAIL: runtime files are not executable: " + ", ".join(missing_executables))
        return 1

    env = os.environ.copy()
    if not args.preserve_library_path:
        library_dirs = [library.parent]
        for relative in (
            "lib",
            "lib64",
            "lib/x86_64-linux-gnu",
            "usr/lib",
            "usr/lib64",
            "usr/lib/x86_64-linux-gnu",
        ):
            candidate = root / relative
            if candidate.is_dir() and candidate not in library_dirs:
                library_dirs.append(candidate)
        library_path = [str(path) for path in library_dirs]
        if env.get("LD_LIBRARY_PATH"):
            library_path.append(env["LD_LIBRARY_PATH"])
        env["LD_LIBRARY_PATH"] = os.pathsep.join(library_path)
    env["WEBKIT_EXEC_PATH"] = str(web_process.parent)
    # Page-title verification uses X11; xvfb-run must therefore own the GTK window.
    env["GDK_BACKEND"] = "x11"
    share = root / "usr/share"
    if share.is_dir():
        env["XDG_DATA_DIRS"] = os.pathsep.join(
            [str(share), env.get("XDG_DATA_DIRS", "/usr/local/share:/usr/share")]
        )

    xvfb_run = shutil.which("xvfb-run")
    if shutil.which("xwininfo") is None:
        print("FAIL: xwininfo is required to verify the local page title")
        return 2
    if not args.no_xvfb and xvfb_run is None:
        print("FAIL: xvfb-run is required to run this graphical smoke check")
        return 2
    if not enable_child_subreaper():
        print("FAIL: this Linux runtime does not allow child subreaper setup")
        return 2

    with tempfile.TemporaryDirectory(prefix="webkit-offline-smoke-") as temp:
        title = f"vm-runtime-smoke-{secrets.token_hex(8)}"
        page = Path(temp) / "offline.html"
        page.write_text(
            f"<!doctype html><meta charset='utf-8'><title>{title}</title>"
            "<p>Offline WebKitGTK runtime smoke check</p>",
            encoding="utf-8",
        )
        command = [xvfb_run, "-a"] if xvfb_run and not args.no_xvfb else []
        command.extend([str(browser), page.as_uri()])
        if time.monotonic() >= deadline:
            print("FAIL: timeout expired before WebKit launcher started")
            return 1
        try:
            original_children = direct_children(os.getpid(), deadline)
        except TimeoutError:
            print("FAIL: timeout expired while preparing WebKit launcher")
            return 1
        if time.monotonic() >= deadline:
            print("FAIL: timeout expired before WebKit launcher started")
            return 1
        diagnostics: list[str] = []
        try:
            process = subprocess.Popen(
                command,
                env=env,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.PIPE,
                start_new_session=True,
            )
        except OSError as error:
            print(f"FAIL: could not start WebKit smoke launcher: {error}")
            return 1
        assert process.stderr is not None
        try:
            reader = threading.Thread(
                target=drain_output,
                args=(process.stderr, diagnostics),
                daemon=True,
            )
            reader.start()
        except BaseException:
            if not stop_process_group(process, original_children=original_children):
                print("FAIL: WebKit launcher did not stop after SIGKILL")
                raise SystemExit(1)
            print("FAIL: could not start WebKit diagnostics reader")
            return 1
        launcher_stopped = False
        passed = False
        try:
            if time.monotonic() >= deadline:
                launcher_stopped = stop_process_group(
                    process,
                    original_children=original_children,
                )
                reader.join(timeout=1)
                if not launcher_stopped:
                    print("FAIL: WebKit launcher did not stop after SIGKILL")
                    return 1
                if reader.is_alive():
                    print("FAIL: WebKit launcher diagnostics stream did not close")
                    return 1
                print("FAIL: timeout expired during WebKit launcher startup")
                return 1
            while time.monotonic() < deadline and process.poll() is None:
                try:
                    launched = descendants(process.pid, deadline)
                except TimeoutError:
                    break
                browser_pids = []
                try:
                    for pid, _ in launched:
                        require_before_deadline(deadline)
                        if is_process(pid, browser, deadline) and maps_library(
                            pid, library, deadline
                        ):
                            browser_pids.append(pid)
                except TimeoutError:
                    break
                page_loaded = False
                page_browser_pids: set[int] = set()
                probe_deadline_expired = False
                for browser_pid in browser_pids:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        break
                    display_env = os.environ.copy()
                    display_env.update(display_environment(browser_pid))
                    try:
                        page_title_found, probe_timed_out, probe_cleanup_ok, probe_succeeded = (
                            inspect_x_windows(display_env, deadline, title.encode("ascii"))
                        )
                    except OSError:
                        break
                    if probe_timed_out:
                        if not probe_cleanup_ok:
                            print("FAIL: xwininfo process group did not stop after SIGKILL")
                        probe_deadline_expired = True
                        break
                    if probe_succeeded and page_title_found and time.monotonic() < deadline:
                        page_loaded = True
                        page_browser_pids.add(browser_pid)
                        break
                if probe_deadline_expired or time.monotonic() >= deadline:
                    break
                web_pids = []
                network_pids = []
                try:
                    for pid, _ in launched:
                        require_before_deadline(deadline)
                        if is_process(pid, web_process, deadline):
                            web_pids.append(pid)
                        if is_process(pid, network_process, deadline):
                            network_pids.append(pid)
                    distinct_helpers_running = False
                    for web_pid in web_pids:
                        require_before_deadline(deadline)
                        if web_pid in page_browser_pids:
                            continue
                        for network_pid in network_pids:
                            require_before_deadline(deadline)
                            if network_pid != web_pid and network_pid not in page_browser_pids:
                                distinct_helpers_running = True
                                break
                        if distinct_helpers_running:
                            break
                except TimeoutError:
                    break
                if (
                    browser_pids
                    and page_loaded
                    and distinct_helpers_running
                    and time.monotonic() < deadline
                ):
                    passed = True
                    break
                remaining = deadline - time.monotonic()
                if remaining > 0:
                    time.sleep(min(0.2, remaining))

            if not launcher_stopped:
                launcher_stopped = stop_process_group(
                    process,
                    original_children=original_children,
                )
            if not launcher_stopped:
                print("FAIL: WebKit launcher did not stop after SIGKILL")
                return 1
            reader.join(timeout=1)
            if reader.is_alive():
                print("FAIL: WebKit launcher diagnostics stream did not close")
                return 1
            if passed:
                print("PASS: offline page loaded with its WebKitGTK library and both helpers")
                print(f"WebKitGTK: {library}")
                print(f"Web process: {web_process}")
                print(f"Network process: {network_process}")
                return 0
            stderr = diagnostics[0] if diagnostics else ""
            print("FAIL: local page did not load with both WebKit helper processes")
            if stderr.strip():
                print(stderr.strip())
            return 1
        finally:
            if not launcher_stopped and not stop_process_group(
                process,
                original_children=original_children,
            ):
                print("FAIL: WebKit launcher did not stop after SIGKILL")
                raise SystemExit(1)
            reader.join(timeout=1)
            if reader.is_alive():
                print("FAIL: WebKit launcher diagnostics stream did not close")
                raise SystemExit(1)


if __name__ == "__main__":
    raise SystemExit(main())
