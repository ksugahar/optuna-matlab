"""Generate live Optuna importance references on each MATLAB CI platform."""

import json
import sys
import warnings
from pathlib import Path

import numpy as np
import optuna
import scipy
import sklearn
from optuna.distributions import CategoricalDistribution, FloatDistribution, IntDistribution
from optuna.importance import (
    FanovaImportanceEvaluator,
    MeanDecreaseImpurityImportanceEvaluator,
    PedAnovaImportanceEvaluator,
    get_param_importances,
)
from optuna.trial import TrialState, create_trial


def loss(row):
    return row.values[1] + 0.125 * row.params["x"]


def generate(index):
    rng = np.random.RandomState(900 + index)
    distributions = {
        "x": FloatDistribution(-2, 2),
        "integer": IntDistribution(1, 9, step=2),
        "log_float": FloatDistribution(0.01, 100, log=True),
        "log_integer": IntDistribution(1, 64, log=True),
        "mode": CategoricalDistribution(["A", "B", "C"]),
        "conditional": FloatDistribution(-1, 1),
    }
    multi = index % 2 == 1
    directions = ["minimize", "minimize"] if multi else ["minimize"]
    study = optuna.create_study(directions=directions)
    trials = []
    for number in range(35):
        params = dict(
            x=float(rng.uniform(-2, 2)),
            integer=int(1 + 2*rng.randint(5)),
            log_float=float(np.exp(rng.uniform(-4, 4))),
            log_integer=int(rng.randint(1, 65)),
            mode=["A", "B", "C"][int(rng.randint(3))],
        )
        if params["mode"] == "B":
            params["conditional"] = float(rng.uniform(-1, 1))
        a = params["x"]**2 + np.log(params["log_float"]) + params["integer"] / 5
        b = params["log_integer"] / 7 - params["x"] + params.get("conditional", 0)
        values = [float(a), float(b)] if multi else [float(a)]
        state = {33: TrialState.PRUNED, 34: TrialState.FAIL}.get(number, TrialState.COMPLETE)
        if state != TrialState.COMPLETE:
            values = []
        study.add_trial(create_trial(
            state=state, values=values or None, params=params,
            distributions={key: distributions[key] for key in params},
        ))
        trials.append(dict(
            state=state.name, values=values,
            params=[dict(name=key, value=str(value) if key == "mode" else repr(value))
                    for key, value in params.items()],
        ))

    checks = []
    seed = 47 + index
    for name, evaluator in (
        ("ped_anova", PedAnovaImportanceEvaluator(
            target_quantile=0.25, region_quantile=0.8,
            evaluate_on_local=index % 4 != 0)),
        ("mdi", MeanDecreaseImpurityImportanceEvaluator(
            n_trees=12, max_depth=6, seed=seed)),
        ("fanova", FanovaImportanceEvaluator(n_trees=12, max_depth=6, seed=seed)),
    ):
        selectors = [("value", None)]
        if multi:
            selectors = [("objective_index", lambda t: t.values[1]), ("target", loss)]
        for selector, target in selectors:
            for normalize in (False, True):
                reference = get_param_importances(
                    study, evaluator=evaluator, target=target, normalize=normalize)
                checks.append(dict(
                    evaluator=name, selector=selector, normalize=normalize,
                    names=list(reference), values=list(reference.values()),
                ))
    return dict(index=index, seed=seed, directions=directions, trials=trials, checks=checks)


def main():
    pins = json.loads(Path("upstream.json").read_text(encoding="utf-8"))
    oracle = pins["generation"]["upstream_oracle"]
    versions = dict(optuna=optuna.__version__, numpy=np.__version__,
                    scipy=scipy.__version__, scikit_learn=sklearn.__version__)
    assert versions == dict(optuna=pins["optuna"], **{
        name: oracle[name] for name in ("numpy", "scipy", "scikit_learn")})
    optuna.logging.set_verbosity(optuna.logging.WARNING)
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        result = dict(versions=versions, studies=[generate(i) for i in range(20)])
    Path(sys.argv[1]).write_text(json.dumps(result, allow_nan=False), encoding="utf-8")


if __name__ == "__main__":
    main()
