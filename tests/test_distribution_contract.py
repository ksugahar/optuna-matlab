"""Optuna distribution source contracts.

Guards: Package version, declared MATLAB payload, oracle provenance and native
distribution boundaries drifting from their declared contracts.
Assumes: Package source alone with existing upstream-generated fixtures and
MATLAB sources; numerical execution and release acceptance are separate gates.
"""

from __future__ import annotations

import importlib.util
import hashlib
import html
import ast
import json
import os
import re
import subprocess
import tomllib
from pathlib import Path
from types import SimpleNamespace

import pytest
from packaging.requirements import Requirement
from packaging.utils import canonicalize_name

PACKAGE_ROOT = Path(__file__).resolve().parents[1]


PUBLICATION_SPEC = importlib.util.spec_from_file_location(
    "radia_optuna_publication", PACKAGE_ROOT / "tools/verify_publication.py"
)
assert PUBLICATION_SPEC is not None and PUBLICATION_SPEC.loader is not None
publication = importlib.util.module_from_spec(PUBLICATION_SPEC)
PUBLICATION_SPEC.loader.exec_module(publication)


CUDA_RUNTIME_MARKERS = ("cudart", "nvcuda", "libcuda", "cublas", "nvrtc")


def test_distribution_metadata_declares_a_cpu_only_package():
    """Guards: a CUDA runtime extra, keyword or dependency returning to metadata.

    Assumes: pyproject.toml alone; the binary byte scan lives in tools/verify_publication.py.
    """
    project = tomllib.loads((PACKAGE_ROOT / "pyproject.toml").read_text(encoding="utf-8"))["project"]
    extras = project.get("optional-dependencies", {})
    assert "native" not in extras, f"actual extras {sorted(extras)}, expected no 'native' extra"
    requirements = [Requirement(value) for value in project.get("dependencies", [])]
    requirements += [Requirement(value) for values in extras.values() for value in values]
    vendor = [str(r) for r in requirements if canonicalize_name(r.name).startswith("nvidia-")
              or "cuda" in canonicalize_name(r.name)]
    assert not vendor, f"actual CUDA requirements {vendor}, expected none"
    keywords = {keyword.lower() for keyword in project.get("keywords", [])}
    assert not keywords & {"cuda", "gpu"}, f"actual keywords {sorted(keywords)}"
    description = project["description"]
    assert "CPU" in description and not any(
        word in description.lower() for word in ("cuda", "gpu")), description


def test_package_carries_no_python_execution_route():
    """Guards: the retired Python binding, Linux build or Flow2 route returning.

    Assumes: Python users run upstream Optuna; this package ships MATLAB only.
    """
    retired = [name for name in (
        "native/optuna_python.cpp", "src", "setup.py", "tools/build_linux_python.py",
        "tools/flow2", "validation_test/validate_kernels.py", "validation_test/validate_binding_parity.m",
        "validation_test/benchmark_flow2_ask.py") if (PACKAGE_ROOT / name).exists()]
    assert not retired, f"actual retired paths {retired}, expected none"
    project = tomllib.loads((PACKAGE_ROOT / "pyproject.toml").read_text(encoding="utf-8"))
    assert not {"build-system", "tool"} & set(project), f"actual tables {sorted(project)}"
    assert "scripts" not in project["project"], project["project"]["scripts"]


