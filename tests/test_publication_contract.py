"""Guards: tag-only approval and immutable-add-on publication cannot be bypassed.

Assumes: service metadata/ZIPs are controlled in memory; the installed-add-on
MATLAB acceptance, GitHub environment approval and actual upload are separate
checks. No network, native runtime, add-on installation or publication is executed.
"""
import copy
from email.message import Message
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import zipfile
from urllib import error

import pytest

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("optuna_publication_contract", ROOT / "tools/verify_publication.py")
assert SPEC is not None and SPEC.loader is not None
gate = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(gate)
SOURCE = "1" * 40
ANNOTATED = "2" * 40
VERSION = "0.5.0"
FILENAME = "optuna-matlab-0.5.0.mltbx"
IDENTIFIER = "00000000-1111-2222-3333-444444444444"
def pe_x64(body=b"synthetic mex", machine=0x8664):
    """A minimal Windows PE image header for the given machine, followed by body."""
    header = bytearray(1024)
    header[:2] = b"MZ"
    header[60:64] = (64).to_bytes(4, "little")
    header[64:68] = b"PE" + bytes(2)
    header[68:70] = machine.to_bytes(2, "little")
    return bytes(header) + body


def elf_x64(body=b"synthetic mex", machine=62):
    header = bytearray(64)
    header[:7] = b"\x7fELF\x02\x01\x01"
    header[16:18] = (3).to_bytes(2, "little")
    header[18:20] = machine.to_bytes(2, "little")
    return bytes(header) + body


MEX = pe_x64()
LINUX_MEX = elf_x64()
MEX_HASHES = {"mexw64": gate.digest(MEX), "mexa64": gate.digest(LINUX_MEX)}
MATLAB_FILES = {"+optuna/+internal/addonIdentifier.m":
                f'function value = addonIdentifier()\nvalue = "{IDENTIFIER}";\nend\n'.encode(),
                "+optuna/Study.m": b"classdef Study\nend\n",
                "doc/GettingStartedSource.m": b"%% Getting started\nx = 1;\n",
                "doc/toolbox-preview.png": b"synthetic preview",
                "doc/simulink-block-results.png": b"synthetic Simulink results"}
SOURCE_FILES = {"LICENSE": b"synthetic license\n", "NOTICE": b"synthetic notice\n",
                "THIRD_PARTY_NOTICES.md": b"synthetic third-party notices\n",
                "README.md": b"![Screenshot](matlab/doc/simulink-block-results.png)\n",
                "upstream.json": b'{"optuna": "0.5.0"}\n'}


def live_guide(code="x = 1;", output="Simulink completed 12 trials."):
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as guide:
        guide.writestr("matlab/document.xml", f'<w:document xmlns:w="{gate.WORD_NS["w"]}">'
                       "<w:body><w:p><w:r><w:t>Getting started</w:t></w:r></w:p>"
                       f"<w:p><w:r><w:t>{code}</w:t></w:r></w:p></w:body></w:document>")
        guide.writestr("matlab/output.xml", "<embeddedOutputs>CPU MEX ready\n"
                       "Best TPE objective: 1\nBest CMA-ES objective: 1\n"
                       "Best native GP objective: 1\n" + output + "</embeddedOutputs>")
    return data.getvalue()


def context():
    return {"repository": "owner/repo", "ref": "refs/tags/v0.5.0",
            "ref_type": "tag", "sha": SOURCE}


def run():
    return {"id": 7, "status": "completed", "conclusion": "success", "head_sha": SOURCE,
            "head_branch": "main", "path": ".github/workflows/optuna-matlab.yml",
            "event": "workflow_dispatch", "head_repository": {"full_name": "owner/repo"}, "run_attempt": 1}


def jobs():
    return [{"id": i+10, "name": name, "status": "completed", "conclusion": "success",
             "runner_group_name": "GitHub Actions", "labels": [label]}
            for i, (name, label) in enumerate(gate.REQUIRED_JOBS.items())]


CORE_NS = ('xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
           'xmlns:dc="http://purl.org/dc/elements/1.1/"')
