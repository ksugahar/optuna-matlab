# Changelog

## Unreleased

- HDF5-backed studies checkpoint every `SaveEvery` finished trials (default 10) and at optimization, session, and Simulink run boundaries.
- Transfer whole studies between MATLAB HDF5, upstream RDB, and JournalStorage using `study.save`, `load_study`, and `copy_study`.

## 5.1.0

Version 5.1.0.7 was an earlier GitHub-only build of the same content, superseded because File Exchange requires a three-part version.

- If you already installed an earlier build of optuna-matlab, uninstall that build before installing this release. The independent Windows add-on uses the `optuna.*` namespace and includes a CPU-only MEX. It adds an executed Getting Started guide and examples for MATLAB function tuning, Simulink block tuning, and multi-objective optimization.
