#!/usr/bin/env python3
"""Ensure tee logging cannot hide an early or final build failure."""
import pathlib
import shutil
import subprocess
import tempfile

WORKER = pathlib.Path(__file__).resolve().parents[1] / "remote-build-worker.sh"


def check(failing_script, expected):
    with tempfile.TemporaryDirectory(prefix="remote-worker-test-") as tmp:
        root = pathlib.Path(tmp)
        scripts = root / "scripts"
        scripts.mkdir()
        shutil.copy2(WORKER, scripts / WORKER.name)
        (root / "1710.config").write_text("# test seed\n")
        kernel = root / "build_dir/target-aarch64_cortex-a53_musl/linux-airoha_an7581/linux-test"
        kernel.mkdir(parents=True)
        (kernel / ".config").touch()
        names = ["select-feed-providers.sh", "apply-feed-patches.sh",
                 "fix-stale-golang-host.sh", "prepare-firmware-config.sh",
                 "set-build-version.sh", "check-ap-profile.sh", "check-distfeeds.sh",
                 "check-gemtek-profile-isolation.sh", "summarize-build-errors.sh"]
        for name in names:
            body = 'printf "%s\\n" "' + name + ' $*" >> calls.log\n'
            if name == failing_script:
                # The isolation script is also run before kernel compilation.
                if name == "check-gemtek-profile-isolation.sh":
                    body += '[[ "$*" != *--kernel-config* ]] || exit 31\n'
                else:
                    body += "exit 27\n"
            body += "exit 0\n"
            (scripts / name).write_text("#!/bin/bash\n" + body)
            (scripts / name).chmod(0o755)
        # These are shell functions, so no real build or Git checkout is touched.
        command = ('git() { echo test-commit; }; make() { return 0; }; '
                   'export -f git make; bash scripts/remote-build-worker.sh kernel 4 0 build.log')
        result = subprocess.run(["bash", "-c", command], cwd=root,
                                capture_output=True, text=True)
        assert result.returncode == expected, result.stdout + result.stderr
        if expected:
            assert "REMOTE_BUILD_STATUS=failed" in result.stdout, result.stdout
            assert "REMOTE_BUILD_STATUS=success" not in result.stdout, result.stdout
        else:
            assert "REMOTE_BUILD_STATUS=success" in result.stdout, result.stdout
        if failing_script == "apply-feed-patches.sh":
            assert "prepare-firmware-config.sh" not in (root / "calls.log").read_text()


check("apply-feed-patches.sh", 27)
check("check-gemtek-profile-isolation.sh", 31)
check(None, 0)
print("remote build worker: early failure, final validation failure, success passed")