REQUIREMENTS_NS = 'xmlns="http://schemas.mathworks.com/matlab/addon/2014/systemRequirements"'
ADDON_NS = 'xmlns="http://schemas.mathworks.com/matlab/addon/2014/addonProperties"'
EXTRA_NS = ' xmlns:extra="urn:extra"'


def addon_members(source=SOURCE, version=VERSION, identifier=IDENTIFIER, mac="false", mex=MEX,
                  start="R2026a", online="true", license=SOURCE_FILES["LICENSE"],
                  upstream=SOURCE_FILES["upstream.json"],
                  release_extra="", platform_extra="", matlab=None, extra=None, linux_mex=LINUX_MEX):
    members = {"fsroot/" + name: body for name, body in (MATLAB_FILES if matlab is None else matlab).items()}
    return {**members,
        gate.README_MEMBER: b"![Screenshot](doc/simulink-block-results.png)\n",
        gate.GUIDE_MEMBER: live_guide(),
        **(extra or {}),
        "[Content_Types].xml": b"<Types/>",
        "metadata/coreProperties.xml": (f"<cp:coreProperties {CORE_NS}><dc:title>optuna-matlab</dc:title>"
                                        f"<cp:version>{version}</cp:version></cp:coreProperties>").encode(),
        "metadata/addonProperties.xml": (f'<addonProperties {ADDON_NS}><identifier type="GUID">{identifier}'
                                         f"</identifier></addonProperties>").encode(),
        "metadata/systemRequirements.xml": (f'<systemRequirements {REQUIREMENTS_NS}>'
                                            f'<platformCompatibility MATLABOnline="{online}" '
                                            f'linux="true" mac="{mac}" win="true"{platform_extra}/>'
                                            f'<releaseCompatibility end="latest" start="{start}"{release_extra}/>'
                                            f'</systemRequirements>').encode(),
        "fsroot/optuna_native_build.json": json.dumps({
            "source_sha": source, "build_route": "host-cxx-shared-library", "wrapper": "plain-msvc-mex",
            "mex_sha256": hashlib.sha256(MEX).hexdigest()}).encode(),
        "fsroot/optuna_mex.mexw64": mex,
        "fsroot/optuna_mex.mexa64": linux_mex,
        "fsroot/optuna_native_build_linux.json": json.dumps({
            "source_sha": source, "build_route": "host-cxx-shared-library", "wrapper": "plain-gcc-mex",
            "mex_sha256": MEX_HASHES["mexa64"]}).encode(),
        "fsroot/LICENSE": license,
        "fsroot/NOTICE": SOURCE_FILES["NOTICE"],
        "fsroot/THIRD_PARTY_NOTICES.md": SOURCE_FILES["THIRD_PARTY_NOTICES.md"],
        "fsroot/upstream.json": upstream,
    }


def addon(**changes):
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as archive:
        for name, body in addon_members(**changes).items(): archive.writestr(name, body)
    return data.getvalue()


def artifact(data, name=FILENAME):
    output = io.BytesIO()
    with zipfile.ZipFile(output, "w") as archive: archive.writestr(name, data)
    return output.getvalue()


class Services:
    def __init__(self):
        self.run = run(); self.jobs = jobs(); self.addon = addon(); self.archive = artifact(self.addon)
        self.artifacts = [{"id": 31, "name": "optuna-matlab-mltbx", "expired": False, "size_in_bytes": len(self.archive),
                           "digest": "sha256:" + gate.digest(self.archive)}]
        self.reference = {"ref": context()["ref"], "object": {"type": "tag", "sha": ANNOTATED}}
        self.release = None; self.asset = self.addon; self.calls = []

    def json(self, path, **kwargs):
        self.calls.append(("json", path))
        if "/git/ref/tags/" in path: return self.reference
        if "/git/tags/" in path: return {"sha": ANNOTATED, "object": {"type": "commit", "sha": SOURCE}}
        if path.endswith("/actions/runs/7"): return self.run
        if "/releases/tags/" in path: return self.release
        raise AssertionError(path)

    def pages(self, path, key):
        self.calls.append(("pages", path))
        return self.jobs if key == "jobs" else self.artifacts

    def read(self, path, **kwargs):
        self.calls.append(("read", path))
        return self.asset if "/releases/assets/" in path else self.archive