def test_api_coverage_is_reproducible_and_names_real_matlab_packages(monkeypatch, tmp_path):
    path = PACKAGE_ROOT / "tools/generate_optuna_api_coverage.py"
    spec = importlib.util.spec_from_file_location("optuna_coverage_audit", path)
    assert spec is not None and spec.loader is not None
    generator = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(generator)
    committed = json.loads(generator.DESTINATION.read_text(encoding="utf-8"))
    assert committed["upstream_oracle_sha256"].lower() == hashlib.sha256(
        generator.ORACLE_PATH.read_bytes().replace(b"\r\n", b"\n").replace(b"\r", b"\n")
    ).hexdigest()
    regenerated = json.loads(json.dumps(generator.build_coverage()))
    assert committed == regenerated, "Regenerate Optuna API coverage."
    serialized = json.dumps(generator.build_coverage(), indent=2, sort_keys=True) + "\n"
    assert generator.DESTINATION.read_bytes().replace(b"\r\n", b"\n") == serialized.encode()
    unrelated = ast.parse('server.stop(0); other.params; names = "stop"')
    assert not generator._qualified_optuna_references(unrelated)
    actual = ast.parse('optuna.study.Study.stop(study)')
    assert "optuna.study.Study.stop" in generator._qualified_optuna_references(actual)
    assert not generator._oracle_sections_for("optuna.study.Study.stop")
    assert not committed["full_compatibility_complete"]
    entries = [e for e in committed["entries"] if e["kind"] != "module"]
    for entry in entries:
        name = entry["matlab_name"]
        if name is None:
            continue
        parts = name.split(".")
        if entry["kind"].startswith("class-"):
            parts = parts[:-1]
        source = PACKAGE_ROOT / "matlab"
        for package in parts[:-1]:
            source /= "+" + package
        assert (source / (parts[-1] + ".m")).is_file(), name
    # Public package scan ignores private helpers and recognizes @Class layout.
    private = tmp_path / "private"
    private.mkdir()
    (private / "hidden.m").write_text("function hidden()\nend\n", encoding="utf-8")
    legacy = tmp_path / "@Legacy"
    legacy.mkdir()
    (legacy / "Legacy.m").write_text("classdef Legacy\nend\n", encoding="utf-8")
    (legacy / "step.m").write_text("function step(obj)\nend\n", encoding="utf-8")
    monkeypatch.setattr(generator, "MATLAB_DIRECTORY", tmp_path)
    assert generator._matlab_qualified_names() == {"Legacy": "optuna.Legacy"}
    names, members = generator._matlab_surface()
    assert names == {"Legacy"}
    assert "step" in members["Legacy"]


def test_constructor_defaults_are_audited_against_the_pinned_oracle():
    """Every upstream constructor default is compared, or declared, or open.

    The API inventory records classes and their public members but not
    __init__, so before this audit a changed constructor default was invisible
    to the coverage gate while changing every seeded result. Optuna 5.0 is
    that case: TPESampler moved multivariate from False to None and
    constant_liar from False to True, and only the second had a named test.
    """
    oracle = json.loads(
        (PACKAGE_ROOT / "oracles/optuna_oracle.json").read_text(
            encoding="utf-8"
        )
    )
    record = oracle["constructor_defaults"]
    recorded = sum(
        len(parameters)
        for classes in record["modules"].values()
        for parameters in classes.values()
    )
    assert recorded == record["parameter_count"]
    assert record["parameter_count"] > 0

    coverage = json.loads(
        (PACKAGE_ROOT / "matlab/optuna_api_coverage.json").read_text(encoding="utf-8")
    )
    audit = coverage["constructor_default_audit"]

    # Every audited parameter lands in exactly one bucket.
    accounted = (
        audit["matched_count"]
        + audit["declared_equivalent_count"]
        + audit["declared_not_implemented_count"]
        + audit["declared_divergent_count"]
    )
    assert accounted > 0
    assert len(audit["declared_equivalences"]) == audit["declared_equivalent_count"]
    assert (
        len(audit["declared_not_implemented"])
        == audit["declared_not_implemented_count"]
    )
    assert len(audit["declared_divergences"]) == audit["declared_divergent_count"]

    # Every declaration states a reason; an empty one is not a declaration.
    for table in (
        "declared_equivalences",
        "declared_not_implemented",
        "declared_divergences",
    ):
        for name, reason in audit[table].items():
            assert reason.strip(), f"{table}[{name}] declares no reason"

    # A divergence is a recorded defect, not an equivalence. A new one must
    # fail here instead of being absorbed into a table; fixing one only
    # shrinks the set, and the generator then rejects the stale declaration.
    assert set(audit["declared_divergences"]) <= {
        "FanovaImportanceEvaluator.seed",
        "MeanDecreaseImpurityImportanceEvaluator.seed",
        "Terminator.improvement_evaluator",
    }


SIMULINK_ENTRY_POINTS = (
    "+optuna/SimulinkRunner.m",
    "+optuna/+internal/runSimulinkInput.m",
    "+optuna/+internal/setupSimulinkWorker.m",
    "+optuna/+simulink/buildOptunaBlock.m",
    "+optuna/+simulink/buildOptunaStudyBlock.m",
    "+optuna/+simulink/makeMonitorHeaderBusObject.m",
    "+optuna/+simulink/makeOptunaMonitorBusObject.m",
    "+optuna/+simulink/buildOptunaTeachingModel.m",
    "+optuna/+simulink/reviewOptunaStudy.m",
    "+optuna/+simulink/applyOptunaTrial.m",
    "+optuna/+simulink/optunaSFunction.m",
    "+optuna/+simulink/optunaRuntimeStore.m",
    "+optuna/+simulink/addOptunaMonitor.m",
    "radia_optuna_sfun.m",
    "radia_optuna_teaching.slx",
)


