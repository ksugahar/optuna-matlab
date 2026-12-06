---
name: optuna-upstream-follow
description: Move optuna-matlab from its pinned upstream Optuna release to a newer upstream release. Regenerate the upstream-generated oracles, adopt the new design in place, and requalify the native CPU kernels and the installed add-on. Use when a new Optuna release appears, or when asked to bump, follow or track upstream Optuna.
---

# Follow an upstream Optuna release

optuna-matlab treats one pinned Optuna release as the only oracle for shared
behavior: seed, options, parameter and search-space order, history, named
constraints, values, states, warnings, defaults, extension points and random
consumption. Following upstream means moving that pin to a newer **release**.
Do not track upstream `main`. Handwritten MATLAB output is never the expected
value.

## 0. Decide whether to move

1. Run `python tools/upstream_watch.py` (or read the latest run of the
   `optuna-matlab upstream watch` workflow). It names the newer stable tag,
   both commit SHAs and the changed paths by component. Its review points are
   inferred from paths only. Then read the upstream release notes and the diff
   between the current pin and the new release. Note especially any change to samplers, the RNG, TPE, the
   search space, storage or the public API.
2. Check that `optuna-mcp` has a release compatible with the new Optuna
   version. The MCP oracle records the Optuna and optuna-mcp versions together,
   so the two pins move together.
3. Write a short plan for the user that says what changes upstream, which
   oracles are affected, and which MATLAB APIs are added or removed. The move
   starts only after the user agrees.

## 1. Prepare

- Work on `main` in your own persistent checkout: `git pull --rebase`, small
  commits, push yourself. No branch, pull request or history rewrite.
- Oracle generation uses an isolated venv with the exact new versions:
  `optuna==<new>`, the matching `optuna-mcp`, and the generation dependencies
  recorded in `upstream.json`. Never use a shared runtime.
- Record the interpreter, all package versions and the source SHA for every
  generation run.

## 2. Move the pin

`upstream.json` is the single source of the pin and of the generation
environment. The fixtures, producers and the API coverage file have
version-neutral names, and the other active pins read `upstream.json` or are
checked against it by a contract. Change the pin only there. If the new
release needs a newer generation environment, change it in the same file and
keep the upstream and environment effects apart in the oracle review (step 3).

## 3. Regenerate the oracles

Follow the regeneration rules in `oracles/README.md`. Regeneration is an
explicit, reviewed change that needs approval for expected-value changes. It
is never a test setup step. Preserve the old evidence in Git.

Use the scratch-only command in `oracles/README.md` to run all five producers
and the two derived generators in isolated environments. Review
`provenance.json` and `diff.json` before adopting any output. If the producers
have been updated in the migration commit, use `--baseline-ref` to compare
against the prior reviewed fixture tree. Confirm the TPE selection/model
fixture's embedded fingerprint against the exact producer in the proposal.

For every fixture, record the reason, the source identity, the full dependency
and command provenance, the raw byte and hash diff, the case ordering and the
numerical differences. Update the reviewed identity hashes in
`oracles/README.md` and in the source contracts.

## 4. Adopt the new design in place

There is no backward compatibility. When upstream removes or renames an API,
an option or a behavior, remove or rename it in the MATLAB package too. Delete
the old fixtures and pins instead of keeping them beside the new ones. Do not
add compatibility shims, aliases or flags. New upstream behavior that the
package shares is implemented to match the new oracle.

## 5. Set the release version

Set the package version to the pinned upstream Optuna version
(`major.minor.patch`; File Exchange accepts only three parts) and update the CHANGELOG before qualification.
The release workflow binds the `pyproject.toml` version, the
`v<version>` tag, the successful main CI run and the add-on's
native receipt to one source SHA. A version bump after qualification would
change that SHA and the add-on, so the qualified add-on could not be published.

After the bump, `git grep` for the old version must find no active pins or
locators. Recorded provenance and the CHANGELOG may still name it.

## 6. Checks before each push

Size the checks to the change.

1. Source contracts: `python -m pytest tests -q` with the new pin, and
   `git diff --check`.
2. Every new or renamed MATLAB test function is listed in
   `oracles/optuna_test_manifest.json` (`testOraclePolicyManifestIsComplete`
   enforces this). Before changing a behaviour, `git grep` the repository for
   tests and texts that assume the old behaviour and change them in the same
   commit.
3. On a Windows MATLAB host, run only the suites whose code or fixtures
   changed, with the MEX from the latest successful CI artifact, for example
   `tests/matlab/test_optuna_upstream_oracle.m`,
   `tests/matlab/test_optuna_mcp_oracle.m` and the sampler, pruner,
   importance, terminator or visualization suites the port touched. CI is not
   the debugger.

If a result differs from the new oracle, stop. Find the cause in the upstream
diff or in this package. Never widen a tolerance or edit an expected value to
make a test pass. Changing a tolerance or another acceptance criterion needs
the user's approval and two independent checks.

## 7. Qualify one main SHA and release

1. After the version bump (step 5) is pushed, dispatch the native CI once on
   that `main` SHA with both validation suites:
   `gh workflow run optuna-matlab --ref main -f gp_validation=true -f terminator_validation=true`.
   All jobs must pass, including the GP differential, fit-quality and
   end-to-end benchmark (C1-C3) on Windows and Linux and the installed add-on
   jobs. Its build job produces the formal `.mltbx`; the installed add-on job
   checks that exact file's SHA-256. Only this add-on is a release candidate.
2. A test failure is fixed forward: a new `main` SHA and a new dispatch. Do
   not rerun a deterministic failure to make it pass.
3. An agent other than the implementer verifies the candidate: the oracle
   differences are explained per fixture and come from upstream, not from this
   package; the run and the `.mltbx` hash belong to the candidate SHA.
4. With the user's approval, tag exactly that SHA as `v<version>` and release
   it through `release-optuna-matlab.yml`. The release verifier requires a
   successful main run for the tag SHA. Do not add commits between that run
   and the tag.
5. The release is complete when the user approves the `github-release`
   deployment, the published `.mltbx` downloaded from the GitHub Release has
   the SHA-256 recorded by the native CI for the tag SHA, and the File
   Exchange listing shows the new version. Never
   delete the GitHub Release that File Exchange tracks. Record the tag, source
   SHA, CI and release run IDs and the asset hash in the release status file.

Consumer integrations and host deployment are separate from release
qualification. Deployment to hosts needs the user's approval.
