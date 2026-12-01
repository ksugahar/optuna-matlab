---
name: optuna-matlab
description: Run and inspect parameter optimization studies for MATLAB functions and Simulink models using the optuna-matlab add-on. Use for the bundled teaching exercises, saved-study continuation, or applying a selected trial to a model.
---

# Optimize parameters with optuna-matlab

This workflow builds on Optuna, developed and maintained by Preferred Networks, Inc. (PFN) and the Optuna community. We thank them for openly sharing the search-space design, sampling algorithms, and trial-pruning methods on which this work builds. The independent optuna-matlab project provides the MATLAB and Simulink workflows.

## Set up the workflow

- Use the optuna-matlab add-on on Windows x64 with MATLAB R2026a or later. Simulink exercises also require Simulink. Run `optuna.nativeStatus()` to check that the installed gateway is `optuna_mex`. See the [MATLAB documentation for this add-on](../../MATLAB_README.md) for installation and feature-specific Python requirements.
- When working through an agent, use the [official MathWorks MATLAB MCP](https://github.com/matlab/matlab-mcp-server) to execute MATLAB code. For native Python Optuna studies, use [Optuna's official MCP](https://github.com/optuna/optuna-mcp).

## Run a Simulink study

Use the [teaching lab](../../OPTUNA_SIMULINK_LAB.md) for exact commands and block settings.

1. Create a fresh scratch folder and make it the MATLAB working folder. Build the quadratic exercise with `optuna.simulink.buildOptunaTeachingModel(Exercise="quadratic", OutputPath=fullfile(pwd,"optuna_teaching.slx"), StoragePath=fullfile(pwd,"quadratic.h5"))` and run `sim("optuna_teaching")`. Keep both paths for continuation. For a source checkout, add its `matlab` directory to the MATLAB path first.
2. Read the saved study with `optuna.simulink.reviewOptunaStudy("optuna_teaching/Optuna Study")`. Report the trial count and states from the returned tables. For a single-objective study, load the same HDF5 file with `study = optuna.loadStudy(storage=fullfile(pwd,"quadratic.h5"))` and read the best feasible result with `study.bestSolution()`.
3. To extend the same experiment, retain the HDF5 path and study settings, raise the total trial budget, set StopTime to allow all additional trials, and run again. For the quadratic exercise, extend 12 trials to 30 with `set_param("optuna_teaching/Optuna Study","num_trials","30")` and `set_param("optuna_teaching","StopTime","2.0")`. This allows 18 new trials at 0.1 seconds each plus two steps. Check that the saved study reaches 30 trials. Use a fresh HDF5 path when changing the sampler, seed, pruner, or search space.
4. When the user asks to apply a result, call `optuna.simulink.applyOptunaTrial` with the block path and the selected zero-based trial number. For the quadratic exercise, `-1` selects the best completed feasible trial. Applying values can change the model or base workspace. To retain model changes, save the scratch model only if requested.
