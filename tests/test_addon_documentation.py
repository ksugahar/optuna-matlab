"""Check the documentation in the exact toolbox produced by the packaging job."""

from pathlib import Path, PurePosixPath
import re
import sys
from xml.etree import ElementTree as ET
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[1]
IMAGE = re.compile(r"!\[[^\]]*\]\(([^()\s]+\.png)\)")


def check_package(package):
    readme = package.read("fsroot/README.md").decode("utf-8")
    paths = [PurePosixPath(path) for path in IMAGE.findall(readme)]
    assert set(paths) == {
        PurePosixPath("doc/motpe-pareto-front.png"),
        PurePosixPath("doc/simulink-block-results.png"),
        PurePosixPath("doc/toolbox-preview.png"),
    }, f"Unexpected README image links: {paths}"
    for path in paths:
        assert package.read(f"fsroot/{path}") == (ROOT / "matlab" / path).read_bytes()

    metadata = ET.fromstring(package.read("metadata/addonProperties.xml"))
    native, python = metadata.find("{*}description").text.split(" run without Python. ")
    assert "GP (Matérn-5/2 ARD)" in native
    assert "optional upstream-python GP backend" in python
    assert not re.search(r"(?<!upstream-python )\bGP\b", python)
    assert "Python 3.12 with pinned Optuna" in python


if __name__ == "__main__":
    with ZipFile(sys.argv[1]) as archive:
        check_package(archive)
    print("Packaged README figure links and native GP description verified.")
