"""The terminal layer, which is the part that differs most between Linux and Windows.

These tests exist because that layer had no coverage at all while it was three
near-identical copies of the same Linux-only code. They pin the behaviour that
the Windows port has to reproduce: a program runs under a terminal, its output
comes back, it can be typed to, resized, interrupted, and stopped.

Everything here runs on whatever platform the suite runs on. Nothing mocks the
terminal, because a mocked terminal would have proved nothing about the thing
that was actually at risk.
"""
import os
import sys
import threading
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import crews_server as server  # noqa: E402


def _echo_command(text):
    """A one-shot command that prints `text`, spelled for the local platform."""
    if server.IS_WINDOWS:
        return ["cmd.exe", "/c", f"echo {text}"]
    return ["/bin/sh", "-c", f"echo {text}"]


def _sleep_command(seconds):
    if server.IS_WINDOWS:
        return ["cmd.exe", "/c", f"timeout /t {seconds} /nobreak"]
    return ["/bin/sh", "-c", f"sleep {seconds}"]


def _read_until(process, needle, timeout=10.0):
    """Collect output until `needle` shows up or time runs out."""
    deadline = time.monotonic() + timeout
    seen = ""
    while time.monotonic() < deadline:
        if process.read_ready(0.2):
            try:
                data = process.read(4096)
            except OSError:
                break
            if not data:
                break
            seen += data.decode("utf-8", errors="replace")
            if needle in seen:
                return seen
        elif process.poll() is not None:
            break
    return seen


class TerminalProcessTests(unittest.TestCase):
    def test_runs_a_program_and_reports_its_output(self):
        process = server.open_terminal_process(_echo_command("HELLO-TERMINAL"), cwd=".")
        try:
            seen = _read_until(process, "HELLO-TERMINAL")
            self.assertIn("HELLO-TERMINAL", seen)
        finally:
            process.close()

    def test_reports_the_exit_code(self):
        argv = (
            ["cmd.exe", "/c", "exit 7"]
            if server.IS_WINDOWS
            else ["/bin/sh", "-c", "exit 7"]
        )
        process = server.open_terminal_process(argv, cwd=".")
        try:
            process.wait(timeout=15)
            self.assertEqual(process.poll(), 7)
        finally:
            process.close()

    def test_still_running_reads_as_no_exit_code_yet(self):
        process = server.open_terminal_process(_sleep_command(30), cwd=".")
        try:
            self.assertIsNone(process.poll())
            self.assertTrue(process.is_alive())
        finally:
            process.kill()
            process.close()

    def test_typing_into_a_shell_comes_back_out(self):
        process = server.open_terminal_process(
            server.default_interactive_shell(), cwd="."
        )
        try:
            time.sleep(0.6)
            process.write(b"echo ROUND-TRIP-OK\n")
            seen = _read_until(process, "ROUND-TRIP-OK")
            self.assertIn("ROUND-TRIP-OK", seen)
        finally:
            process.kill()
            process.close()

    def test_read_ready_says_no_when_there_is_nothing_to_read(self):
        process = server.open_terminal_process(_sleep_command(30), cwd=".")
        try:
            # Drain whatever the shell says on startup, then it should go quiet.
            deadline = time.monotonic() + 2
            while time.monotonic() < deadline and process.read_ready(0.1):
                process.read(4096)
            self.assertFalse(process.read_ready(0.2))
        finally:
            process.kill()
            process.close()

    def test_resize_is_accepted_and_does_not_disturb_the_program(self):
        process = server.open_terminal_process(_sleep_command(30), cwd=".")
        try:
            process.resize(200, 60)
            process.resize(0, 0)          # nonsense values must be clamped, not crash
            process.resize(99999, 99999)
            self.assertTrue(process.is_alive())
        finally:
            process.kill()
            process.close()

    def test_kill_stops_a_long_running_program(self):
        process = server.open_terminal_process(_sleep_command(120), cwd=".")
        try:
            self.assertIsNone(process.poll())
            process.kill()
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline and process.poll() is None:
                time.sleep(0.05)
            self.assertIsNotNone(process.poll(), "the program was still running after kill")
        finally:
            process.close()

    def test_close_is_safe_to_call_twice(self):
        process = server.open_terminal_process(_echo_command("bye"), cwd=".")
        process.close()
        process.close()  # must not raise

    def test_writing_text_is_accepted_as_well_as_bytes(self):
        process = server.open_terminal_process(
            server.default_interactive_shell(), cwd="."
        )
        try:
            time.sleep(0.6)
            process.write("echo TEXT-ACCEPTED\n")   # str, not bytes
            seen = _read_until(process, "TEXT-ACCEPTED")
            self.assertIn("TEXT-ACCEPTED", seen)
        finally:
            process.kill()
            process.close()


