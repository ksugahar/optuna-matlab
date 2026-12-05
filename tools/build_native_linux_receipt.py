"""Record the Linux MEX ABI requirements and check MATLAB's bundled libstdc++."""

import hashlib
import json
import os
from pathlib import Path
import re
import subprocess


def output(*command):
    return subprocess.check_output(command, text=True)


def versions(text, prefix):
    pattern = rf"\b{prefix}_(\d+(?:\.\d+)+)\b"
    return {tuple(map(int, version.split("."))) for version in re.findall(pattern, text)}


def label(prefix, values):
    return prefix + "_" + ".".join(map(str, max(values)))


def main():
    root = Path(os.environ["GITHUB_WORKSPACE"])
    build = root / "build-optuna-linux"
    mex = root / "matlab/optuna_mex.mexa64"
    native = json.loads((build / "native-build.json").read_text(encoding="utf-8"))
    binary_hash = hashlib.sha256(mex.read_bytes()).hexdigest()
    if native["source_sha"] != os.environ["GITHUB_SHA"] or native["mex_sha256"] != binary_hash:
        raise RuntimeError("The MEX does not match its source-bound build receipt")
    header = output("readelf", "-h", str(mex))
    if "ELF64" not in header or "X86-64" not in header or "DYN (" not in header:
        raise RuntimeError("Expected an ELF x86-64 shared library")
    dynamic = output("readelf", "-d", str(mex))
    needed = re.findall(r"\(NEEDED\).*?\[(.*?)\]", dynamic)
    if any(name.lower().startswith(("libcuda", "libnvrtc", "libcublas")) for name in needed):
        raise RuntimeError(f"Unexpected GPU runtime dependency: {needed}")
    required = output("readelf", "--version-info", str(mex))
    matlab_root = Path((build / "matlab-root.txt").read_text(encoding="utf-8").strip())
    bundled = matlab_root / "sys/os/glnxa64/libstdc++.so.6"
    available = output("readelf", "--version-info", str(bundled))
    glibcxx_required = versions(required, "GLIBCXX")
    glibcxx_available = versions(available, "GLIBCXX")
    receipt = {
        "source_sha": native["source_sha"],
        "mex_sha256": binary_hash,
        "compiler": output(native["compiler"], "--version").splitlines()[0],
        "runner_glibc": output("getconf", "GNU_LIBC_VERSION").strip(),
        "max_required_glibc": label("GLIBC", versions(required, "GLIBC")),
        "max_required_glibcxx": label("GLIBCXX", glibcxx_required),
        "max_matlab_glibcxx": label("GLIBCXX", glibcxx_available),
        "needed": needed,
    }
    (build / "linux-abi.json").write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
    if not glibcxx_required <= glibcxx_available:
        raise RuntimeError("The Linux MEX requires GLIBCXX versions missing from MATLAB")


if __name__ == "__main__":
    main()
