# Changelog

## Unreleased

- HDF5-backed studies checkpoint every `SaveEvery` finished trials (default 10) and at optimization, session, and Simulink run boundaries.
- Transfer whole studies between MATLAB HDF5, upstream RDB, and JournalStorage using `study.save`, `load_study`, and `copy_study`.
- Require a writable checkpoint folder and lock sidecar for saves. Verify read-only snapshots and refuse stale writes after a primary or recovered backup changes. Preserve legacy system attributes and reject session paths that alias a checkpoint or backup.
- Require `Append=true` for existing studies and a single writer for Journal transfers. Validate the Journal prefix once and transfer queued trial transitions. Merge study attributes, metric names, and unfinished-trial attributes against the database-specific baseline saved in HDF5. Preserve destination-only changes and reject conflicting edits. Preserve exact attribute names, JSON values, and categorical null choices.
- Preserve pending GP proposals through HDF5 resume. Match upstream GP pending-trial handling, wide discrete search and failed-fit defaults. Reject Sobol index overflow, preserve independent sampler state on unscrambled resume, and bound Halton allocations.
- Select joint multi-objective PED-ANOVA quantiles by Pareto rank and hypervolume, using upstream duplicate selection order. Use original parameter names in plots and aggregate history error bars at feasible trial numbers.
- Verify that staged MATLAB sources and both native build receipts belong to the expected packaging commit.

## 5.1.0

Version 5.1.0.7 was an earlier GitHub-only build of the same content, superseded because File Exchange requires a three-part version.

- If you already installed an earlier build of optuna-matlab, uninstall that build before installing this release. The independent Windows add-on uses the `optuna.*` namespace and includes a CPU-only MEX. It adds an executed Getting Started guide and examples for MATLAB function tuning, Simulink block tuning, and multi-objective optimization.
