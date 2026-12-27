#!/bin/bash
# Regression for #4480. Exercise gsyncd without a running cluster or SSH.
cd "$(dirname "$0")/../../geo-replication" || exit 1
python3 - <<'PY'
import shutil
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory


def query(*args):
    return subprocess.check_output(
        [sys.executable, str(daemon / "gsyncd.py"), *args],
        universal_newlines=True, timeout=30).splitlines()


def check(number, description, actual, expected):
    if actual != expected:
        print("not ok", number, "-", description)
        raise AssertionError("expected %r, got %r" % (expected, actual))
    print("ok", number, "-", description)


print("1..4", flush=True)
with TemporaryDirectory() as tmp:
    root = Path(tmp)
    daemon = root / "syncdaemon"
    shutil.copytree("syncdaemon", daemon, ignore=shutil.ignore_patterns("__pycache__"))
    work = root / "work"
    template = work / "geo-replication" / "gsyncd_template.conf"
    template.parent.mkdir(parents=True)
    template.touch()
    (root / "glusterfs").mkdir()
    (root / "log" / "geo-replication").mkdir(parents=True)

    # Keep configuration, session files and logs inside the fixture.
    settings = (daemon / "conf.py.in").read_text()
    settings = settings.replace("@SYSCONF_DIR@", tmp)
    settings = settings.replace("@GLUSTERD_WORKDIR@", str(work))
    settings = settings.replace("@GLUSTERFS_LIBEXECDIR@", "/usr/libexec")
    settings = settings.replace("@localstatedir@", "/var")
    (daemon / "conf.py").write_text(settings)
    defaults = Path("gsyncd.conf.in").read_text()
    defaults = defaults.replace("@GLUSTERD_WORKDIR@", str(work))
    defaults = defaults.replace("@SBIN_DIR@", "/usr/sbin")
    defaults = defaults.replace("/var/log/glusterfs", str(root / "log"))
    (root / "glusterfs" / "gsyncd.conf").write_text(defaults)

    # glusterd requests all defaults before the session directory exists.
    peers = ("primary", "localhost::secondary")
    session = template.parent / "primary_localhost_secondary"
    lines = query("-c", str(template), "--iprefix=/usr/share",
                  ":primary", peers[1], "--config-get-all")
    check(1, "template resolves the session state file",
          [line for line in lines if line.startswith("state_file:")],
          ["state_file:" + str(session / "monitor.status")])

    # Each query starts a fresh process so changes must persist on disk.
    session.mkdir()
    (session / "gsyncd.conf").write_text("[vars]\nlog-level = DEBUG\n")
    get = ("config-get", *peers, "--name", "log-level", "--only-value")
    check(2, "read the session override", query(*get), ["DEBUG"])
    query("config-set", *peers, "--name", "log-level", "--value", "WARNING")
    check(3, "persist the updated value", query(*get), ["WARNING"])
    query("config-reset", *peers, "log-level")
    check(4, "reset restores the template default",
          query(*get, "--show-defaults"), ["INFO"])
PY
