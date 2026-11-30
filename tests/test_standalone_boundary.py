"""Guard the dependency boundary of the standalone MATLAB add-on."""

from pathlib import Path
import subprocess
from zipfile import ZipFile


def test_tracked_addon_and_workflows_are_consumer_independent():
    repo = Path(__file__).resolve().parents[1]
    files = subprocess.check_output(
        ["git", "ls-files", "-z"],
        cwd=repo,
    ).decode("utf-8").split("\0")
    forbidden = (
        b"radia" b"-mcp",
        b"radia" b"-simulink",
        b"+" b"radia",
        b"ksugahar/" b"radia",
        b"radia." b"topopt",
        b"radia." b"ltspice",
    )
    for relative in filter(None, files):
        path = repo / relative
        payloads = [(relative, path.read_bytes())]
        if path.suffix == ".slx":
            with ZipFile(path) as archive:
                payloads.extend((f"{relative}:{name}", archive.read(name))
                                for name in archive.namelist() if name.endswith(".xml"))
        for name, payload in payloads:
            content = name.encode("utf-8").lower() + b"\n" + payload.lower()
            for marker in forbidden:
                assert marker not in content, (name, marker)
