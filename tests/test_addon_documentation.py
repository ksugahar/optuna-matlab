"""Check the documentation in the exact toolbox produced by the packaging job."""

from io import BytesIO
import os
from pathlib import Path, PurePosixPath
import re
import sys
from xml.etree import ElementTree as ET
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[1]
DOCUMENT = "fsroot/doc/GettingStarted"
WORD = {"w": "http://schemas.openxmlformats.org/wordprocessingml/2006/main"}
IMAGE = re.compile(r"!\[[^\]]*\]\(([^()\s]+\.png)\)")


def words(text):
    return text.split()


def check_guide(guide, source):
    # Publish markup turns headings and comments into paragraphs, and embeds
    # images and hyperlink targets separately from the visible text.
    source = re.sub(r"(?m)^%{1,2} ?", "", source)
    source = re.sub(r"<<[^>]+>>", "", source)
    source = re.sub(r"<https://\S+ ([^>]+)>", r"\1", source)
    document = ET.fromstring(guide.read("matlab/document.xml"))
    paragraphs = [
        "".join(node.text or "" for node in p.findall(".//w:t", WORD))
        for p in document.findall("w:body/w:p", WORD)
    ]
    assert words("\n".join(paragraphs)) == words(source), "Live guide differs from source"

    output = ET.fromstring(guide.read("matlab/output.xml"))
    output_text = " ".join(output.itertext())
    for marker in (
        "CPU MEX ready",
        "Best TPE objective:",
        "Best CMA-ES objective:",
        "Best native GP objective:",
        "Simulink completed 12 trials.",
    ):
        assert marker in output_text, f"Missing guide output: {marker}"
    assert not re.search(r"(?i)[a-z]:[\\/]|\\\\|/(?:home|users|tmp)/", output_text)
    for key in ("COMPUTERNAME", "HOSTNAME", "USERNAME", "USER"):
        value = os.environ.get(key)
        if value:
            assert not re.search(rf"\b{re.escape(value)}\b", output_text, re.I), (
                f"Guide output contains runner identity ({key})"
            )


def check_package(package):
    readme = package.read("fsroot/README.md").decode("utf-8")
    original = (ROOT / "README.md").read_text(encoding="utf-8")
    assert readme.splitlines() == IMAGE.sub(
        lambda match: match[0].replace("(matlab/doc/", "(doc/"), original
    ).splitlines()
    paths = [PurePosixPath(path) for path in IMAGE.findall(readme)]
    assert set(paths) == {
        PurePosixPath("doc/motpe-pareto-front.png"),
        PurePosixPath("doc/simulink-block-results.png"),
    }
    for path in paths:
        assert package.read(f"fsroot/{path}") == (ROOT / "matlab" / path).read_bytes()

    metadata = ET.fromstring(package.read("metadata/addonProperties.xml"))
    native, python = metadata.find("{*}description").text.split(" run without Python. ")
    assert "GP (Matérn-5/2 ARD)" in native
    assert "optional upstream-python GP backend" in python
    assert not re.search(r"(?<!upstream-python )\bGP\b", python)
    assert "Python 3.12 with pinned Optuna" in python

    source = package.read(f"{DOCUMENT}Source.m").decode("utf-8")
    assert source.splitlines() == (ROOT / "matlab/doc/GettingStartedSource.m").read_text(
        encoding="utf-8"
    ).splitlines()
    with ZipFile(BytesIO(package.read(f"{DOCUMENT}.mlx"))) as guide:
        check_guide(guide, source)


if __name__ == "__main__":
    with ZipFile(sys.argv[1]) as archive:
        check_package(archive)
    print("Packaged README, figures, add-on description and executed live guide verified.")
