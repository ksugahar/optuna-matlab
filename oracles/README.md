# Oracle source evidence

The stored TPE selection and density fixtures are upstream references for the native CPU kernels. The 5.1.0.7 rename updates fixture names and metadata only.

Run oracle producers in a separate regeneration directory. The regeneration
tool also maps historical output names when reproducing older commits.

Stored oracle inputs originate in upstream Optuna.
The TPE selection/model and density fixtures below were regenerated with
Optuna 5.1.0. Python 3.12.10 and NumPy 2.5.3 were used. The structured
diff against the prior reviewed inputs found only upstream metadata and
the selection/model producer fingerprint changes. Case inputs, outputs,
ordering, and recorded RNG consumption matched.
The six JSON inputs (including MATLAB classification metadata) and their
producers stay in the source tree. The add-on ships neither, and packaging or
verification never imports or executes a producer.

The files were originally relocated from `tests/matlab/fixtures/`
at source `f669767b7d1f0de36e7f590a97717adc0038dfd7`. The regenerated fixture records
Optuna 5.1.0 and NumPy 2.5.3. Its six selection cases and fourteen model cases,
including their order, values and random consumption, are unchanged.

| Input | SHA-256 of Git blob bytes |
| --- | --- |
| `generate_optuna_tpe_oracle.py` | `0115a483d21f084d8185fbe82bab0039efae3afd917392290276798aacd7cb9c` |
| `optuna_tpe_oracle.json` | `503792ad17279c14cbba276b91a30576ed70c249c91c450074f1820c63319da0` |

The producer hash embedded in the fixture uses LF-normalized bytes, matching
its existing generation procedure. Git pins the fixture itself to LF. The
source contract preserves these approved identities and the package's upstream
pin; it does not regenerate numerical expectations or certify kernel execution.

Regeneration is an explicit, reviewed change, never a test setup step. Before
running the producer, obtain approval for expected-value changes, use an
isolated environment matching the recorded upstream versions, and preserve the
old evidence in Git. Record the reason, source identity, full dependency and
command provenance, raw byte/hash diff, case ordering and numerical differences.
Review the proposed fixture and contract hash updates independently before
accepting them. Keep the source, environment, and diff for each generation.

## Density evidence

The additional density pair was relocated byte-for-byte from source
`53b4f2cfc01931398acf6b978b9180eef1752f5d`, without importing or executing its
producer (which writes the fixture at module import).

| Input | SHA-256 of Git blob bytes |
| --- | --- |
| `generate_optuna_density_oracle.py` | `e020f3ad577e467307abc44ed3d15ebe76ff8a162c5c30c22f34b846f3f0a2aa` |
| `optuna_density_oracle.json` | `87a919b9dfd72c2c3799bd29f13951164c994aa59757fbe6b2e47b7f392daa9f` |

This stored schema records Optuna 5.1.0 and cases, but no NumPy version or
embedded producer hash. The companion producer is identified by its Git bytes;
no missing generation metadata is inferred from the other oracle or invented.
The same explicit review and regeneration policy above applies.

## Official MCP oracle

`generate_optuna_mcp_oracle.py` and `optuna_mcp_oracle.json` are
inputs moved unchanged from commit
`abad8cc4c79faea5e068f3c78ab01b729c407d5c`. The stored fixture records
Optuna 5.1.0, optuna-mcp 0.2.0 and stdio transport.
Regeneration with the prior MCP SDK (1.27.0) changed only the Optuna version. It has no embedded
producer fingerprint; the source identity contract records the reviewed
producer and fixture bytes without inventing generation metadata. The
producer must not be executed during relocation or ordinary source checks.

| Input | Git blob SHA256 |
| --- | --- |
| `generate_optuna_mcp_oracle.py` | `b9601ae6de082755273544e19069f06ba9dc53ac739b891060d0511a002d437b` |
| `optuna_mcp_oracle.json` | `c63a2853700ce6f8bc139197f064c9d674c7ab13de75413f28f366374531f583` |

## Public API inventory

