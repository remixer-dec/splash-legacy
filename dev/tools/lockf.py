"""The part of lockf(1) the Makefiles use, where macOS has no /usr/bin/lockf
(macOS 14): run a command holding an exclusive lock on a file, the file kept
afterwards.

    lockf.py [-s] [-k] [-t 0] FILE COMMAND [ARGUMENT ...]

-t 0 gives up at once, exiting 75 (EX_TEMPFAIL), where another holds the
lock; without it the lock is waited for. -s and -k are accepted: this one is
always silent and always keeps the file.
"""

import fcntl
import subprocess
import sys

EX_TEMPFAIL = 75


def main(argv):
    wait = True
    while argv and argv[0].startswith("-"):
        flag = argv.pop(0)
        if flag == "-t":
            wait = float(argv.pop(0)) > 0
        elif flag not in ("-s", "-k"):
            print(f"lockf.py: unknown option {flag}", file=sys.stderr)
            return 64
    if len(argv) < 2:
        print("usage: lockf.py [-s] [-k] [-t 0] FILE COMMAND [ARGUMENT ...]", file=sys.stderr)
        return 64
    path, command = argv[0], argv[1:]
    with open(path, "a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | (0 if wait else fcntl.LOCK_NB))
        except BlockingIOError:
            return EX_TEMPFAIL
        return subprocess.call(command)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
