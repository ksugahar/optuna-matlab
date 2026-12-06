"""Generate live Optuna 5.1 terminator component and stop-index references."""

import argparse
import json
from pathlib import Path
import sys
from unittest.mock import patch

import numpy as np
import optuna
from optuna._gp import gp, search_space
from optuna.terminator import EMMREvaluator, RegretBoundEvaluator, StaticErrorEvaluator, Terminator
from optuna.terminator.improvement import emmr, evaluator
import torch

from gp_benchmark import CASES, outcome


def components():
    rows = []
    fixture_path = Path(__file__).resolve().parents[1] / "oracles" / "optuna_oracle.json"
    fixture = json.loads(fixture_path.read_text(encoding="utf-8"))["terminator"]["advanced"]
    rng = np.random.RandomState(31)
    x = rng.uniform(size=(8, 2))
    y = np.sin(5 * x[:, 0]) + x[:, 1]
    inputs = [(x, y, False, direction, False) for direction in ("minimize", "maximize")]
    # Use an incumbent change for deterministic EMMR. Its fixed signal scale
    # keeps the posterior variance resolvable next to the small noise floor.
    inputs.extend((x, np.r_[y[:-1], last], True, direction, False)
                  for direction, last in (("minimize", -2), ("maximize", 3)))

    inputs.append((np.array(fixture["x"])[:, None], fixture["values"], False, "minimize", True))
    for x, y, deterministic, direction, legacy in inputs:
        study = optuna.create_study(direction=direction)
        names = [f"x{i}" for i in range(1, x.shape[1] + 1)]
        for point, value in zip(x, y, strict=True):
            study.add_trial(optuna.trial.create_trial(
                params=dict(zip(names, point, strict=True)),
                distributions=dict.fromkeys(names, optuna.distributions.FloatDistribution(0, 1)),
                value=float(value)))
        space = search_space.SearchSpace(optuna.search_space.intersection_search_space(study.trials))
        samples = space.sample_normalized_params(2048, np.random.RandomState(101))
        for name in ("regret", "emmr"):
            if deterministic and name == "regret":
                continue
            models = []
            trace = {}
            fit = gp.fit_kernel_params

            def capture_fit(*args, **kwargs):
                if deterministic:
                    model = gp.GPRegressor(
                        is_categorical=torch.from_numpy(kwargs["is_categorical"]),
                        X_train=torch.from_numpy(kwargs["X"]),
                        y_train=torch.from_numpy(kwargs["Y"]),
                        inverse_squared_lengthscales=torch.full((x.shape[1],), 2.0, dtype=torch.float64),
                        kernel_scale=torch.tensor(0.01, dtype=torch.float64),
                        noise_var=torch.tensor(1e-6, dtype=torch.float64),
                    )
                    model._cache_matrix()
                else:
                    model = fit(*args, **kwargs)
                theta = np.log(np.r_[model.inverse_squared_lengthscales.numpy(),
                                     model.kernel_scale.item(),
                                     max(np.finfo(float).tiny, model.noise_var.item() - 1e-6)])
                models.append({"x": kwargs["X"].tolist(), "y": kwargs["Y"].tolist(),
                               "theta": theta.tolist()})
                return model

            def capture(frame, event, arg):
                if event == "return" and frame.f_code in (
                    evaluator._compute_standardized_regret_bound.__code__,
                    EMMREvaluator.evaluate.__code__,
                ):
                    trace.update(frame.f_locals)
                    if frame.f_code == evaluator._compute_standardized_regret_bound.__code__:
                        trace["standardized_bound"] = arg

            instance = (RegretBoundEvaluator(min_n_trials=5, top_trials_ratio=0.8 if legacy else 0.5, seed=101) if name == "regret"
                        else EMMREvaluator(deterministic_objective=deterministic, seed=101))
            with patch.object(gp, "fit_kernel_params", side_effect=capture_fit), patch.object(
                search_space.SearchSpace, "sample_normalized_params", return_value=samples
            ):
                sys.setprofile(capture)
                try:
                    value = instance.evaluate(study.trials, study.direction)
                finally:
                    sys.setprofile(None)
            if name == "regret":
                terms = [trace[k] for k in ("beta", "standardized_ucb_value",
                                           "standardized_lcb_value", "standardized_bound")]
            else:
                terms = [trace[k] for k in ("kappa_t1", "theorem1_v", "theorem1_g",
                                           "eq4_rhs_term1", "eq4_rhs_term2", "eq4_rhs_term3",
                                           "alg1_delta_r_tilde_t_term1", "alg1_delta_r_tilde_t_term2",
                                           "alg1_delta_r_tilde_t_term3", "alg1_delta_r_tilde_t_term4")]
                terms.append(value)
            error = StaticErrorEvaluator(0.1).evaluate(study.trials, study.direction)
            rows.append(dict(name=name, direction=direction, deterministic=deterministic,
                             x=x.tolist(), y=list(y), samples=samples.tolist(), legacy=legacy,
                             models=models, terms=list(map(float, terms)),
                             improvement=float(value), error=float(error),
                             stop=bool(value < error)))
    return rows


def trajectories():
    results = []
    budget = 100
    thresholds = {"branin": 35, "hartmann6": 0.3, "rosenbrock5": 1300}
    for name, threshold in thresholds.items():
        bounds, _ = CASES[name]
        distributions = {f"x{i}": optuna.distributions.FloatDistribution(*bound)
                         for i, bound in enumerate(bounds, 1)}
        for seed in range(20):
            study = optuna.create_study()
            rng = np.random.RandomState(seed)
            x = rng.uniform(*np.transpose(bounds), size=(budget, len(bounds)))
            y = [float(outcome(name, point)) for point in x]
            terminator = Terminator(RegretBoundEvaluator(min_n_trials=8, seed=seed),
                                    StaticErrorEvaluator(threshold), min_n_trials=8)
            stop = budget + 1
            for index, (point, value) in enumerate(zip(x, y, strict=True), 1):
                study.add_trial(optuna.trial.create_trial(
                    params=dict(zip(distributions, point, strict=True)),
                    distributions=distributions, value=value))
                if terminator.should_terminate(study):
                    stop = index
                    break
            results.append(dict(name=name, seed=seed, bounds=bounds, x=x.tolist(), y=y,
                                threshold=threshold, stop=stop))
    return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("components", "trajectories"))
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    pin_path = Path(__file__).resolve().parents[1] / "upstream.json"
    assert optuna.__version__ == json.loads(pin_path.read_text(encoding="utf-8"))["optuna"]
    optuna.logging.set_verbosity(optuna.logging.ERROR)
    torch.set_num_threads(1)
    result = components() if args.mode == "components" else trajectories()
    args.output.write_text(json.dumps(result, allow_nan=False), encoding="utf-8")