@pytest.fixture
def package(monkeypatch, tmp_path):
    package = tmp_path / "package"; package.mkdir()
    (package / "pyproject.toml").write_text('[project]\nversion="0.5.0"\n', encoding="utf8")
    for name, body in MATLAB_FILES.items():
        (package / "matlab" / name).parent.mkdir(parents=True, exist_ok=True)
        (package / "matlab" / name).write_bytes(body)
    # A locally built MEX in the checkout is not part of the tracked tree.
    (package / "matlab" / "optuna_mex.mexw64").write_bytes(b"local build")
    packager = package / gate.PACKAGER_SOURCE
    packager.parent.mkdir(parents=True)
    packager.write_text('options.MinimumMatlabRelease = "R2026a";\n', encoding="utf8")
    for name, body in SOURCE_FILES.items():
        (package / name).parent.mkdir(parents=True, exist_ok=True)
        (package / name).write_bytes(body)
    monkeypatch.setattr(gate, "PACKAGE", package)
    return package


def test_tag_ci_artifact_and_approval_are_rechecked(package, tmp_path):
    service = Services()
    proof = gate.verify(service, context(), 7, gate.digest(service.addon), tmp_path/"before")
    assert proof["source_sha"] == SOURCE and proof["artifact_id"] == 31
    assert proof["mex_sha256"] == MEX_HASHES
    assert (tmp_path/"before"/FILENAME).read_bytes() == service.addon
    after = gate.verify(service, context(), 7, proof["mltbx_sha256"], tmp_path/"after", proof)
    gate.compare_proofs(after, proof)
    assert not after["github_asset_exists"]
    assert not any("pypi" in call[1] for call in service.calls)


@pytest.mark.parametrize("member,body,message", [
    (gate.README_MEMBER, SOURCE_FILES["README.md"], "Packaged README differs"),
    (gate.GUIDE_MEMBER, live_guide(code="x = 2;"), "Live guide text differs"),
    (gate.GUIDE_MEMBER, live_guide(output=""), "Missing live guide output"),
    (gate.GUIDE_MEMBER, live_guide(output=r"C:\Users\example\study.h5"), "private path"),
    (gate.GUIDE_MEMBER, b"not a live script", "Malformed Getting Started guide"),
])
def test_generated_documentation_must_match_tagged_source(package, member, body, message):
    with pytest.raises(gate.GateError, match=message):
        gate.addon_source(addon(extra={member: body}), SOURCE, VERSION)


@pytest.mark.parametrize("field,value", [("ref_type", "branch"), ("ref", "refs/heads/main"),
    ("ref", "refs/tags/v0.4.0"), ("sha", "--upload"),
    ("repository", "owner/repo;echo bad"), ("repository", "../repo")])
def test_wrong_ref_and_argument_injection_stop_before_service_reads(package, tmp_path, field, value):
    service = Services(); c = context(); c[field] = value
    with pytest.raises(gate.GateError): gate.verify(service, c, 7, gate.digest(service.addon), tmp_path/"out")
    assert service.calls == []


def test_annotated_tags_must_peel_to_actual_triggering_commit(package, tmp_path):
    service = Services(); c = context(); c["sha"] = "3"*40
    with pytest.raises(gate.GateError, match="peeled tag commit"):
        gate.verify(service, c, 7, gate.digest(service.addon), tmp_path/"out")
    with pytest.raises(gate.GateError, match="cyclic"):
        gate.peel(service.reference, lambda _: {"sha": ANNOTATED, "object": {"type": "tag", "sha": ANNOTATED}})


