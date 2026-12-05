"""Guard README image references and scan public files for local provenance."""

import base64
from io import BytesIO
import os
from pathlib import Path
import re
import struct
import subprocess
import zipfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
IMAGE = "matlab/doc/simulink-block-results.png"
MOTPE_IMAGE = "matlab/doc/motpe-pareto-front.png"
PRIVATE = re.compile(
    rb"(?i)(?<![\w/])(?:[ws]:[\\/]|c:[\\/](?:temp|users)\b|/User[s]/|/hom[e]/|"
    rb"t[0-9]{4}\b|chatgpt\.com/(?:c|g/[^/]+/c)/|"
    rb"[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12})"
)
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


def png_metadata(data):
    assert data.startswith(PNG_SIGNATURE)
    offset = len(PNG_SIGNATURE)
    while offset < len(data):
        length, kind = struct.unpack_from(">I4s", data, offset)
        chunk = data[offset + 8 : offset + 8 + length]
        offset += length + 12
        if kind == b"IEND":
            assert offset == len(data)
            return
        if kind == b"zTXt":
            key, compressed = chunk.split(b"\0", 1)
            yield key + b" " + zlib.decompress(compressed[1:])
        elif kind == b"iTXt":
            key, payload = chunk.split(b"\0", 1)
            language, translated, value = payload[2:].split(b"\0", 2)
            if payload[0] == 1:
                value = zlib.decompress(value)
            yield b" ".join((key, language, translated, value))
        elif kind not in {b"IDAT", b"IHDR", b"PLTE"}:
            yield chunk
    raise AssertionError("Missing PNG end chunk")


def public_metadata(label, data):
    if label.endswith(".png"):
        prefix = b"data:image/png;base64,"
        if data.startswith(prefix):
            data = base64.b64decode(data[len(prefix):])
        yield from png_metadata(data)
    elif label.endswith((".mlx", ".slx")):
        with zipfile.ZipFile(BytesIO(data)) as archive:
            for item in archive.namelist():
                yield from public_metadata(item, archive.read(item))
    else:
        yield data


def test_readme_references_listing_image():
    assert (ROOT / IMAGE).is_file()
    assert re.search(r"!\[[^\]]+\]\(" + re.escape(IMAGE) + r"\)", (ROOT / "README.md").read_text(encoding="utf-8"))


def test_readme_references_motpe_image():
    assert (ROOT / MOTPE_IMAGE).is_file()
    assert re.search(r"!\[[^\]]+\]\(" + re.escape(MOTPE_IMAGE) + r"\)", (ROOT / "README.md").read_text(encoding="utf-8"))


def test_public_files_omit_local_provenance():
    names = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT).decode().split("\0")
    hostname = os.environ.get("COMPUTERNAME", "")
    patterns = [PRIVATE]
    if hostname:
        patterns.append(re.compile(rb"\b" + re.escape(hostname.encode()) + rb"\b", re.I))
    # Existing test harnesses explicitly target the generic Windows scratch directory.
    legacy_scratch = re.compile(rb"(?i)c:[\\/]temp\b")
    violations = []
    for name in filter(None, names):
        payloads = public_metadata(name, (ROOT / name).read_bytes())
        if name.startswith("tests/matlab/") or name == "oracles/generate_optuna_oracle.py":
            payloads = (legacy_scratch.sub(b"", payload) for payload in payloads)
        if any(pattern.search(payload.replace(b"\0", b"")) for payload in payloads for pattern in patterns):
            violations.append(name)
    assert not violations, f"Private path, hostname or session reference in {violations}"
