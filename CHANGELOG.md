# Changelog

## Unreleased

- HDF5-backed studies checkpoint every `SaveEvery` finished trials (default 10) and at optimization, session, and Simulink run boundaries.
- Transfer whole studies between MATLAB HDF5, upstream RDB, and JournalStorage using `study.save`, `load_study`, and `copy_study`.
- Refuse stale HDF5 writes and session paths that alias a study checkpoint or backup. Respect resume options and retain stored directions.
- Require `Append=true` for existing database studies. Compare existing trial data before writing. Preserve original attribute keys and JSON values, and categorical null choices, across database and HDF5 transfers.
- Match upstream GP pending-trial handling, wide discrete search and failed-fit defaults. Reject Sobol index overflow, preserve independent sampler state on unscrambled resume, and bound Halton allocations.
- Select joint multi-objective PED-ANOVA quantiles by Pareto rank and hypervolume. Use original parameter names in plots and aggregate history error bars at feasible trial numbers.
- Verify that staged MATLAB sources and both native build receipts belong to the expected packaging commit.

## 5.1.0

Version 5.1.0.7 was an earlier GitHub-only build of the same content, superseded because File Exchange requires a three-part version.

- If you already installed an earlier build of optuna-matlab, uninstall that build before installing this release. The independent Windows add-on uses the `optuna.*` namespace and includes a CPU-only MEX. It adds an executed Getting Started guide and examples for MATLAB function tuning, Simulink block tuning, and multi-objective optimization.