@pytest.mark.parametrize("field,value", [("head_sha", "3"*40), ("head_branch", "feature"),
    ("status", "in_progress"), ("conclusion", "failure"), ("event", "pull_request"),
    ("path", ".github/workflows/other.yml"), ("head_repository", {"full_name": "fork/repo"})])
def test_only_the_exact_successful_main_ci_is_accepted(field, value):
    candidate = run(); candidate[field] = value
    with pytest.raises(gate.GateError): gate.run_identity(candidate, jobs(), "owner/repo", SOURCE, 7)


@pytest.mark.parametrize("mode", ["missing", "duplicate", "skipped", "failed", "runner"])
def test_required_jobs_each_have_exactly_one_hosted_success(mode):
    values = jobs()
    if mode == "missing": values.pop()
    elif mode == "duplicate": values.append(copy.deepcopy(values[0]))
    elif mode == "runner": values[0]["runner_group_name"] = "Default"
    else: values[0]["conclusion"] = "skipped" if mode == "skipped" else "failure"
    with pytest.raises(gate.GateError): gate.run_identity(run(), values, "owner/repo", SOURCE, 7)


@pytest.mark.parametrize("mode", ["missing", "duplicate", "expired", "oversized"])
def test_artifact_must_be_unique_live_and_bounded(mode):
    values = Services().artifacts
    if mode == "missing": values = []
    elif mode == "duplicate": values *= 2
    elif mode == "expired": values[0]["expired"] = True
    else: values[0]["size_in_bytes"] = gate.MAX_ARCHIVE+1
    with pytest.raises(gate.GateError): gate.choose_artifact(values)


@pytest.mark.parametrize("name", ["../"+FILENAME, "nested/"+FILENAME, "C:\\"+FILENAME,
    "optuna-matlab-0.5.1.mltbx", "optuna-0.5.0-py3-none-win_amd64.whl", "optuna-matlab-0.5.0.zip"])
def test_archive_paths_and_version_cannot_be_substituted(name):
    with pytest.raises(gate.GateError): gate.unpack_addon(artifact(addon(), name), VERSION)


def test_duplicate_and_zip_bomb_members_fail():
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as archive:
        archive.writestr(FILENAME, b"a")
        with pytest.warns(UserWarning, match="Duplicate name"):
            archive.writestr(FILENAME, b"b")
    with pytest.raises(gate.GateError, match="duplicate"): gate.unpack_addon(data.getvalue(), VERSION)
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        archive.writestr(FILENAME, b"0"*100000)
    with pytest.raises(gate.GateError, match="size"): gate.unpack_addon(data.getvalue(), VERSION)


def test_addon_identity_is_checked(package):
    assert gate.addon_source(addon(), SOURCE, VERSION) == MEX_HASHES
    for data, message in [(addon(source="3"*40), "source SHA"), (addon(version="0.5.1"), "version"),
                          (addon(identifier="99999999-1111-2222-3333-444444444444"), "identifier"),
                          (addon(online="false"), "MATLAB Online"),
                          (addon(mac="true"), "Windows x64, Linux x64 and MATLAB Online only"), (addon(mex=pe_x64(b"other")), "MEX differs"),
                          (addon(start="R2024a"), "minimum MATLAB release"),
                          (addon(start="R2024a", release_extra=' x-start="R2026a"'), "minimum MATLAB release"),
                          (addon(release_extra=' x-end="R2026b"'), "minimum MATLAB release"),
                          (addon(platform_extra=' x-win="true"'), "Windows x64, Linux x64 and MATLAB Online only"),
                          (addon(platform_extra=' glnxa64="true"'), "Windows x64, Linux x64 and MATLAB Online only"),
                          # A namespaced duplicate must not stand in for the real attribute.
                          (addon(start="R2024a", release_extra=EXTRA_NS + ' extra:start="R2026a"'),
                           "minimum MATLAB release"),
                          (addon(mac="true", platform_extra=EXTRA_NS + ' extra:mac="false"'), "Windows x64, Linux x64 and MATLAB Online only"),
                          (addon(release_extra=EXTRA_NS + ' extra:note="x"'), "minimum MATLAB release"),
                          (addon(license=b"other license\n"), "fsroot/LICENSE"),
                          (addon(upstream=b""), "fsroot/upstream.json")]:
        with pytest.raises(gate.GateError, match=message): gate.addon_source(data, SOURCE, VERSION)


