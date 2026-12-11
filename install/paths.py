"""Immutable program files and writable per-user data, for source or release."""

import os
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PACKAGED = (ROOT / "release.json").is_file()


def data_directory(value):
    """The data directory SPLASH_DATA_DIR's `value` names, ~ and ~USER
    expanded; None for no value. A relative one, or one of a user who has no
    home, is refused: the models and the thinking key would move with each
    program's working directory."""
    if not value:
        return None
    path = Path(os.path.expanduser(value))
    if not path.is_absolute():
        raise SystemExit(
            f"error: SPLASH_DATA_DIR must be an absolute path, not {value!r}"
        )
    return path


_NAMED = data_directory(os.environ.get("SPLASH_DATA_DIR"))
_SUPPORT = Path.home() / "Library/Application Support/Splash"
# The user's data, the thinking key and the models: the directory
# SPLASH_DATA_DIR names, else Application Support, where a source checkout
# keeps the key alone, its models in its tree.
DATA = _NAMED or _SUPPORT
MODELS = DATA / "models" if PACKAGED or _NAMED else ROOT / "install/models"
# The locks and serve records of the servers, which SPLASH_DATA_DIR never
# moves: every server, an upgrade (dev/tools/install.sh) and a source build see
# all of them, whatever data directory each runs with.
RUNTIME = _SUPPORT / "runtime" if PACKAGED else ROOT / "build/runtime"
# Whose each Hub cache pin is: the selection link its folder is named for
# (hub.pin_owner), recorded under that name by every models root of the user, a
# source checkout's too, so that one can tell another's that went
# (hub.release). SPLASH_DATA_DIR never moves it.
PIN_OWNERS = _SUPPORT / "pin-owners"


def own_python(value):
    """The Python SPLASH_PYTHON's `value` names, a path or a command on PATH,
    as an absolute path; None for no value."""
    if not value:
        return None
    found = shutil.which(os.path.expanduser(value))
    if found is None:
        raise SystemExit(f"error: SPLASH_PYTHON names no Python: {value!r}")
    return Path(found).absolute()


# A source checkout's Python of the user's own (SPLASH_PYTHON, 3.10 or later)
# with Splash's packages already installed (install/requirements.txt), which
# runs the installer and the server in place of .venv: no environment is
# created and nothing is installed for it, and a missing package fails at its
# import.
OWN_PYTHON = None if PACKAGED else own_python(os.environ.get("SPLASH_PYTHON"))
PYTHON = OWN_PYTHON or ROOT / ("python/bin/python3" if PACKAGED else ".venv/bin/python")
# The flags of each Python program the launcher starts: -P keeps the working
# directory off sys.path, an option of Python 3.11 on, which an own Python may
# predate (where the working directory leads sys.path as -m puts it there).
PYTHON_FLAGS = () if OWN_PYTHON else ("-P",)
BINARY = ROOT / ("engine/splash" if PACKAGED else "build/splash")
