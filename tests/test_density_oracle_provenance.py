"""Package-owned upstream oracle identity contract.

Guards: Changes to the approved producer or stored oracle expectations, drift of
its upstream pin, and reintroducing monorepo-relative verification inputs.
Assumes: Stored upstream Optuna evidence; producer identity uses its
existing LF normalization. The TPE selection and density fixtures are the references for the native CPU kernels.
This checks source identity, not solver accuracy.
"""

import hashlib
import json
from pathlib import Path
import tomllib

import pytest


@pytest.mark.parametrize(
    "producer_name,fixture_name,expected_producer,expected_fixture,embedded_hash",
    [
        pytest.param(
            "generate_optuna_tpe_oracle.py", "optuna_tpe_oracle.json",
            "0115a483d21f084d8185fbe82bab0039efae3afd917392290276798aacd7cb9c",
            "503792ad17279c14cbba276b91a30576ed70c249c91c450074f1820c63319da0",
            True, id="tpe50",
        ),
        pytest.param(
            "generate_optuna_density_oracle.py", "optuna_density_oracle.json",
            "e020f3ad577e467307abc44ed3d15ebe76ff8a162c5c30c22f34b846f3f0a2aa",
            "87a919b9dfd72c2c3799bd29f13951164c994aa59757fbe6b2e47b7f392daa9f",
            False, id="density",
        ),
        pytest.param(
            "generate_optuna_mcp_oracle.py", "optuna_mcp_oracle.json",
            "b9601ae6de082755273544e19069f06ba9dc53ac739b891060d0511a002d437b",
            "c63a2853700ce6f8bc139197f064c9d674c7ab13de75413f28f366374531f583",
            False, id="mcp50",
        ),
        pytest.param(
            "generate_optuna_api_inventory.py", "optuna_public_api.json",
            "18fae23600184e36d995efddab5e52cf649f5821a1a98cbb5ce45d593752a3d7",
            "5992be470af661b4c3ceb1bbcd86e46dcb4392c72bb9aeb7e042850449345d7d",
            False, id="api50",
        ),
        pytest.param(
            "generate_optuna_oracle.py", "optuna_oracle.json",
            "d641e0814ed2689da312d3fa33ec06306f8bef58d9ea2133dc88cee85cfeeffb",
            "3a6492dca8a64c7741e3d2554f022a808f69c1220fcf4041c4f8c7cda404cd26",
            False, id="upstream50",
        ),
    ],
)
def test_stored_oracle_preserves_approved_source_identity(
    producer_name, fixture_name, expected_producer, expected_fixture, embedded_hash,
):
    package = Path(__file__).resolve().parents[1]
    inputs = package / "oracles"
    producer = (inputs / producer_name).read_bytes()
    producer_hash = hashlib.sha256(producer.replace(b"\r\n", b"\n")).hexdigest()
    assert producer_hash == expected_producer, (producer_hash, expected_producer)
    fixture = (inputs / fixture_name).read_bytes()
    fixture_hash = hashlib.sha256(fixture).hexdigest()
    assert fixture_hash == expected_fixture, (fixture_hash, expected_fixture)
    oracle = json.loads(fixture)
    if embedded_hash:
        assert oracle["generator_sha256"] == (
            "b5e49a9bea5253c8e1a7b55222a3a2a66a3915da475797c5d1248f8ecb0dd7dc"
        ), oracle["generator_sha256"]
    else:
        # The unchanged legacy schema has no embedded producer fingerprint.
        assert "generator_sha256" not in oracle, oracle.keys()
    pin = json.loads((package / "upstream.json").read_text(encoding="utf-8"))
    assert oracle["optuna_version"] == pin["optuna"], oracle["optuna_version"]
    project = tomllib.loads((package / "pyproject.toml").read_text(encoding="utf-8"))
    upstream = project["project"]["optional-dependencies"]["upstream"]
    assert f"optuna=={oracle['optuna_version']}" in upstream, upstream