The prior Optuna 5.0.0 public inventory and its producer were moved unchanged
from commit `dfe22b6ceb6dc0a55b902c4a80180176dfcfa814`. The stored inventory has no embedded
producer hash. The source contract fixes the reviewed identities below;
relocation did not run the producer. The 5.1.0 regeneration changed only the
upstream version and the NSGA-III reference-point input type in the inventory.

| Input | Git blob SHA256 |
| --- | --- |
| `generate_optuna_api_inventory.py` | `18fae23600184e36d995efddab5e52cf649f5821a1a98cbb5ce45d593752a3d7` |
| `optuna_public_api.json` | `5992be470af661b4c3ceb1bbcd86e46dcb4392c72bb9aeb7e042850449345d7d` |

## Main upstream behavior oracle

The original producer and fixture were moved unchanged from commit
`82341f805ce35e02556a75db9ef174db9d5ceff7`. The 5.1.0 fixture was regenerated
on hosted Windows with Python 3.12.10,
NumPy 2.5.2, SciPy 1.17.1 and PyTorch 2.11.0+cu126. The same job ran the
5.0.0 producer with the same dependencies. The matched comparison found only
the upstream version, the artifact removal contract and the NSGA-III
reference-point annotation changed. The stored-to-matched 5.0.0 comparison
accounts for the floating-point and importance differences in the new fixture.
The added compatibility cases and scikit-learn version were generated in
hosted run 44033529270. Existing cases retain the values generated with
Optuna 5.1.0 in hosted run 44029596220, preserving the existing numerical
expectations across runner differences. The fixture has no embedded generator hash.

| Input | Git blob SHA256 |
| --- | --- |
| `generate_optuna_oracle.py` | `d641e0814ed2689da312d3fa33ec06306f8bef58d9ea2133dc88cee85cfeeffb` |
| `optuna_oracle.json` | `3a6492dca8a64c7741e3d2554f022a808f69c1220fcf4041c4f8c7cda404cd26` |

## MATLAB test classification

`optuna_test_manifest.json` is classification metadata, not a numerical oracle.
It was moved byte-for-byte from commit `73ff5ad1b9bee1c5b37fe4e54c20e622580ae59d`
(SHA256 `ff8c3794f3a2f85f7d9e55087df59c16b94d713960a955f77db484bafc2cde43`). The class tables and ordering
are unchanged. The current manifest updates only the renamed oracle
locators. Its package-owned generator requires an explicit test directory
and output; it never discovers a monorepo or rewrites this file implicitly:

```console
python tools/generate_optuna_test_manifest.py --test-directory tests/matlab --output <chosen-file.json>
```

## Evidence ledger

`oracles/evidence_manifest.json` names the six JSON inputs and the two
MATLAB compatibility ledgers, with SHA-256 over LF-normalized bytes. It
identifies stored files, not a new generation run or numerical certification.
Existing fixture provenance and the reviewed identities above remain unchanged.

## Regeneration command

After approval, run from the package directory with the recorded Python
interpreter and a clean, committed package tree. This command uses the two
NumPy environments recorded in `upstream.json` and installs CPU-side oracle
dependencies into scratch venvs. It never builds or runs the native kernels.

```console
python tools/regenerate_oracles.py --optuna <version> --optuna-mcp <version> --out <new-scratch-dir> --reason "<approved reason>"
```

Use a directory outside the checkout that does not exist yet. The tool archives
the committed package, adapts only the frozen producer version guards in
scratch, maps historical output names, and runs the five producers and two
derived generators. The proposed files go under `fixtures/`. Review
`provenance.json` for the source, original and executed producer hashes,
interpreter, installed distributions and exact commands. Review `diff.json`
for byte counts, hashes, case paths, sequence and object order, numerical
deltas, and changes under RNG-related fields. Per-command logs and the
snapshot are kept in the output directory for diagnosis. If the producer
source has already been updated for the target version, pass
`--baseline-ref <old-reviewed-commit>` to compare its generated output with
the previous fixtures.

Review and adopt the proposed files explicitly in the migration PR along
with the producer edits, compatibility metadata and fixture identity hashes.
For the TPE selection/model oracle, compare the embedded producer fingerprint against the
actual LF-normalized producer in that PR, then generate again from that exact
committed source if it differs. A generation report establishes provenance
for the run and does not certify any numerical change.
