# Changelog

## 5.1.0.7 (Unreleased)

- Renamed the add-on to `optuna-matlab`; uninstall `radia-optuna` before installing it.

- Expose the MATLAB API as `optuna` and standalone Simulink helpers as
  `optuna.simulink`.

## 5.1.0.6 (2026-11-29)

- First release from the recreated repository. Earlier releases, tags and
  history are withdrawn; 5.1.0.6 replaces them.
- The release is one MATLAB add-on, `radia-optuna-<version>.mltbx`, attached
  to the GitHub Release. The native kernels are CPU C++ with OpenMP in a plain
  MATLAB MEX; there is no GPU route and no Python package.
- The add-on ships `THIRD_PARTY_NOTICES.md` beside `LICENSE` and `NOTICE`, so
  the upstream copyright and trademark notices the NOTICE file refers to are
  included. The release verifier requires it byte for byte.
- The four upstream-oracle tests backed by the upstream GP (GPSampler proposals,
  constrained proposals, table resume, EMMR and regret-bound evaluators) compare
  with upstream computed live in the same in-process Python, still with zero
  tolerance. Upstream GP results are reproducible on one host but their last
  digits differ between hosts, so the stored values could not be matched
  exactly elsewhere. The fixture file is unchanged.
- The Python package is removed: `src/radia_optuna` (the `radia-optuna-path`
  and `radia-optuna-doctor` CLIs, the `radia-optuna-bridge` CLI and the
  distribution manifest) and `setup.py`. `pyproject.toml` keeps only the
  project metadata (version and development extras).
- Lost with the bridge CLI: loading a MATLAB `export_study` JSON into an
  upstream Optuna storage, and dumping an upstream study to JSON for
  `import_study`. What remains: `optuna.RDBStorage` reads and writes
  upstream RDB storages through the pinned upstream Optuna, and
  `export_study`/`import_study` is a MATLAB-to-MATLAB JSON handoff. The API
  coverage ledger no longer credits the bridge, and no longer credits
  RDBStorage for visualization or integration.
- The upstream pin is `upstream.json` at the package root, the oracle evidence
  ledger is `oracles/evidence_manifest.json`, and the build receipt is written
  to `native_build.json` (not tracked).
- CI no longer builds a wheel. The installed-wheel jobs (MATLAB/Simulink E2E,
  HDF5 storage, MATLAB Engine release check), `verify_wheel.py`, the
  installed-wheel runners and the MATLAB acceptance worker are removed. The
  release requires `build-test` and the installed add-on job only.
- The wheel verifier's content checks now apply to the add-on, in the release
  verifier and in CI on the fresh package (`verify_publication.py
  --check-addon`). The payload must be exactly the tagged `matlab/` tree plus
  the staged members, the MEX a Windows x64 image naming no CUDA runtime, and
  no solver or CUDA library may ship.
- The installed add-on job also runs the HDF5 storage gate self-test. Its
  helpers drop the wheel name (`run_installed_hdf5_storage`,
  `installed_test_inventory`, `installed_path_inside`).
- Releases are approved through the `github-release` environment.
