# optuna-matlab (unofficial)

This project builds on the work of Preferred Networks, Inc. (PFN) and the
Optuna community. We are grateful to them for creating, maintaining, and
openly sharing [Optuna](https://optuna.org). Its define-by-run search spaces,
sampling algorithms, and trial-pruning methods form the basis of this work.

`optuna-matlab` is an independent, unofficial implementation of selected Optuna algorithms and study workflows for MATLAB and Simulink.
The port is tested against the pinned [upstream release](https://github.com/optuna/optuna).
Please cite the Optuna KDD 2019 paper as listed in [CITATION.cff](CITATION.cff).
Python users can use upstream Optuna directly.

For agent-assisted examples, use the optional [optuna-matlab skill](skills/optuna-matlab/SKILL.md) with the official MathWorks MATLAB MCP.

![Optuna Study block and Study Dashboard showing the optimization results](matlab/doc/simulink-block-results.png)

Seeded TPE example run with seed 20260829 and 12 trials.

## Install and run

Download the `.mltbx` for Windows x64 and Linux x64 from [GitHub Releases](https://github.com/ksugahar/optuna-matlab/releases) and open it in MATLAB R2026a or later.

```matlab
study = optuna_tune_function(); disp(study.bestSolution())
```

Open **Getting Started** from the installed add-on in MATLAB, or run:

```matlab
open(fullfile(fileparts(fileparts(which("optuna.nativeStatus"))), "doc", "GettingStarted.mlx"))
```

With Simulink installed, try the bundled study block with `optuna_tune_simulink()`.
For a multi-objective example, run `optuna_pareto_example()`.
The add-on supports desktop MATLAB on Windows x64 and Linux x64, and MATLAB Online.

### Multi-objective TPE

This seeded MATLAB study minimizes both `f1 = x^2 + y^2` and
`f2 = (x-2)^2 + y^2` over `x` in [-1, 3] and `y` in [-1, 1].
The analytic Pareto front occurs at `y = 0` for `0 <= x <= 2`.

![Multi-objective TPE trial objectives with the nondominated trials highlighted and the analytic Pareto front overlaid](matlab/doc/motpe-pareto-front.png)

Light markers show all 80 trial outcomes. Blue markers highlight the
nondominated trials returned by `study.best_trials`. The line shows the
analytic front.

```matlab
study = optuna.create_study(directions=["minimize","minimize"], ...
    sampler=optuna.TPESampler(Seed=20261205));
study.optimize(@objectives, 80);
front = study.best_trials;

function values = objectives(trial)
x = trial.suggest_float("x", -1, 3);
y = trial.suggest_float("y", -1, 1);
values = [x^2 + y^2, (x-2)^2 + y^2];
end
```

[The figure generator](tools/generate_motpe_pareto_image.m) runs this study
against the CI-built Linux add-on and renders the plot.

### MATLAB Online

1. Download the `.mltbx` from [GitHub Releases](https://github.com/ksugahar/optuna-matlab/releases).
   For an unreleased build, download `optuna-matlab-mltbx` from the corresponding
   [CI run](https://github.com/ksugahar/optuna-matlab/actions) while signed in to GitHub,
   then extract the ZIP. CI artifacts expire.
2. Open [MATLAB Online](https://matlab.mathworks.com) and upload the `.mltbx`
   to the root of MATLAB Drive. Wait until the upload finishes.
3. Run the following commands, replacing the package filename if needed:

```matlab
version  % R2026a or later; tested online with R2026b Update 2
mexext   % mexa64
addon = matlab.addons.install('/MATLAB Drive/optuna-matlab-<version>.mltbx');
which optuna_mex  % /MATLAB Add-Ons/.../optuna_mex.mexa64

s = optuna.create_study();
s.optimize(@(t) t.suggest_float('x',-1,1)^2, 15);
fprintf('best = %.3g\n', s.best_value)

s2 = optuna.create_study(sampler=optuna.TPESampler(Seed=1));
s2.optimize(@(t) (t.suggest_float('x',-5,5)-2)^2, 30);
fprintf('TPE best = %.3g\n', s2.best_value)

status = optuna.nativeStatus();
disp(status)  % mex_available = 1; missing_commands is empty
```

Use `optuna.TPESampler(Seed=1)`, rather than the Python namespace
`optuna.samplers.TPESampler`. No compiler or Python installation is needed
for these examples. MATLAB Online runs the prebuilt Linux `.mexa64`; Windows
`.mexw64` binaries cannot run there, and Online does not support building
MEX files with `mex`.

A MATLAB Online smoke check on 2026-12-05 installed the CI-built add-on, loaded the
Linux MEX, and completed both examples. The 15-trial example returned
`9.25874e-06` (unseeded, so results vary); the seeded TPE example returned
`0.00605574`. This confirms installation and these native optimization paths.

A second MATLAB Online check on 2026-12-05 (R2026b Update 2, no Python
configured) ran the Simulink study block with TPE:

```matlab
count = optuna_tune_simulink()   % 12
```

It also built the `quadratic` teaching model with
`optuna.simulink.buildOptunaTeachingModel`, ran it with `sim`, and reviewed the
saved study with `optuna.simulink.reviewOptunaStudy`: 12 trials (7 complete,
5 pruned, 0 failed), HDF5 storage, the mask (TPE, median pruner, 12-trial
budget) and the Study Dashboard after the run all worked. Running from the
toolbar, live updates during a run and multi-objective TPE were not checked
online.

The optional Python GP backend, importance and other Python-backed features need their
separate Python dependencies and were not included in these checks; the
Simulink blocks reject GP and scrambled QMC by design.

Optionally inspect the installed binary's SHA-256:

```matlab
system(['sha256sum "' which('optuna_mex') '"']);
```

Compare it with the Linux MEX hash in the matching CI build receipt; hashes
change between builds. To remove this installation later, use
`matlab.addons.uninstall(addon.Identifier)`.

### Native CPU implementation

optuna-matlab is CPU-only and MATLAB-only. One shared native kernel library
(C++ with OpenMP) implements the TPE Parzen densities, candidate scoring and
first-maximum selection in double precision, linked into the plain MATLAB MEX
gateway `optuna_mex`. The release is one MATLAB add-on (`.mltbx`) on GitHub Releases. It carries the
MATLAB/Simulink tree and MEX binaries for Windows x64 and Linux x64. Native Random, TPE, CMA-ES, NSGA-II/III,
GP (Matérn-5/2 ARD), Sobol and Halton QMC and pruners run without Python. The optional upstream-python GP backend, importance, storage bridges
and upstream visualization use Python 3.12 with pinned Optuna. No CUDA runtime, GPU code path or device selection exists,
and the package depends on no NVIDIA library. See
[NATIVE_BUILD.md](NATIVE_BUILD.md) for the build and its tested scope.

Compatibility tests against pinned upstream Optuna check absolute density error
(1e-10), absolute candidate-value error (5e-11), exact RNG consumption, and exact
tie selection.

Study/Trial management, history selection/gathering, ordered mixture weights,
seeded random consumption and candidate generation remain ordered host work.
Native observation-built TPE models construct numerical bandwidths,
categorical probabilities and density normalizers in the shared kernels;
caller-supplied estimators retain their existing construction boundary.
Ordered random consumption remains serial. MATLAB users do not need Python;
optional upstream-backed features retain their requirements below.
`api.info` reports the build route (`host-cxx-shared-library`) and the CPU
call counters, so the executed path can be checked.

CPU density parallelizes independent candidate rows when there are at least
256 candidates or `candidates * mixture_components * dimensions >= 16384`,
provided more than one OpenMP worker is available. The team is bounded by the
candidate count. Component summation and first-maximum selection remain ordered.
Set `OMP_NUM_THREADS` before starting MATLAB or Python; `api.info` reports
`cpu_parallel_density_calls` and `cpu_max_density_threads` to verify actual use.
CPU density reuses the constructor's ordered normalizers and prepares
log-sigma once per model; `cpu_preparation_calls` and
`cpu_cached_normalizer_values` verify this.

Study history remains fully in host memory. Public tables are generated on
demand from column stores; TPE does not materialize tables on every proposal.
Independent sampling uses the original column scan for histories below 512
trials. Larger histories index parameter rows by their exact names, append
new rows to that index, and preserve chronological observation order.
Single-parameter histories use the existing columns directly. For a single
objective with at least 512 completed trials and multiple parameters,
without pruning, constraints or a custom Gamma function, TPE also
reuses the global good-trial split between parameter requests until the
trial count or states change. Other splits retain their existing computation.
These caches do not discard trials or change RNG consumption. They are
rebuilt after loading saved history.

An empty `StoragePath` performs no persistence. To retain explicit checkpoints
without writing a complete HDF5 snapshot at each mutation, configure
`StoragePath` with `AutoSave=false`, then call `study.save()` at the required
checkpoint boundaries. Unsaved progress is lost if the process exits; the
default automatic persistence contract is unchanged. Additional RAM retains
more history, but does not remove serialization or synchronous storage costs.

Any speed statement for the CPU kernels needs its own measurement on the exact
add-on; timings are diagnostic and never gate.

Use the same TPE from MATLAB or the included masked Simulink
study block and `SimulinkRunner`. Simulink is optional for MATLAB-only use.

Use the CPU kernel build described in [NATIVE_BUILD.md](NATIVE_BUILD.md).
The focused MATLAB acceptance covers upstream density/selection checks, exact
random consumption and the CPU call counters. This is correctness evidence;
formal speed comparisons use an idle machine.

`optuna-matlab` is an independent, separately distributed MATLAB optimization
component from the standalone optuna-matlab repository. It installs the `optuna` MATLAB
namespace, the 21-command `optuna_mex`, and checked compatibility contracts
that use stored fixtures generated from pinned Optuna and live same-process
comparisons for selected GP, constraint and termination cases. Its checked public inventory contains
812 present entries: 108 are oracle-verified in the checked coverage ledger
and 704 remain assertion-mapped. All 401 required entries are present;
79 have recorded oracle mappings and 322 still require that evidence.
Full API compatibility verification is therefore incomplete. Focused TPE
oracle tests certify their exercised cases, rather than the entire API. It
uses only its own standalone native library.

The pinned Optuna release is also the algorithmic source of truth: native MATLAB and MEX
paths preserve its equations, transforms, state updates, boundary handling,
defaults, extension points, and seeded random-consumption order. The active
implementation follows the pinned upstream design; removed 4.x APIs and state shims
are not kept. MATLAB vectorization, parallel trial
scheduling, table/HDF5 persistence, and Simulink telemetry are performance and
workflow extensions around that common algorithm rather than alternative
default optimizers.

Optional upstream Python features run through upstream Optuna:

```powershell
python -m pip install "optuna==<pinned version in upstream.json>"
```

Install the pinned upstream Python stack (the `upstream` list in `pyproject.toml`; the Optuna version is in `upstream.json`) when the optional upstream-python GP backend,
scrambled-QMC, importance, advanced terminators, storage transports,
visualization, or lazy integration exports need the pinned upstream Python,
SciPy, and PyTorch stack. Individual visualization and integration targets
retain the same optional third-party dependencies as upstream Optuna.

After installing the add-on, use the upstream-shaped API:

```matlab
study = optuna.create_study( ...
    sampler=optuna.TPESampler(Seed=42));
study.optimize(@(trial) (trial.suggest_float("x", -2, 2) - 0.25)^2, 100);
```

For a Global Optimization Toolbox-shaped MATLAB workflow, use parameter
objects and a persistent session:

```matlab
p = optuna.OptimizationParameter("Kp", ...
    Value=1, Minimum=0, Maximum=10);
options = optuna.optimoptions("optuna", ...
    Sampler="tpe", Pruner="median", Seed=42, MaxTrials=50);
[x,fval,exitflag,output] = optuna.optimize(@myObjective,p,options);

session = optuna.OptimizationSession(@myObjective,p,options);
session.start(); session.runNext(); session.pause();
session.resume(); session.run();
```

Generic Simulink optimization is part of the standalone contract.
`optuna.SimulinkRunner` configures `Simulink.SimulationInput` objects,
runs the model, extracts objectives and constraints, classifies failed trials,
and records reproducible execution metadata.

The add-on ships two deliberately separated Simulink interfaces. The default
`optuna.simulink.buildOptunaStudyBlock` facade exposes only `start`, `cancel`,
`best`, `status`, `progress`, and `best trial`. Sampler, seed, pruner, bounds,
budget, storage, study review, and trial application live in its mask, so a
student can compare configurations, extend a saved study, and apply a result
without rewiring the model. The complete six-input/eighteen-output
`optuna.simulink.buildOptunaBlock` Level-2 runtime remains available as an
advanced interface. `optuna.simulink.addOptunaMonitor` remains available where
wired Scope/XY telemetry is genuinely useful.

Both block interfaces require MATLAB/MEX sampling at step time. Their `auto`
route uses TPE for small fixed-numeric budgets where batch routing selects GP.
Explicit GP uses the native backend. The Python GP backend and scrambled QMC
(the short-name `qmc` route) are rejected at step time. User objective callbacks
remain responsible for obeying the same step-time boundary.

`optuna_teaching.slx` and
`optuna.simulink.buildOptunaTeachingModel` provide known-optimum, Pareto, and
pruned/failed student exercises. See
[`OPTUNA_SIMULINK_LAB.md`](OPTUNA_SIMULINK_LAB.md). These exercises do not
require Global Optimization Toolbox or Simulink Design Optimization.

The MATLAB distribution includes `optuna_mex.mexw64` for Windows x64 and
`optuna_mex.mexa64` for Linux x64. Native Random/TPE/evolutionary/pruner workflows do not
start Python. Install the pinned upstream Python stack (the `upstream` list in `pyproject.toml`; the Optuna version is in `upstream.json`) for features intentionally
executed through pinned upstream Python packages, including parameter importance, and the optional Python GP backend.

The native sampler surface includes unified scalar and multi-objective TPE,
automatic multivariate selection, concurrent-RUNNING constant liar, named
constraints, polynomial mutation, source-trial/separable/margin/learning-rate
CMA-ES modes, and deterministic Sobol generation through 21,201 dimensions. Scrambled
Sobol and Halton match the seeded SciPy 1.17.1 sequences. The Sobol path uses a
checked binary conversion of SciPy 1.17.1's Joe--Kuo criterion-6 direction
numbers and does not import Python or SciPy at MATLAB runtime.

### Gaussian-process sampling

`optuna.GPSampler` defaults to the MATLAB-native backend. It uses the upstream
Matérn-5/2 ARD kernel for single- and multi-objective studies, named constraints,
and mixed search spaces without starting Python. Set `Backend="upstream-python"`
to run the pinned upstream sampler in batch studies.

HDF5/table persistence remains a MATLAB extension. `optuna.RDBStorage`
writes a study straight into an upstream Optuna storage through the pinned
upstream Python stack. `optuna.export_study` and
`optuna.import_study` keep a versioned JSON handoff between MATLAB
sessions:

```matlab
optuna.export_study(study, Path="study.json")
restored = optuna.import_study("study.json");
```

`optuna.import_study` restores trial states, original
parameter and attribute names, distributions, intermediate values,
constraints, metric names, and study attributes. This is an explicit handoff,
not a per-trial Python fallback.

## Upstream attribution

This is an independent, unofficial project. It is not affiliated with,
sponsored by, or endorsed by Preferred Networks, Inc. or the Optuna project.
It does not use the Optuna logo or present itself as an official Optuna
distribution.

Optuna, the Optuna logo and any related marks are trademarks of Preferred Networks, Inc.

Optuna and the official `optuna/optuna-mcp` server are separate MIT-licensed
upstream projects and are not bundled in this add-on. See
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) for their copyright and
license notices and for the SciPy Sobol direction-data notice. Shared MCP
Study/Trial/visualization operations remain owned by the official server.

## Release boundary

CI builds and verifies a distinct `optuna-matlab-mltbx` artifact. A
`v<version>` tag may publish only that exact CI add-on, after
rechecking its tag, version, API inventory, MEX inventory, and dependency
boundary, including the bundled third-party notice. The verifier requires the
add-on payload to be exactly the tagged `matlab/` tree, byte for byte, plus the
two built MEX binaries, their native receipts, `upstream.json`, LICENSE, NOTICE
and THIRD_PARTY_NOTICES.md. The verifier checks the Windows x64 PE and Linux x64
ELF binaries and rejects CUDA runtime names and bundled solver libraries. Matching version and file counts alone are not sufficient. CI runs
the same content checks on the freshly packaged add-on.

![TPE on Rosenbrock and the NSGA-II front on ZDT1](matlab/doc/toolbox-preview.png)

The Rosenbrock panel shows the median best-so-far objective and the
interquartile range over five seeds. The ZDT1 panel zooms in on one NSGA-II
run and labels the number of points outside the plotted range.

### Release qualification

For a release, dispatch `optuna-matlab.yml` on `main`. GitHub-hosted Windows
and Ubuntu jobs build each MEX and run the MATLAB oracle suites. A hosted
packaging job verifies the two MEX hashes and builds one add-on. The Windows
MATLAB/Simulink acceptance and Linux smoke test install and uninstall that same
add-on after checking its SHA-256. The release workflow publishes the verified
CI artifact after approval in the `github-release` environment.

## Native execution boundary

The CPU kernels build into one static archive that plain `optuna_mex` links
(see NATIVE_BUILD.md). The MEX links no CUDA runtime or MATLAB GPU library.

Parzen numerical/categorical mixture densities and univariate/joint/grouped
TPE candidate densities and selection execute in FP64 host kernels.
Study/Trial management, stateful random-number consumption, candidate
generation and Pareto/Sobol remain host operations. Selection tie-breaking
stays ordered. RNG state is restored on failed candidate evaluation.
`api.info` reports this boundary and the build route; MATLAB rejects a MEX
whose build route or command list differs from the expected one.

The oracle remains the pinned Optuna release. Speedup and sampler coverage
require separate measurements.

## TPE estimator contract

Optuna 5 unified TPESampler owns both objective modes. Use shared weighted Parzen mixtures, hypervolume-contribution below weights, explicit prior, below-mixture sampling and log l(x)-log g(x) selection.  Joint sampling follows upstream bandwidth and RNG oracles; conditional/changed distributions outside the intersection sample independently.


Owner-authored code is licensed under Apache-2.0 for this release.
See LICENSE, NOTICE and THIRD_PARTY_NOTICES.md. Third-party code and assets
retain their original licenses; previously published artifacts are unchanged.


### Compatibility evidence

`oracles/evidence_manifest.json` names the stored upstream oracle inputs and
the two MATLAB compatibility ledgers, with SHA-256 over LF-normalized bytes.
It identifies stored source files, not a new validation run. The add-on does
not carry the oracles or their producers; packaging and verification never
regenerate expectations.

## QMC third-party notices

The native scrambling implementation follows NumPy, PCG and SciPy.

```text
Copyright (c) 2005-2025, NumPy Developers.
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

    * Redistributions of source code must retain the above copyright
       notice, this list of conditions and the following disclaimer.

    * Redistributions in binary form must reproduce the above
       copyright notice, this list of conditions and the following
       disclaimer in the documentation and/or other materials provided
       with the distribution.

    * Neither the name of the NumPy Developers nor the names of any
       contributors may be used to endorse or promote products derived
       from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

Copyright (c) 2001-2002 Enthought, Inc. 2003, SciPy Developers.
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above
   copyright notice, this list of conditions and the following
   disclaimer in the documentation and/or other materials provided
   with the distribution.

3. Neither the name of the copyright holder nor the names of its
   contributors may be used to endorse or promote products derived
   from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

*

Relicensed MIT in May 2019

The MIT License

PCG Random Number Generation for C.

Copyright 2014 Melissa O'Neill <oneill@pcg-random.org>

Permission is hereby granted, free of charge, to any person obtaining
a copy of this software and associated documentation files (the "Software"),
to deal in the Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, sublicense,
and/or sell copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```