@pytest.mark.parametrize("missing", gate.REQUIRED_MEMBERS)
def test_every_required_addon_member_must_be_present(package, missing):
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as archive:
        for name, body in addon_members().items():
            if name != missing: archive.writestr(name, body)
    with pytest.raises(gate.GateError, match="Missing add-on member"):
        gate.addon_source(data.getvalue(), SOURCE, VERSION)


REQUIREMENTS_BODY = addon_members()["metadata/systemRequirements.xml"].decode()


@pytest.mark.parametrize("body,message", [
    (f"<systemRequirements {REQUIREMENTS_NS}><platformCompatibility/><platformCompatibility/>"
     f"</systemRequirements>".encode(), "ambiguous"),
    (b"<systemRequirements><platformCompatibility", "Invalid add-on metadata XML"),
    (b'<!DOCTYPE x [<!ENTITY a "a">]><systemRequirements/>', "DTD"),
    # Expanded element names: the right local names in another namespace are not the metadata.
    (REQUIREMENTS_BODY.replace("<systemRequirements ", "<other ").replace("</systemRequirements>", "</other>")
     .encode(), "root"),
    (REQUIREMENTS_BODY.replace(REQUIREMENTS_NS, 'xmlns="urn:other"').encode(), "root"),
    (REQUIREMENTS_BODY.replace("<platformCompatibility ", '<platformCompatibility xmlns="urn:other" ')
     .encode(), "ambiguous"),
    # Strict UTF-8: another encoding cannot hide a DTD from the scan.
    (('<?xml version="1.0" encoding="UTF-16"?><!DOCTYPE x [<!ENTITY a "a">]>'
      + REQUIREMENTS_BODY).encode("utf-16"), "UTF-8"),
    (('<?xml version="1.0" encoding="UTF-16"?>' + REQUIREMENTS_BODY).encode("utf-16-le"), "UTF-8"),
    (('<?xml version="1.0" encoding="ISO-8859-1"?>' + REQUIREMENTS_BODY).encode(), "UTF-8")])
def test_requirements_xml_must_be_well_formed_and_unambiguous(package, body, message):
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as archive:
        for name, value in addon_members().items():
            archive.writestr(name, body if name == "metadata/systemRequirements.xml" else value)
    with pytest.raises(gate.GateError, match=message):
        gate.addon_source(data.getvalue(), SOURCE, VERSION)


@pytest.mark.parametrize("changes,message", [
    ({"matlab": {k: v for k, v in MATLAB_FILES.items() if k != "+optuna/Study.m"}}, "missing"),
    ({"extra": {"fsroot/+optuna/Stray.m": b"x"}}, "extra"),
    ({"matlab": {**MATLAB_FILES, "+optuna/Study.m": b"classdef Other\nend\n"}}, "differs from the tagged source"),
    ({"extra": {"fsroot/cudart64_12.dll": b"x"}}, "forbidden native library"),
    ({"extra": {"fsroot/libmkl_rt.so": b"x"}}, "forbidden native library"),
    ({"linux_mex": elf_x64(machine=183)}, "not a Linux x86-64 shared library"),
    ({"linux_mex": elf_x64(b"different")}, "MEX differs"),
    ({"linux_mex": elf_x64(b"libcuda.so")}, "names a CUDA runtime: libcuda"),
    ({"mex": b"MZ not a PE image"}, "not a Windows x64 binary"),
    ({"mex": pe_x64(machine=0x014C)}, "not a Windows x64 binary"),
    ({"mex": pe_x64(b"imports CUDART64_12.dll")}, "names a CUDA runtime: cudart"),
    ({"mex": pe_x64(b"delay-load nvrtc64")}, "names a CUDA runtime: nvrtc")])
