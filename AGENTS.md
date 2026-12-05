# optuna-matlab execution policy

optuna-matlab is CPU-only and MATLAB-only; Python users run upstream Optuna.
CMake archives the shared C++/OpenMP kernels (`native/optuna_kernels.cpp`)
once as a static library and links it into the thin plain MSVC MEX adapter
using matlab_add_mex. Do not add a Python extension, CUDA sources, GPU entry
points, execution-mode switches or a CUDA runtime dependency, and do not keep
a retired build route as a fallback.

Verify that the MEX names no CUDA library and passes the stored upstream oracles in MATLAB
before qualification.

Preserve pinned upstream Optuna equations, ordered RNG consumption,
first-maximum ties and failure-state restoration.

Target: Windows x64 and Linux x64 MATLAB/Simulink, plus MATLAB Online.
MATLAB Online uses the prebuilt Linux MEX; do not build MEX files online.

Build, CI, and release qualification are self-contained in ksugahar/optuna-matlab.
Compatibility tests compare with the pinned upstream Optuna. Consumer
repositories, CI runs, and pins are outside the release requirements.

To move to a newer upstream Optuna release, follow
`.claude/skills/optuna-upstream-follow/SKILL.md`.