def test_standalone_simulink_entry_points_exist():
    """Guards: loss of any packaged MATLAB/Simulink entry point."""
    source = PACKAGE_ROOT / "matlab"
    missing = [relative for relative in SIMULINK_ENTRY_POINTS if not (source / relative).is_file()]
    assert not missing, f"actual missing entry points {missing}, expected none"


def test_native_source_boundary_is_cpu_only_matlab_free_and_uses_one_archive():
    """Guards: CUDA sources, toolchains or MATLAB headers re-entering the shared kernels.

    Assumes: native sources and build recipes as text; compilation, the binary
    import scan and numerical agreement are separate build and validation gates.
    """
    native = PACKAGE_ROOT / "native"
    device_sources = sorted(p.name for p in native.iterdir() if p.suffix.lower() in {".cu", ".cuh"})
    assert not device_sources, f"actual device sources {device_sources}, expected none"
    removed = [name for name in ("optuna_cuda.cu", "optuna_cuda.hpp", "optuna_host.cpp",
                                 "optuna_runtime.hpp", "optuna_python_runtime.cpp",
                                 "optuna_matlab_runtime.cpp") if (native / name).exists()]
    assert not removed, f"actual retired native files {removed}, expected none"
    for name in ("optuna_kernels.cpp", "optuna_kernels.hpp"):
        text = (native / name).read_text(encoding="utf-8")
        assert '"mex.h"' not in text and "mxGPU" not in text and "TaskManager" not in text, name
    cmake = (PACKAGE_ROOT / "CMakeLists.txt").read_text(encoding="utf-8")
    assert "matlab_add_mex" in cmake and "LINK_TO optuna_kernels" in cmake
    assert "pybind11" not in cmake.lower() and "Python" not in cmake
    assert "find_package(NGSolve" not in cmake
    recipes = {name: (PACKAGE_ROOT / name).read_text(encoding="utf-8") for name in (
        "CMakeLists.txt", "tools/build_native.py", "tools/build_native.ps1")}
    # The kept oracle file names are fixture identities, not CUDA references.
    kept_names = ("optuna50_cuda_oracle.json", "optuna_cuda_density_oracle.json")
    leaks = {}
    for name, text in recipes.items():
        for kept in kept_names:
            text = text.replace(kept, "")
        leaks[name] = [word for word in ("cuda", "nvcc", "gpumexbinder", "cudart", "libdevice")
                       if word in text.lower()]
    assert not any(leaks.values()), f"actual CUDA references {leaks}, expected none"
    compiler = recipes["tools/build_native.py"]
    assert "host-cxx-shared-library" in compiler and "--target','optuna_mex'" in compiler
    assert "--stage" not in compiler and "pybind11" not in compiler
    assert not (PACKAGE_ROOT / "tools/build_mexcuda.m").exists()
    assert not (PACKAGE_ROOT / "validation_test/runtime_lifecycle.py").exists()


def test_addon_verifier_scans_the_mex_for_cuda_imports():
    """Guards: the add-on verifier losing its CUDA import byte scan or its solver-boundary names."""
    assert tuple(publication.CUDA_RUNTIME_MARKERS) == tuple(m.encode() for m in CUDA_RUNTIME_MARKERS)
    for forbidden in ("radia_mex", "ngsolve", "netgen", "mkl_", "radia_pybind"):
        assert forbidden in publication.FORBIDDEN_NAME_PARTS, forbidden


def test_native_builder_rejects_external_compiler_overrides():
    spec=importlib.util.spec_from_file_location('optuna_build_boundary',PACKAGE_ROOT/'tools/build_native.py')
    module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
    module.reject_compiler_overrides({})
    for key in ('CL','_CL_','CFLAGS','CXXFLAGS'):
        with pytest.raises(RuntimeError,match='Unsupported compiler override'):
            module.reject_compiler_overrides({key:'unapproved'})


def test_upstream_notices_and_trademark_attribution_are_checked():
    notices = (PACKAGE_ROOT / "THIRD_PARTY_NOTICES.md").read_text(
        encoding="utf-8"
    )
    assert "Copyright (c) 2018 Preferred Networks, Inc." in notices
    assert "Copyright (c) 2025 Preferred Networks, Inc." in notices
    assert (
        "Optuna, the Optuna logo and any related marks are trademarks of "
        "Preferred Networks, Inc."
    ) in notices
    assert "independent, unofficial project" in notices
    assert "not affiliated with, sponsored by, or endorsed by" in notices
    assert "does not use the Optuna logo" in notices