def test_addon_payload_is_exactly_the_tagged_matlab_tree(package, changes, message):
    with pytest.raises(gate.GateError, match=message):
        gate.addon_source(addon(**changes), SOURCE, VERSION)


def test_check_addon_mode_verifies_a_local_package(package, tmp_path, monkeypatch, capsys):
    (package / "pyproject.toml").write_text(f'[project]\nversion="{VERSION}"\n', encoding="utf8")
    candidate = tmp_path / FILENAME
    candidate.write_bytes(addon())
    monkeypatch.setattr("sys.argv", ["verify_publication.py", "--check-addon", str(candidate), "--source-sha", SOURCE])
    gate.main()
    assert json.loads(capsys.readouterr().out)["mex_sha256"] == MEX_HASHES
    monkeypatch.setattr("sys.argv", ["verify_publication.py", "--check-addon", str(candidate), "--source-sha", "3" * 40])
    with pytest.raises(gate.GateError, match="source SHA"):
        gate.main()


def test_unsafe_addon_member_path_is_rejected(package):
    data = io.BytesIO(addon())
    with zipfile.ZipFile(data, "a") as archive:
        archive.writestr("fsroot/../escape.m", b"x")
    with pytest.raises(gate.GateError, match="Unsafe add-on member path"):
        gate.addon_source(data.getvalue(), SOURCE, VERSION)


@pytest.mark.parametrize("field", ["artifact_id", "run_attempt", "source_sha", "mltbx_sha256", "mex_sha256", "tag_object_sha"])
def test_post_approval_identity_changes_cannot_resume(package, tmp_path, field):
    service = Services(); before = gate.verify(service, context(), 7, gate.digest(service.addon), tmp_path/"before")
    altered = copy.deepcopy(before); altered[field] = "changed"
    with pytest.raises(gate.GateError, match="Approved proof changed"):
        gate.verify(service, context(), 7, before["mltbx_sha256"], tmp_path/"after", altered)
    assert not (tmp_path/"after").exists()


def test_same_hash_can_resume_but_existing_different_bytes_cannot(package, tmp_path):
    service = Services(); expected = gate.digest(service.addon)
    service.release = {"tag_name": "v0.5.0", "draft": False, "prerelease": False,
                       "assets": [{"id": 55, "name": FILENAME, "state": "uploaded", "size": len(service.addon)}]}
    proof = gate.verify(service, context(), 7, expected, tmp_path/"same")
    assert proof["release_exists"] and proof["github_asset_exists"]
    service.asset = service.addon[::-1]
    with pytest.raises(gate.GateError, match="overwrite prohibited"):
        gate.verify(service, context(), 7, expected, tmp_path/"wrong-asset")


class Response:
    def __init__(self, body): self.body = body; self.headers = {"Content-Length": str(len(body))}
    def read(self, limit): return self.body[:limit]
    def __enter__(self): return self
    def __exit__(self, *unused): return False


class Opener:
    def __init__(self, results): self.results = iter(results); self.requests = []
    def open(self, req, timeout):
        self.requests.append(req); value = next(self.results)
        if isinstance(value, Exception): raise value
        return value


def redirect(target):
    headers = Message(); headers["Location"] = target
    return error.HTTPError("https://api.github.com/repos/owner/repo/actions/artifacts/31/zip", 302, "redirect", headers, None)


def test_github_authorization_is_removed_on_signed_download_redirect():
    opener = Opener([redirect("https://production.blob.core.windows.net/path?signature=secret"), Response(b"zip")])
    assert gate.Remote("not-a-real-token", opener).read(
        "https://api.github.com/repos/owner/repo/actions/artifacts/31/zip",
        binary=True, api_accept="application/vnd.github+json") == b"zip"
    assert opener.requests[0].get_header("Accept") == "application/vnd.github+json"
    assert opener.requests[1].get_header("Accept") == "application/octet-stream"
    assert opener.requests[0].get_header("Authorization") == "Bearer not-a-real-token"
    assert opener.requests[1].get_header("Authorization") is None
    assert all(req.get_method() == "GET" for req in opener.requests)


