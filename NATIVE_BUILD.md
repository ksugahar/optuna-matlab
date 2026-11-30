Shared native build
===================

This repository is the standalone MATLAB add-on. The package is CPU-only
and MATLAB-only: Python users run upstream Optuna directly.
`native/optuna_kernels.cpp` and `native/optuna_kernels.hpp` (namespace
`optuna_kernels`) hold the C++/OpenMP kernels. CMake archives them once as
`optuna_kernels` and links that archive into the plain MATLAB MEX
`optuna_mex`. The build targets Windows x64 only. No Python extension, CUDA
source, CUDA runtime, MATLAB GPU library or alternate compiler fallback exists.

Build
-----

The build entry is `tools/build_native.ps1`, with explicit `-Python`,
`-MatlabRoot` and `-BuildDirectory` paths; it calls `tools/build_native.py`
(Python only drives the build). One CMake run with Ninja and MSVC 14.44 x64 at
an explicit `cl.exe` path builds the archive and `optuna_mex`. The builder
rejects compiler override variables and requires a clean exact source
checkout. It stages the public receipt `native_build.json`
(build route `host-cxx-shared-library`, wrapper `plain-msvc-mex`, archive,
object and MEX hashes) without host paths.
`buildOptunaMex(python,buildDirectory)` is a thin MATLAB launcher for the same
script.

Verification
------------

MATLAB checks the built MEX against the stored upstream oracles:
`tests/matlab/test_optuna_native_cpu.m` (densities, model construction, build
boundary, RNG restoration on failure) and
`validation_test/optimization/validate_optuna_tpe_selection.m` (TPE selection).
The full MATLAB upstream tests still guard host RNG state and consumption,
candidate ordering and first-maximum ties. Mathematical rules and thresholds
must not be relaxed to accommodate a changed compiler, layout or lifecycle
behavior.

No MATLAB, NGSolve or TaskManager type enters the kernel library.

CI and add-on
-------------

The build job builds the MEX once and packages it with the MATLAB tree as one
Windows x64 `.mltbx`. The packager refuses a MEX whose hash differs from the
receipt. On the fresh package, `tools/verify_publication.py --check-addon`
requires the payload to be exactly the checked-out `matlab/` tree plus the MEX,
its receipt, `upstream.json`, LICENSE and NOTICE, a Windows x64 MEX that names no
CUDA runtime, and no solver or CUDA library. The installed add-on job installs
that exact `.mltbx` and verifies its SHA-256 against the build job's output.
All of this is CPU work.

CMake>=3.20 and ninja follow existing build metadata and CI. Complete
dependency redistribution closure remains a publication audit, separate from a
successful build or runtime check.

Private primitive inputs are host vectors in row-major sample order;
categorical samples use the kernel's explicit one-based convention.
`log_pdf(samples, specs)` returns densities and
`best(candidates, below, above)` returns a zero-based candidate index; the
public MATLAB API is unchanged. Invalid sample and shape inputs are rejected.
`statistics()` reports the build route and the CPU call counters.
