"""Read-only publication proof for one tagged source and immutable CI MATLAB add-on.

No build, install, native import, tag mutation or publication happens here.
"""
from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import tomllib
from xml.etree import ElementTree
from urllib import error, parse, request
import zipfile

PACKAGE = Path(__file__).resolve().parents[1]
MAX_ARCHIVE = 256 * 1024 * 1024
MAX_JSON = 8 * 1024 * 1024
REQUIRED_JOBS = {
    "source-contracts": "windows-latest",
    "build-test-windows": "windows-2022",
    "build-test-linux": "ubuntu-22.04",
    "package-addon": "windows-2022",
    "optuna-matlab installed add-on MATLAB/Simulink E2E": "windows-2022",
    "installed-addon-linux": "ubuntu-22.04",
}
IDENTITY = ("schema", "repository", "ref", "tag", "tag_object_sha", "source_sha",
            "ci_run_id", "run_attempt", "job_ids", "artifact_id", "mltbx",
            "mltbx_sha256", "mex_sha256", "version", "archive_sha256")
IDENTIFIER_SOURCE = PurePosixPath("matlab/+optuna/+internal/addonIdentifier.m")
PACKAGER_SOURCE = PurePosixPath("tools/package_mltbx.m")
# Add-on members that must equal the checked-out tag source byte for byte.
SOURCE_MEMBERS = {"fsroot/LICENSE": PurePosixPath("LICENSE"),
                  "fsroot/NOTICE": PurePosixPath("NOTICE"),
                  "fsroot/THIRD_PARTY_NOTICES.md": PurePosixPath("THIRD_PARTY_NOTICES.md"),
                  "fsroot/upstream.json": PurePosixPath("upstream.json")}
NATIVE_PAYLOADS = {
    "mexw64": ("fsroot/optuna_native_build.json", "plain-msvc-mex"),
    "mexa64": ("fsroot/optuna_native_build_linux.json", "plain-gcc-mex"),
}
MEX_MEMBERS = {suffix: f"fsroot/optuna_mex.{suffix}" for suffix in NATIVE_PAYLOADS}
README_MEMBER = "fsroot/README.md"
GUIDE_MEMBER = "fsroot/doc/GettingStarted.mlx"
GUIDE_SOURCE = PurePosixPath("matlab/doc/GettingStartedSource.m")
WORD_NS = {"w": "http://schemas.openxmlformats.org/wordprocessingml/2006/main"}
# Members the packager adds beside the checked-out matlab/ tree.
STAGED_MEMBERS = frozenset((*MEX_MEMBERS.values(), *SOURCE_MEMBERS, README_MEMBER, GUIDE_MEMBER,
                            *(name for name, _ in NATIVE_PAYLOADS.values())))
# The add-on is self-contained and CPU-only: no solver runtime and no CUDA
# library may ship, and the MEX may not name one (import and delay-load names are plain bytes).
FORBIDDEN_NAME_PARTS = ("ngsolve", "netgen", "mkl_", "mkl.", "libmkl")
CUDA_LIBRARY_NAME_PARTS = ("cudart", "nvcuda", "libcuda", "cublas", "nvrtc", "cufft", "curand",
                           "cusparse", "cusolver", "cudnn", "nvjitlink")
CUDA_RUNTIME_MARKERS = (b"cudart", b"nvcuda", b"libcuda", b"cublas", b"nvrtc")


class GateError(ValueError):
    pass


def require(value, message):
    if not value:
        raise GateError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def identifier(value):
    require(type(value) is int and value > 0, "Expected a positive service ID")
    return value


def checked_url(url, *, signed=False):
    u = parse.urlsplit(url)
    require(u.scheme == "https" and u.username is None and u.password is None
            and u.port in (None, 443) and not u.fragment, "Unsafe service URL")
    if signed:
        allowed = (u.hostname in {"release-assets.githubusercontent.com", "objects.githubusercontent.com"}
                   or bool(u.hostname and u.hostname.endswith(".blob.core.windows.net")))
    else:
        allowed = u.hostname == "api.github.com"
    require(allowed, "Unapproved API/download host")
    return url