class DefaultShellTests(unittest.TestCase):
    def test_returns_a_runnable_command_for_this_platform(self):
        argv = server.default_interactive_shell()
        self.assertTrue(argv, "no shell command produced")
        self.assertTrue(all(isinstance(part, str) for part in argv))

    def test_linux_uses_the_users_shell_when_one_is_set(self):
        if server.IS_WINDOWS:
            self.skipTest("Linux behaviour")
        argv = server.default_interactive_shell({"SHELL": "/bin/zsh"})
        self.assertEqual(argv[0], "/bin/zsh")
        self.assertIn("-i", argv)

    def test_linux_falls_back_when_no_shell_is_set(self):
        if server.IS_WINDOWS:
            self.skipTest("Linux behaviour")
        argv = server.default_interactive_shell({})
        self.assertEqual(argv[0], "/bin/bash")


class FileLockTests(unittest.TestCase):
    def test_second_holder_waits_until_the_first_lets_go(self):
        import tempfile

        path = os.path.join(tempfile.mkdtemp(), "lock-probe")
        first = os.open(path, os.O_RDWR | os.O_CREAT, 0o600)
        second = os.open(path, os.O_RDWR | os.O_CREAT, 0o600)
        order = []
        try:
            server.lock_file_exclusive(first)
            order.append("first-holds")

            def take_second():
                server.lock_file_exclusive(second)
                order.append("second-got-in")
                server.unlock_file(second)

            waiter = threading.Thread(target=take_second)
            waiter.start()
            time.sleep(0.5)
            # The second one must NOT be in while the first still holds it.
            self.assertEqual(order, ["first-holds"])
            server.unlock_file(first)
            waiter.join(timeout=10)
            self.assertEqual(order, ["first-holds", "second-got-in"])
        finally:
            for fd in (first, second):
                try:
                    os.close(fd)
                except OSError:
                    pass

    def test_unlocking_something_not_locked_does_not_raise(self):
        import tempfile

        path = os.path.join(tempfile.mkdtemp(), "unlock-probe")
        fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o600)
        try:
            server.unlock_file(fd)
        finally:
            os.close(fd)


class PlatformImportTests(unittest.TestCase):
    """The server must not import POSIX-only modules at the top level.

    On Windows those imports fail outright, which would stop the server before it
    could report anything useful. The platform flag and the adapters are what
    stand in their place.
    """

    def test_platform_flag_and_adapters_are_present(self):
        self.assertIsInstance(server.IS_WINDOWS, bool)
        for name in (
            "TerminalProcess",
            "open_terminal_process",
            "default_interactive_shell",
            "lock_file_exclusive",
            "unlock_file",
            "stop_process_tree",
            "interrupt_process_tree",
        ):
            self.assertTrue(hasattr(server, name), f"missing adapter: {name}")

    def test_posix_only_modules_are_absent_on_windows(self):
        if not server.IS_WINDOWS:
            self.skipTest("Windows behaviour")
        self.assertIsNone(server.pty)
        self.assertIsNone(server.fcntl)
        self.assertIsNone(server.termios)


if __name__ == "__main__":
    unittest.main()