@pytest.mark.parametrize("url", ["http://api.github.com/x", "https://api.github.com.evil.test/x",
    "https://token@api.github.com/x", "https://api.github.com:444/x", "file:///tmp/x"])
def test_api_host_and_credentials_are_validated_before_io(url):
    opener = Opener([])
    with pytest.raises(gate.GateError): gate.Remote("token", opener).read(url)
    assert opener.requests == []


def test_untrusted_redirect_and_unknown_service_status_fail_closed():
    opener = Opener([redirect("https://evil.test/steal")])
    with pytest.raises(gate.GateError, match="host"):
        gate.Remote("token", opener).read("https://api.github.com/download", binary=True)
    assert len(opener.requests) == 1
    failure = error.URLError("offline")
    with pytest.raises(gate.GateError, match="absence is not established"):
        gate.Remote("token", Opener([failure])).json("/repos/owner/repo/releases/tags/v0.5.0", absent=True)


def test_pypi_is_not_an_approved_service_host():
    with pytest.raises(gate.GateError, match="host"):
        gate.Remote("token", Opener([])).read("https://pypi.org/pypi/optuna-matlab/0.5.0/json")


def test_download_size_bound_is_checked_before_consuming_body(monkeypatch):
    monkeypatch.setattr(gate, "MAX_ARCHIVE", 2)
    with pytest.raises(gate.GateError, match="too large"):
        gate.Remote("token", Opener([Response(b"big")])).read("https://api.github.com/download", binary=True)


@pytest.mark.parametrize("redirected", [False, True])
def test_absence_requires_initial_endpoint_404(redirected):
    endpoint = "https://api.github.com/download"
    missing = error.HTTPError(endpoint, 404, "missing", Message(), None)
    replies = [redirect("https://production.blob.core.windows.net/archive"), missing] if redirected else [missing]
    opener = Opener(replies)
    if redirected:
        with pytest.raises(gate.GateError, match="absence is not established"):
            gate.Remote("token", opener).read(endpoint, binary=True, absent=True)
        assert len(opener.requests) == 2
    else:
        assert gate.Remote("token", opener).read(endpoint, binary=True, absent=True) is None


@pytest.mark.parametrize("bad", [None, "", "sha256:", "sha256:" + "g"*64, "md5:" + "0"*64, 42])
def test_artifact_digest_is_mandatory_and_valid(package, tmp_path, bad):
    service = Services()
    if bad is None:
        service.artifacts[0].pop("digest")
    else:
        service.artifacts[0]["digest"] = bad
    with pytest.raises(gate.GateError, match="Missing or invalid artifact archive digest"):
        gate.verify(service, context(), 7, gate.digest(service.addon), tmp_path/"out")
    assert not (tmp_path/"out").exists()


def test_valid_but_different_artifact_digest_is_rejected(package, tmp_path):
    service = Services(); service.artifacts[0]["digest"] = "sha256:" + "0"*64
    with pytest.raises(gate.GateError, match="Artifact archive digest mismatch"):
        gate.verify(service, context(), 7, gate.digest(service.addon), tmp_path/"out")
    assert not (tmp_path/"out").exists()


@pytest.mark.parametrize("version,ok", [("1.2.3", True), ("1.2.3.4", False),
    ("1.2", False), ("1.2.3.4.5", False), ("1.2.3a1", False), ("1.2.3.post1", False)])
def test_release_tag_requires_three_part_version(version, ok):
    ctx = dict(context(), ref="refs/tags/v" + version)
    if ok:
        assert gate.ref_identity(ctx, version)[1] == "v" + version
    else:
        with pytest.raises(gate.GateError, match="Invalid release version"):
            gate.ref_identity(ctx, version)


def test_package_version_rejects_mismatched_upstream_pin(package):
    (gate.PACKAGE / "upstream.json").write_text('{"optuna":"0.5.1"}', encoding="utf-8")
    with pytest.raises(gate.GateError, match="Package version must equal the upstream Optuna pin"):
        gate.package_version()
