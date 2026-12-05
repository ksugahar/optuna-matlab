"""Trace the stored PED-ANOVA case in pinned upstream Python, outside MATLAB."""

import json
import math
import os
from pathlib import Path

import numpy as np
import optuna
from optuna.importance import PedAnovaImportanceEvaluator, get_param_importances
from optuna.importance._ped_anova.scott_parzen_estimator import build_parzen_estimator_on_grid


class TracedPedAnova(PedAnovaImportanceEvaluator):
    def __init__(self):
        super().__init__(target_quantile=0.25, region_quantile=1.0)
        self.trace = {}

    def _compute_pearson_divergence(self, name, distribution, target_trials, region_trials):
        value = super()._compute_pearson_divergence(
            name, distribution, target_trials, region_trials
        )
        top, size = build_parzen_estimator_on_grid(
            name, distribution, target_trials, self._n_steps, self._prior_weight
        )
        local, _ = build_parzen_estimator_on_grid(
            name, distribution, region_trials, self._n_steps, self._prior_weight
        )
        grid = np.arange(size)
        pdf_top = top.pdf(grid) + 1e-12
        pdf_local = local.pdf(grid) + 1e-12
        squared = (pdf_top / pdf_local - 1) ** 2
        terms = (pdf_local * squared).tolist()
        sequential = 0.0
        for term in terms:
            sequential += term
        self.trace[name] = {
            "target_trials": [trial.number for trial in target_trials],
            "region_trials": [trial.number for trial in region_trials],
            "pdf_top": pdf_top.tolist(),
            "pdf_local": pdf_local.tolist(),
            "upstream_dot": value,
            "recomputed_dot": float(pdf_local @ squared),
            "numpy_sum": float(np.sum(terms)),
            "sequential_sum": sequential,
            "math_fsum": math.fsum(terms),
        }
        return value


def main():
    root = Path(__file__).resolve().parents[1]
    fixture = json.loads((root / "oracles/optuna_oracle.json").read_text(encoding="utf-8"))
    importance = fixture["importance"]
    contract = importance["public_evaluators"]["ped_anova"]
    study = optuna.create_study()
    distributions = {
        "x": optuna.distributions.FloatDistribution(-1.0, 1.0),
        "y": optuna.distributions.FloatDistribution(0.0, 1.0),
        "mode": optuna.distributions.CategoricalDistribution(["A", "B", "C"]),
    }
    for row in importance["trials"]:
        study.add_trial(optuna.trial.create_trial(
            value=row["value"],
            params={key: row[key] for key in distributions},
            distributions=distributions,
        ))
    evaluator = TracedPedAnova()
    values = get_param_importances(study, evaluator=evaluator, normalize=False)
    receipt = {
        "source_sha": os.environ["GITHUB_SHA"],
        "optuna": optuna.__version__,
        "numpy": np.__version__,
        "numpy_config": np.show_config(mode="dicts"),
        "openblas_coretype": os.environ.get("OPENBLAS_CORETYPE"),
        "numpy_disabled_cpu_features": os.environ.get("NPY_DISABLE_CPU_FEATURES"),
        "expected": dict(zip(contract["parameter_order"], contract["values"], strict=True)),
        "upstream": values,
        "pearson_divergence": evaluator.trace,
    }
    print(json.dumps(receipt, indent=2))


if __name__ == "__main__":
    main()