class NoRedirect(request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Remote:
    def __init__(self, token, opener=None):
        self.token = token
        self.opener = opener or request.build_opener(NoRedirect())

    def read(self, url, *, binary=False, absent=False, api_accept=None):
        checked_url(url)
        limit = MAX_ARCHIVE if binary else MAX_JSON
        authorization = True
        for hop in range(4):
            headers = {"Accept": "application/octet-stream" if binary else "application/vnd.github+json"}
            if authorization:
                if api_accept is not None:
                    headers["Accept"] = api_accept
                headers["Authorization"] = "Bearer " + self.token
                headers["X-GitHub-Api-Version"] = "2022-11-28"
            try:
                with self.opener.open(request.Request(url, headers=headers), timeout=30) as response:
                    length = response.headers.get("Content-Length")
                    require(length is None or 0 <= int(length) <= limit, "Response too large")
                    body = response.read(limit + 1)
                    require(len(body) <= limit, "Response too large")
                    return body
            except error.HTTPError as failure:
                if failure.code == 404 and absent and hop == 0:
                    return None
                if binary and failure.code in (301, 302, 303, 307, 308):
                    url = checked_url(failure.headers.get("Location", ""), signed=True)
                    authorization = False  # Never forward the GitHub bearer token to signed hosts.
                    continue
                raise GateError("Service request failed; absence is not established") from None
            except (error.URLError, TimeoutError, OSError):
                raise GateError("Service unavailable; absence is not established") from None
        raise GateError("Too many download redirects")

    def json(self, path, *, absent=False):
        body = self.read("https://api.github.com" + path, absent=absent)
        if body is None:
            return None
        try:
            value = json.loads(body)
        except (ValueError, UnicodeError):
            raise GateError("Invalid service JSON") from None
        require(isinstance(value, dict), "Expected a service object")
        return value

    def pages(self, path, key):
        result = []
        for page in range(1, 101):
            separator = "&" if "?" in path else "?"
            value = self.json(f"{path}{separator}per_page=100&page={page}").get(key)
            require(isinstance(value, list), "Invalid paginated response")
            result.extend(value)
            if len(value) < 100:
                return result
        raise GateError("Pagination limit exceeded")


def ref_identity(context, version):
    repo = context["repository"]
    require(re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repo)
            and not any(x in {".", ".."} for x in repo.split("/")), "Invalid repository")
    require(re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", version), "Invalid release version")
    tag = "v" + version
    require(context["ref_type"] == "tag" and context["ref"] == "refs/tags/" + tag,
            "Dispatch must use the exact package-version tag ref")
    require(re.fullmatch(r"[0-9a-f]{40}", context["sha"]), "Invalid triggering SHA")
    return repo, tag


def peel(reference, fetch):
    node = reference["object"]
    seen = set()
    for _ in range(8):
        sha = node.get("sha", "")
        require(re.fullmatch(r"[0-9a-f]{40}", sha) and sha not in seen, "Invalid/cyclic tag object")
        seen.add(sha)
        if node.get("type") == "commit":
            return sha
        require(node.get("type") == "tag", "Tag does not peel to a commit")
        value = fetch(sha)
        require(value.get("sha") == sha, "Annotated tag object changed")
        node = value["object"]
    raise GateError("Tag nesting limit exceeded")


def run_identity(run, jobs, repository, source_sha, run_id):
    for key, expected in {"id": run_id, "status": "completed", "conclusion": "success",
                          "head_sha": source_sha, "head_branch": "main",
                          "path": ".github/workflows/optuna-matlab.yml"}.items():
        require(run.get(key) == expected, f"CI {key}: got {run.get(key)!r}, expected {expected!r}")
    require(run.get("event") == "workflow_dispatch", "Unapproved CI event")
    require(run.get("head_repository", {}).get("full_name") == repository, "Foreign CI repository")
    selected = {}
    require(len(jobs) == len(REQUIRED_JOBS), "Unexpected CI job count")
    for name, label in REQUIRED_JOBS.items():
        matches = [job for job in jobs if job.get("name") == name]
        require(len(matches) == 1, f"Required job count for {name!r}: {len(matches)}, expected 1")
        job = matches[0]
        require(job.get("status") == "completed" and job.get("conclusion") == "success",
                "Required CI job did not pass: " + name)
        require(job.get("runner_group_name") == "GitHub Actions" and job.get("labels") == [label],
                "Required CI job did not use the expected GitHub-hosted runner: " + name)
        selected[name] = identifier(job.get("id"))
    return {"run_attempt": identifier(run.get("run_attempt")), "job_ids": selected}


def choose_artifact(artifacts):
    matches = [item for item in artifacts if item.get("name") == "optuna-matlab-mltbx"]
    require(len(matches) == 1, "Expected exactly one CI add-on artifact")
    item = matches[0]
    require(item.get("expired") is False and 0 < item.get("size_in_bytes", 0) <= MAX_ARCHIVE,
            "Expired or oversized CI artifact")
    identifier(item.get("id"))
    return item


def unpack_addon(data, version):
    require(len(data) <= MAX_ARCHIVE, "Oversized artifact archive")
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        items = archive.infolist()
        require(len(items) == 1, "Ambiguous/duplicate artifact ZIP members")
        item = items[0]
        require(not item.is_dir() and PurePosixPath(item.filename).name == item.filename
                and "\\" not in item.filename and ":" not in item.filename
                and stat.S_IFMT(item.external_attr >> 16) != stat.S_IFLNK,
                "Unsafe artifact ZIP path")
        require(item.filename == f"optuna-matlab-{version}.mltbx", "Unexpected add-on name/version")
        require(not item.flag_bits & 1 and item.file_size <= MAX_ARCHIVE
                and item.file_size <= max(1, item.compress_size) * 100, "Unsafe ZIP size/encryption")
        return item.filename, archive.read(item)


def addon_identifier():
    text = (PACKAGE / IDENTIFIER_SOURCE).read_text(encoding="utf8")
    found = re.findall(r'value = "([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})";', text)
    require(len(found) == 1, "Cannot read the add-on identifier")
    return found[0]


def minimum_release():
    text = (PACKAGE / PACKAGER_SOURCE).read_text(encoding="utf8")
    found = re.findall(r'options\.MinimumMatlabRelease = "(R20[0-9]{2}[ab])";', text)
    require(len(found) == 1, "Cannot read the promised minimum MATLAB release")
    return found[0]


CORE_NS = "{http://schemas.openxmlformats.org/package/2006/metadata/core-properties}"
DC_NS = "{http://purl.org/dc/elements/1.1/}"
ADDON_NS = "{http://schemas.mathworks.com/matlab/addon/2014/addonProperties}"
REQUIREMENTS_NS = "{http://schemas.mathworks.com/matlab/addon/2014/systemRequirements}"


def xml_root(body, root_tag):
    """Parse strict UTF-8 add-on metadata whose root has the expanded name root_tag."""
    try:
        text = body.decode("utf-8")
    except UnicodeDecodeError:
        raise GateError("Add-on metadata must be UTF-8") from None
    text = text.removeprefix(chr(0xFEFF))
    require(chr(0) not in text and text.startswith("<"), "Add-on metadata must be UTF-8")
    head = text.partition("?>")[0].lower() if text.startswith("<?xml") else ""
    require("encoding" not in head or 'encoding="utf-8"' in head or "encoding='utf-8'" in head,
            "Add-on metadata must be UTF-8")
    require("<!DOCTYPE" not in text and "<!ENTITY" not in text, "Add-on metadata must not declare a DTD")
    try:
        root = ElementTree.fromstring(body)
    except ElementTree.ParseError:
        raise GateError("Invalid add-on metadata XML") from None
    require(root.tag == root_tag, "Unexpected add-on metadata root: " + root.tag)
    return root


def xml_element(root, tag):
    """Return the one element with the expanded name tag."""
    found = list(root.iter(tag))
    require(len(found) == 1, "Missing/ambiguous add-on metadata: " + tag)
    return found[0]


def xml_text(root, tag):
    node = xml_element(root, tag)
    require(len(node) == 0, "Unexpected nested add-on metadata: " + tag)
    return (node.text or "").strip()


REQUIRED_MEMBERS = ("metadata/coreProperties.xml", "metadata/addonProperties.xml",
                    "metadata/systemRequirements.xml",
                    "fsroot/doc/toolbox-preview.png", "fsroot/doc/simulink-block-results.png", *sorted(STAGED_MEMBERS))
SUPPORTED_PLATFORMS = (("win", "true"), ("linux", "true"), ("mac", "false"), ("MATLABOnline", "true"))


def addon_source(data, source_sha, version):
    """Check the .mltbx (an OPC ZIP) identity and return both MEX SHA-256 hashes."""
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        items = archive.infolist()
        names = [item.filename for item in items]
        require(len(names) <= 10000 and len(names) == len(set(names)), "Duplicate/oversized add-on member list")
        require(sum(item.file_size for item in items) <= MAX_ARCHIVE, "Oversized add-on expansion")
        for item in items:
            path = PurePosixPath(item.filename)
            require(not path.is_absolute() and ".." not in path.parts
                    and "\\" not in item.filename and ":" not in item.filename
                    and stat.S_IFMT(item.external_attr >> 16) != stat.S_IFLNK,
                    "Unsafe add-on member path")
        for name in REQUIRED_MEMBERS:
            require(name in names, "Missing add-on member: " + name)
        core = archive.read("metadata/coreProperties.xml")
        core = xml_root(core, CORE_NS + "coreProperties")
        require(xml_text(core, CORE_NS + "version") == version, "Add-on version differs from the package version")
        require(xml_text(core, DC_NS + "title") == "optuna-matlab", "Unexpected add-on name")
        require(xml_text(xml_root(archive.read("metadata/addonProperties.xml"), ADDON_NS + "addonProperties"),
                         ADDON_NS + "identifier") == addon_identifier(),
                "Unexpected add-on identifier")
        requirements = xml_root(archive.read("metadata/systemRequirements.xml"),
                                REQUIREMENTS_NS + "systemRequirements")
        # Expanded attribute names: a namespaced duplicate never stands in for the real attribute.
        require(xml_element(requirements, REQUIREMENTS_NS + "platformCompatibility").attrib == dict(SUPPORTED_PLATFORMS),
                "The add-on must declare Windows x64, Linux x64 and MATLAB Online only")
        require(xml_element(requirements, REQUIREMENTS_NS + "releaseCompatibility").attrib
                == {"start": minimum_release(), "end": "latest"},
                "The add-on must declare the promised minimum MATLAB release")
        for member, source in SOURCE_MEMBERS.items():
            require(archive.read(member) == (PACKAGE / source).read_bytes(),
                    "Add-on member differs from the tagged source: " + member)
        verify_addon_tree(archive, names)
        hashes = {}
        for suffix, (receipt, wrapper) in NATIVE_PAYLOADS.items():
            build = json.loads(archive.read(receipt))
            require(build.get("source_sha") == source_sha, "Native receipt/source SHA mismatch")
            require(build.get("build_route") == "host-cxx-shared-library" and build.get("wrapper") == wrapper,
                    "Unapproved native build route")
            mex = archive.read(MEX_MEMBERS[suffix])
            if suffix == "mexw64":
                require(is_windows_x64_pe(mex), "The add-on MEX is not a Windows x64 binary")
            else:
                require(is_linux_x64_elf(mex), "The add-on MEX is not a Linux x86-64 shared library")
            lowered = mex.lower()
            found = [marker.decode() for marker in CUDA_RUNTIME_MARKERS if marker in lowered]
            require(not found, "The CPU add-on MEX names a CUDA runtime: " + ", ".join(found))
            hashes[suffix] = digest(mex)
            require(hashes[suffix] == build.get("mex_sha256"), "Add-on MEX differs from its native build receipt")
        return hashes


def matlab_sources():
    """Map each add-on member to its file in the checked-out matlab/ tree (excluding generated MEX payloads)."""
    root = PACKAGE / "matlab"
    return {"fsroot/" + path.relative_to(root).as_posix(): path for path in sorted(root.rglob("*"))
            if path.is_file() and path.name not in {"optuna_mex.mexw64", "optuna_mex.mexa64"}}


def is_windows_x64_pe(payload):
    if len(payload) < 1024 or payload[:2] != b"MZ":
        return False
    offset = int.from_bytes(payload[60:64], "little")
    return (64 <= offset and offset + 6 <= len(payload) and payload[offset:offset + 4] == b"PE" + bytes(2)
            and int.from_bytes(payload[offset + 4:offset + 6], "little") == 0x8664)


def is_linux_x64_elf(payload):
    return (len(payload) >= 64 and payload[:7] == b"\x7fELF\x02\x01\x01"
            and int.from_bytes(payload[16:18], "little") == 3
            and int.from_bytes(payload[18:20], "little") == 62)


def verify_addon_tree(archive, names):
    """Require fsroot/ to be exactly the tagged matlab/ tree plus the staged members."""
    payload = {name for name in names if name.startswith("fsroot/") and not name.endswith("/")}
    for name in sorted(payload):
        base = PurePosixPath(name).name.lower()
        require(not any(part in base for part in FORBIDDEN_NAME_PARTS + CUDA_LIBRARY_NAME_PARTS),
                "Add-on ships a forbidden native library: " + name)
    sources = matlab_sources()
    missing = sorted(set(sources) - payload)
    extra = sorted(payload - set(sources) - STAGED_MEMBERS)
    require(not missing and not extra,
            f"Add-on payload differs from the tagged MATLAB tree: missing {missing[:5]}, extra {extra[:5]}")
    for member, path in sources.items():
        require(archive.read(member) == path.read_bytes(), "Add-on member differs from the tagged source: " + member)
    verify_generated_docs(archive)


def verify_generated_docs(archive):
    readme = (PACKAGE / "README.md").read_bytes()
    staged_readme = re.sub(rb"(\]\()matlab/doc/([^()\r\n]+\.png\))", rb"\1doc/\2", readme)
    require(archive.read(README_MEMBER) == staged_readme, "Packaged README differs from the tagged source")

    source = (PACKAGE / GUIDE_SOURCE).read_text(encoding="utf-8")
    # Publishing markup becomes headings, paragraphs, hyperlinks and embedded images.
    source = re.sub(r"(?m)^%{1,2} ?", "", source)
    source = re.sub(r"<<[^>]+>>", "", source)
    source = re.sub(r"<https://\S+ ([^>]+)>", r"\1", source)
    try:
        with zipfile.ZipFile(io.BytesIO(archive.read(GUIDE_MEMBER))) as guide:
            require(sum(item.file_size for item in guide.infolist()) <= MAX_ARCHIVE,
                    "Oversized live guide expansion")
            document = ElementTree.fromstring(guide.read("matlab/document.xml"))
            output = ElementTree.fromstring(guide.read("matlab/output.xml"))
            for member in guide.namelist():
                if member.endswith((".xml", ".rels")):
                    check_guide_privacy(guide.read(member).decode("utf-8"))
    except (KeyError, zipfile.BadZipFile, ElementTree.ParseError, UnicodeError) as exc:
        raise GateError("Malformed Getting Started guide") from exc
    paragraphs = [
        "".join(node.text or "" for node in paragraph.findall(".//w:t", WORD_NS))
        for paragraph in document.findall("w:body/w:p", WORD_NS)
    ]
    require("\n".join(paragraphs).split() == source.split(), "Live guide text differs from the tagged source")
    output_text = " ".join(output.itertext())
    for marker in ("CPU MEX ready", "Best TPE objective:", "Best CMA-ES objective:",
                   "Best native GP objective:", "Simulink completed 12 trials."):
        require(marker in output_text, f"Missing live guide output: {marker}")


def check_guide_privacy(text):
    private_path = r"(?i)\b[a-z]:[\\/]|file:/|\\\\[\w.-]+\\|/(?:home|users|tmp|private/var)/"
    require(not re.search(private_path, text), "Live guide contains a private path")
    for key in ("COMPUTERNAME", "HOSTNAME", "USERNAME", "USER"):
        identity = os.environ.get(key)
        if identity:
            require(not re.search(rf"\b{re.escape(identity)}\b", text, re.I),
                    f"Live guide contains a runner identity ({key})")


def compare_proofs(actual, frozen):
    for key in IDENTITY:
        require(key in frozen and actual.get(key) == frozen[key], "Approved proof changed: " + key)


def verify(remote, context, run_id, expected_hash, destination, frozen=None):
    version = package_version()
    repo, tag = ref_identity(context, version)
    require(re.fullmatch(r"[0-9a-fA-F]{64}", expected_hash), "Invalid candidate SHA256")
    expected_hash = expected_hash.lower()
    prefix = "/repos/" + repo
    reference = remote.json(prefix + "/git/ref/tags/" + tag)
    require(reference.get("ref") == context["ref"], "API tag ref differs from dispatch")
    source_sha = peel(reference, lambda sha: remote.json(prefix + "/git/tags/" + sha))
    require(source_sha == context["sha"], "Triggering SHA differs from peeled tag commit")
    run = remote.json(prefix + f"/actions/runs/{identifier(run_id)}")
    jobs = remote.pages(prefix + f"/actions/runs/{run_id}/jobs?filter=latest", "jobs")
    identity = run_identity(run, jobs, repo, source_sha, run_id)
    artifact = choose_artifact(remote.pages(prefix + f"/actions/runs/{run_id}/artifacts", "artifacts"))
    # The Actions API negotiates JSON before redirecting to the archive bytes.
    raw = remote.read("https://api.github.com" + prefix + f"/actions/artifacts/{artifact['id']}/zip",
                      binary=True, api_accept="application/vnd.github+json")
    archive_digest = artifact.get("digest")
    require(isinstance(archive_digest, str) and re.fullmatch(r"sha256:[0-9a-f]{64}", archive_digest),
            "Missing or invalid artifact archive digest")
    require(archive_digest == "sha256:" + digest(raw), "Artifact archive digest mismatch")
    filename, data = unpack_addon(raw, version)
    require(digest(data) == expected_hash, "Add-on differs from accepted candidate SHA256")
    mex_sha256 = addon_source(data, source_sha, version)
    proof = {"schema": "optuna-matlab.publication-proof.v2", "repository": repo,
             "ref": context["ref"], "tag": tag, "tag_object_sha": reference["object"]["sha"],
             "source_sha": source_sha, "ci_run_id": run_id, **identity,
             "artifact_id": artifact["id"], "mltbx": filename,
             "mltbx_sha256": expected_hash, "mex_sha256": mex_sha256,
             "archive_sha256": digest(raw), "version": version}
    if frozen is not None:
        compare_proofs(proof, frozen)
    require(not destination.is_symlink() and (not destination.exists() or not any(destination.iterdir())),
            "Artifact output must be a fresh empty directory")
    destination.mkdir(parents=True, exist_ok=True)
    with (destination / filename).open("xb") as stream:
        stream.write(data)
    release = remote.json(prefix + "/releases/tags/" + tag, absent=True)
    proof["release_exists"] = release is not None
    proof["github_asset_exists"] = False
    if release is not None:
        require(release.get("tag_name") == tag and release.get("draft") is False
                and release.get("prerelease") is False, "Unexpected GitHub release state")
        assets = [item for item in release.get("assets", []) if item.get("name") == filename]
        require(len(assets) <= 1, "Ambiguous existing release assets")
        if assets:
            asset = assets[0]
            require(asset.get("state") == "uploaded" and asset.get("size") == len(data), "Existing asset identity mismatch")
            actual = remote.read("https://api.github.com" + prefix + f"/releases/assets/{identifier(asset.get('id'))}", binary=True)
            require(digest(actual) == expected_hash, "Existing release asset bytes differ; overwrite prohibited")
            proof["github_asset_exists"] = True
    return proof


def package_version():
    version = tomllib.loads((PACKAGE / "pyproject.toml").read_text(encoding="utf8"))["project"]["version"]
    pin = json.loads((PACKAGE / "upstream.json").read_text(encoding="utf8"))["optuna"]
    require(version == pin, "Package version must equal the upstream Optuna pin")
    require(re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", version), "Invalid release version")
    return version


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--check-addon", type=Path,
                   help="Only check a freshly packaged .mltbx against this checkout and --source-sha")
    p.add_argument("--source-sha")
    p.add_argument("--run-id", type=int)
    p.add_argument("--candidate-sha256")
    p.add_argument("--destination", type=Path)
    p.add_argument("--receipt", type=Path)
    p.add_argument("--approved-receipt", type=Path)
    args = p.parse_args()
    if args.check_addon is not None:
        require(args.source_sha and re.fullmatch(r"[0-9a-f]{40}", args.source_sha), "Expected --source-sha")
        mex = addon_source(args.check_addon.read_bytes(), args.source_sha, package_version())
        print(json.dumps({"mltbx_sha256": digest(args.check_addon.read_bytes()), "mex_sha256": mex}))
        return
    require(None not in (args.run_id, args.candidate_sha256, args.destination, args.receipt),
            "Expected --run-id, --candidate-sha256, --destination and --receipt")
    context = {"repository": os.environ["GITHUB_REPOSITORY"], "ref": os.environ["GITHUB_REF"],
               "ref_type": os.environ["GITHUB_REF_TYPE"], "sha": os.environ["GITHUB_SHA"]}
    frozen = json.loads(args.approved_receipt.read_text(encoding="utf8")) if args.approved_receipt else None
    require(not args.receipt.exists(), "Proof output collision")
    proof = verify(Remote(os.environ["GH_TOKEN"]), context, args.run_id,
                   args.candidate_sha256, args.destination, frozen)
    args.receipt.write_text(json.dumps(proof, indent=2)+"\n", encoding="utf8", newline="\n")
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf8", newline="\n") as output:
            for key in ("artifact_id", "source_sha", "tag", "version", "mltbx", "mltbx_sha256",
                        "release_exists", "github_asset_exists"):
                value = str(proof[key]).lower() if isinstance(proof[key], bool) else str(proof[key])
                output.write(f"{key}={value}\n")
    print(json.dumps({key: proof[key] for key in ("source_sha", "artifact_id", "mltbx_sha256", "version")}))


if __name__ == "__main__":
    main()
