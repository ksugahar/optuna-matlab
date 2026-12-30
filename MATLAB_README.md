# MATLAB Optuna component

This project builds on the work of Preferred Networks, Inc. (PFN) and the
Optuna community. We are grateful to them for creating, maintaining, and
openly sharing [Optuna](https://optuna.org). Its define-by-run search spaces,
sampling algorithms, and trial-pruning methods form the basis of this work.

Install the Windows x64 `optuna-matlab` add-on from [GitHub Releases](https://github.com/ksugahar/optuna-matlab/releases) in MATLAB R2026a or later. Simulink is required for Simulink workflows. For MEX source builds, see [NATIVE_BUILD.md](NATIVE_BUILD.md).
For a source checkout, add its `matlab/` directory to the path.

```matlab
addpath("<this-directory>")
status = optuna.nativeStatus();
assert(status.gateway == "optuna_mex")
```

The package contains a separately compiled 21-command MEX gateway. It has no
external solver or Python binary dependency. Missing or
incompatible native gateways raise an error.

Use the CPU kernel archive and plain MEX link described
in NATIVE_BUILD.md. TPE density, candidate scoring and maximum selection run in
the shared C++/OpenMP kernels; random consumption, candidate generation and
study management execute in ordered host code. The native gateway runs on the
CPU and requires neither a GPU nor Parallel Computing Toolbox. Random, TPE, CMA-ES, NSGA-II/III,
GP (Matérn-5/2 ARD), scrambled and unscrambled Sobol and Halton QMC, pruners, parameter
importance, terminators and figures run without Python. Storage bridges, integrations and the
optional upstream-python GP backend use Python 3.12 with pinned Optuna and their feature dependencies.

`optuna.SimulinkRunner` is part of this standalone distribution. It uses
`Simulink.SimulationInput` and the public `sim`/`parsim` APIs without loading
external solver. Application-specific adapters are not
part of that generic contract.

The Optuna S-Function uses MATLAB/MEX samplers at step time. `auto` selects TPE
instead of batch GP for small fixed-numeric budgets. Native GP and scrambled QMC
are accepted. GP with the upstream-python backend is rejected, also when restored
from a saved study; its batch API remains available. A different GP algorithm is
never silently substituted. Objective callbacks must also respect the step-time rule.

See the [compatibility coverage in the README](README.md) and the machine-readable
`optuna_api_coverage.json` ledger. Comparisons use stored fixtures generated
from pinned Optuna and live same-process Python for selected GP, constraint
and termination cases. The pinned Optuna release is the algorithmic reference, while native MATLAB/MEX vectorization may execute that
algorithm without Python. Unified `TPESampler` owns both scalar and
multi-objective TPE, and removed 4.x public APIs are not exposed. This is a
MATLAB API, not a Python binary drop-in.
MATLAB-only parallel
execution, HDF5/table storage, and Simulink operation are
extensions rather than Optuna parity evidence.

MATLAB-native orchestration is available through
`OptimizationParameter`, `optimoptions`, `optimize`, and
`OptimizationSession`. `OptimizationSession` is the script/Simulink lifecycle
unit: it supports start, one-trial stepping, pause, resume, cancel,
checkpoint/restore, trial selection, and application to a model workspace.

Open `optuna_teaching.slx`, or regenerate an exercise with:

```matlab
optuna.simulink.buildOptunaTeachingModel(Exercise="quadratic")
optuna.simulink.buildOptunaTeachingModel(Exercise="pareto")
optuna.simulink.buildOptunaTeachingModel(Exercise="reliability")
```

See the [student worksheet](OPTUNA_SIMULINK_LAB.md).

The teaching model uses `buildOptunaStudyBlock`, a masked two-input/five-output
facade over the stable advanced runtime. Four scalar outputs cover the common
status view; the fifth is the fixed-schema `OptunaMonitorBusV1`, including the
shared `OptunaMonitorHeaderV1` and scalar progress/failure telemetry. Change the
mask and HDF5 study path to compare experiments; keep the path and raise the
total budget to resume the same experiment. Variable-length histories and
Pareto points stay in normalized HDF5-stored tables, so `reviewOptunaStudy` and
`applyOptunaTrial` expose full saved results without adding signal lines.

Performance measurements are recorded separately under `validation_test/optimization`.

Native execution covers unified scalar/multi-objective TPE, automatic
multivariate selection, concurrent-RUNNING constant liar, named constraints,
polynomial mutation, advanced CMA-ES modes, and deterministic unscrambled
Sobol generation through 21,201 dimensions. The Sobol table is bundled data
and does not require Python or SciPy at MATLAB runtime.

Studies run in memory by default. A `.h5` `StoragePath` enables checkpoints
every `SaveEvery` finished trials (default 10), at the end of an optimization
or session run, and at Simulink termination. Use `AutoSave=false` to choose
your own checkpoints with `study.save()`. Pass `AutoSave`, `SaveEvery`,
and `ProgressFcn` when resuming a study. Stored directions take precedence.
Saving requires a writable folder and `.lock` sidecar. A read-only load
verifies that its source stayed unchanged during the read. Saving raises
`optuna:StorageConflict` if the primary or the backup used to recover the
study has since changed. To keep your in-memory trials, save to a new path.
Use a separate path for an optimization session and its study checkpoint
and backup.

Pass an `optuna.RDBStorage` or `optuna.JournalStorage` object to
`study.save(Storage=db)` to transfer the whole study to upstream Optuna.
Use `study.save(Storage=db,Append=true)` for an existing database study.
The transfer checks the destination trials before filling missing fields
in unfinished trials and appending trials with their original numbers.
Use one writer for transfers to JournalStorage or a database without
transfer transactions. For study attributes, metric names, and unfinished-trial attributes, the
transfer compares local and destination values with the last synchronized
values for that database and study. A local-only edit is written and a
destination-only edit is preserved. Matching values need no update. If both
sides made different edits, or existing values differ without a known
baseline, the transfer raises `optuna:StorageConflict` before writing.
HDF5 checkpoints retain the baseline. Finished trials must match the
destination. Attribute edits use exact original names.
The bridge preserves original attribute keys and JSON values across transfers.
HDF5 checkpoints preserve pending native GP proposals until their trials finish.
`optuna.load_study(study_name=name,storage=db)` loads the history into
memory with a fresh MATLAB sampler.
`optuna.copy_study(from_study_name=name,from_storage=db,to_storage="study.h5")`
copies between HDF5 files and upstream storage. Load and copy also accept
SQLite, PostgreSQL, and MySQL URLs.

For multi-objective PED-ANOVA, the default is joint Pareto and hypervolume
subset selection. Supply `objective_index` or `target` for scalar importance.
Parameter plots accept the original Optuna parameter names. Optimization
history error bars aggregate at trial numbers where at least one study
completed a feasible trial.

Use `optuna.export_study` and `optuna.import_study` for a versioned JSON
handoff between MATLAB sessions.

`Study.trials_dataframe` follows the upstream Optuna `attrs` expansion and column
ordering while returning a native MATLAB `table`:

```matlab
frame = study.trials_dataframe( ...
    attrs=["number","value","params","user_attrs","state"]);
```

With `multi_index=true`, the flattened variable names remain convenient MATLAB
identifiers and the exact pandas-style two-level labels are available in
`frame.Properties.UserData.column_levels`. Multi-objective metric names retain
their upstream declaration order.

This is an independent, unofficial project and is not affiliated with,
sponsored by, or endorsed by Preferred Networks, Inc. or the Optuna project.
Optuna, the Optuna logo and any related marks are trademarks of Preferred Networks, Inc.
The Optuna logo is not used. See `THIRD_PARTY_NOTICES.md` in
this directory for upstream MIT license notices and provenance links.

## TPE execution

TPE density and selection run in the shared CPU kernels through the plain MSVC
MEX gateway; there is no execution-mode setting. Set `OMP_NUM_THREADS` before
starting MATLAB to bound the OpenMP team, including Simulink and each parallel
worker. `optuna_mex('api.info')` reports the build route and the CPU call
counters. This does not change upstream Optuna sampler settings, random
consumption or stored Study state.
