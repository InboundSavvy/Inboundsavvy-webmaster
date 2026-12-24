"""Run a command with a terminal of its own, or with none. Used by run.sh.

terminal.py type TOKEN COMMAND...  gives COMMAND a new terminal, types TOKEN
                                   when it asks for one, prints what it showed
terminal.py none COMMAND...        runs COMMAND with no controlling terminal

Either way the terminal the suite was started from is out of reach, so an
installer that opens /dev/tty can never stop and wait for the developer.
Exits with the command's own exit code; 124 when it hangs.
"""

import os
import pty
import select
import signal
import subprocess
import sys
import termios
import time

TIMEOUT_S = 60
PROMPT = b"(input hidden): "


def echo_is_off(terminal: int) -> bool:
    return not termios.tcgetattr(terminal)[3] & termios.ECHO


def run_in_terminal(token: str, command: list[str]) -> int:
    pid, terminal = pty.fork()
    if pid == 0:
        os.execvp(command[0], command)
    shown = b""
    typed = False
    deadline = time.monotonic() + TIMEOUT_S
    while True:
        if not select.select([terminal], [], [], max(0, deadline - time.monotonic()))[0]:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)
            sys.stdout.buffer.write(shown)
            print("\nterminal.py: timed out")
            return 124
        try:
            chunk = os.read(terminal, 4096)
        except OSError:  # Linux reports the closed terminal as an error
            chunk = b""
        if not chunk:
            break
        shown += chunk
        if PROMPT in shown and not typed:
            # A person types after the prompt has settled; typing sooner would
            # race with the installer turning the echo off.
            settle = time.monotonic() + 2
            while not echo_is_off(terminal) and time.monotonic() < settle:
                time.sleep(0.02)
            time.sleep(0.3)
            os.write(terminal, token.encode() + b"\n")
            typed = True
    sys.stdout.buffer.write(shown)
    return os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])


def run_without_terminal(command: list[str]) -> int:
    try:
        return subprocess.run(command, start_new_session=True, timeout=TIMEOUT_S).returncode
    except subprocess.TimeoutExpired:
        print("terminal.py: timed out")
        return 124


if __name__ == "__main__":
    if sys.argv[1] == "type":
        sys.exit(run_in_terminal(sys.argv[2], sys.argv[3:]))
    sys.exit(run_without_terminal(sys.argv[2:]))
