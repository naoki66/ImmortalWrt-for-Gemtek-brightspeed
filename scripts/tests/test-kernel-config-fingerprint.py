#!/usr/bin/env python3
"""Exercise module invalidation using the real package KCONFIG generator."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def run_case():
    with tempfile.TemporaryDirectory(prefix="kernel-fingerprint-") as directory:
        root = Path(directory)
        scripts = root / "scripts"
        scripts.mkdir()
        for name in ("set-build-version.sh", "package-metadata.pl", "metadata.pm"):
            shutil.copy2(ROOT / "scripts" / name, scripts / name)
        (scripts / "select-feed-providers.sh").write_text("#!/bin/bash\nexit 0\n")
        (root / "tmp").mkdir()
        metadata = root / "tmp/.packageinfo"
        metadata.write_text("Package: kmod-nf-conntrack\n"
                            "Kernel-Config: CONFIG_NF_CONNTRACK\n\n")
        target = root / "target/linux/airoha"
        target.mkdir(parents=True)
        (target / "Makefile").write_text("KERNEL_PATCHVER:=6.18\n")
        defaults = target / "config-6.18"
        defaults.write_text("CONFIG_NETFILTER=y\n")
        build = root / "build_dir/target-test/linux-airoha_an7581"
        stale = build / "mt76-test/mt76.ko"
        retained = [build / "linux-6.18.60/kernel.ko",
                    build / "packages/.pkgdir/kernel/kernel.ko",
                    root / "build_dir/host/tool/tool.ko",
                    root / "build_dir/target-test/userland/keep"]
        for path in retained:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("keep\n")

        def configure(conntrack, luci=True):
            (root / ".config").write_text(
                'CONFIG_TARGET_BOARD="airoha"\n'
                'CONFIG_TARGET_SUBTARGET="an7581"\n'
                'CONFIG_TARGET_PROFILE="DEVICE_gemtek_xr1710g"\n'
                'CONFIG_KERNEL_DEBUG_INFO_BTF=y\n' +
                ("CONFIG_PACKAGE_kmod-nf-conntrack=y\n" if conntrack else
                 "# CONFIG_PACKAGE_kmod-nf-conntrack is not set\n") +
                ("CONFIG_PACKAGE_luci=y\n" if luci else
                 "# CONFIG_PACKAGE_luci is not set\n"))

        def invoke(expect_clean):
            stale.parent.mkdir(parents=True, exist_ok=True)
            stale.write_text("stale\n")
            env = dict(os.environ, REPO_COMMIT="test", UPSTREAM_COMMIT="test",
                       BUILD_DATE="20261127")
            result = subprocess.run(["bash", "scripts/set-build-version.sh", ".config"],
                                    cwd=root, env=env, capture_output=True, text=True)
            assert result.returncode == 0, result.stdout + result.stderr
            assert stale.exists() != expect_clean, result.stdout
            assert all(path.exists() for path in retained), "unrelated output removed"

        configure(True)
        invoke(True)  # First run / migration from the old fingerprint.
        invoke(False)
        configure(False)
        invoke(True)  # Router -> AP: CONFIG_KERNEL_* is byte-identical.
        invoke(False)
        configure(True)
        invoke(True)  # AP -> router must be safe too.
        configure(True, luci=False)
        invoke(False)  # A userspace-only choice does not change the kernel ABI.
        metadata.write_text(metadata.read_text() +
                            "Package: luci\nKernel-Config: CONFIG_TEST_LAYOUT=y\n\n")
        configure(True)
        invoke(True)  # Metadata changes must be reflected in the fingerprint.
        defaults.write_text("CONFIG_NETFILTER=y\nCONFIG_TEST_DEFAULT=y\n")
        invoke(True)
        metadata.unlink()
        invoke(True)  # Enter the conservative metadata-free fallback.
        invoke(False)
        configure(False)
        invoke(True)
        print("kernel fingerprint: router/AP, metadata, defaults, fallback and retention passed")


if __name__ == "__main__":
    run_case()
