import importlib.metadata
import json
import sys
import warnings
from unittest.mock import patch

import numpy as np
import optuna
import torch
from scipy.stats import qmc
from optuna._gp import acqf, gp, prior
from optuna.samplers._gp.sampler import _standardize_values

torch.set_num_threads(1)
optuna.logging.set_verbosity(optuna.logging.ERROR)
X = np.array([[0.1, 0], [0.4, 1], [0.7, 0], [0.9, 2]])
query = torch.tensor([[0.2, 0], [0.8, 1]], dtype=torch.float64)
y, center, scale = _standardize_values(np.array([0.4, -0.2, 0.1, 0.7]))
categorical = torch.tensor([False, True])
theta = torch.tensor([0.25, -0.3, 0.4, -2.1], dtype=torch.float64, requires_grad=True)
x = torch.from_numpy(X)
model = gp.GPRegressor(
    X_train=x, y_train=torch.from_numpy(y), is_categorical=categorical,
    inverse_squared_lengthscales=theta[:2].exp(), kernel_scale=theta[2].exp(),
    noise_var=theta[3].exp()+prior.DEFAULT_MINIMUM_NOISE_VAR,
)
score = model.marginal_log_likelihood()+prior.default_log_prior(model)
gradient, = torch.autograd.grad(score, theta)
model._cache_matrix()
mean, var = model.posterior(query)
z = (mean-0.1)/(var+1e-12).sqrt()
samples = torch.tensor([[0.2, 0.3], [0.8, 0.1], [1.5, 0.9]], dtype=torch.float64)
lower = torch.tensor([[0., 0.5], [0.75, 0.]], dtype=torch.float64)
interval = torch.tensor([[0.75, 1.], [1., 1.5]], dtype=torch.float64)
def sequence():
    sampler = optuna.samplers.GPSampler(seed=84, n_startup_trials=4)
    study = optuna.create_study(sampler=sampler)
    study.optimize(lambda t: (t.suggest_float("x",-1,1)-0.3)**2
                   + 0.1*t.suggest_int("i",0,2)
                   + 0.2*t.suggest_categorical("c",[0,1]), n_trials=8)
    return [trial.params for trial in study.trials]
with warnings.catch_warnings():
    warnings.simplefilter("ignore")
    first, second = sequence(), sequence()
out = {
    "versions": {key: importlib.metadata.version(key) for key in ("optuna","numpy","scipy","torch")},
    "input": {"x": X.tolist(), "theta": theta.tolist(), "query": query.tolist()},
    "standardized": y.tolist(), "center": float(center), "scale": float(scale),
    "kernel": model.kernel(x,x).tolist(), "penalized_lml": score.item(),
    "gradient": gradient.tolist(), "posterior_mean": mean.tolist(), "posterior_variance": var.tolist(),
    "log_ei": acqf.logei(mean,var+1e-12,0.1).tolist(),
    "log_pi": torch.special.log_ndtr(z).tolist(),
    "log_ehvi": acqf.logehvi(samples,lower,interval).item(),
    "deterministic_probe": {"equal": first==second, "first": first, "second": second},
}
gradient_query = query.detach().clone().requires_grad_(True)
gradient_mean, gradient_variance = model.posterior(gradient_query)
gradient_ei = acqf.logei(gradient_mean, gradient_variance+1e-12, 0.1)
gradient_pi = torch.special.log_ndtr((gradient_mean-0.1)/(gradient_variance+1e-12).sqrt())
out["acquisition_gradient"] = {
    "log_ei": torch.autograd.grad(gradient_ei.sum(), gradient_query, retain_graph=True)[0].tolist(),
    "log_pi": torch.autograd.grad(gradient_pi.sum(), gradient_query)[0].tolist(),
}
running = torch.tensor([[0.3, 1.], [0.6, 2.]], dtype=torch.float64)
base = torch.tensor([[-0.2, 0.5, 1.0], [1.0, -0.3, 0.1], [0.7, 1.2, -0.5]], dtype=torch.float64)
with patch.object(gp, "sample_from_normal_sobol", return_value=base):
    conditional = gp.ConditionalGPRegressor(model, running, len(base), 0, 1e-12)
joint_samples = conditional.sample_joint_posterior(query).detach()
out["pending"] = {
    "running": running.tolist(), "base": base.tolist(),
    "fantasy": conditional.get_fantasy_samples().tolist(),
    "query": joint_samples[:, :, -1].tolist(),
    "q_log_ei": acqf._compute_mean_max_utility((joint_samples-0.1).clamp_min(1e-12).log()).tolist(),
}
out["sobol"] = qmc.Sobol(3, seed=173).random_base2(3).tolist()
out["torch_sobol"] = torch.quasirandom.SobolEngine(3, scramble=True, seed=173).draw(8, dtype=torch.float64).tolist()
def mixed_trace():
    sampler = optuna.samplers.GPSampler(seed=0, n_startup_trials=10)
    study = optuna.create_study(sampler=sampler)
    points, fits = [], []
    for _ in range(50):
        t = study.ask()
        x = t.suggest_float("x1", 0, 1)
        mesh = t.suggest_int("x2", 0, 4)
        mode = t.suggest_categorical("x3", ["a", "b", "c"])
        points.append([x, mesh, ["a", "b", "c"].index(mode), sampler._rng.rng.get_state()[2]])
        if sampler._gprs_cache_list:
            model = sampler._gprs_cache_list[0]
            fits.append(np.log([*model.inverse_squared_lengthscales.tolist(), model.kernel_scale.item(),
                                max(np.finfo(float).tiny, model.noise_var.item()-prior.DEFAULT_MINIMUM_NOISE_VAR)]).tolist())
        else:
            fits.append([])
        study.tell(t, (x-.3)**2+.15*(mesh-2)**2+.2*(mode!="b"))
    return {"points": points, "fits": fits}

out["mixed_trace"] = mixed_trace()

rng = np.random.default_rng(1064)
fits = []
for case in range(20):
    dims = case % 10 + 1
    n = 9 + case % 4
    x_fit = rng.uniform(size=(n, dims))
    mask = np.zeros(dims, dtype=bool)
    if case % 3 == 0:
        mask[-1] = True
        x_fit[:, -1] = rng.integers(0, 3, n)
    if dims > 1 and case % 3 == 1:
        x_fit[:, 0] = rng.integers(0, 5, n) / 4
    y_fit = np.sin(x_fit).sum(axis=1)
    deterministic = case % 2 == 0
    if not deterministic:
        y_fit += rng.normal(0, 0.2, n)
    standardized_fit = _standardize_values(y_fit)[0]
    oracle = gp.fit_kernel_params(x_fit, standardized_fit, mask, prior.default_log_prior,
                                  prior.DEFAULT_MINIMUM_NOISE_VAR, deterministic_objective=deterministic)
    fits.append(dict(x=x_fit.tolist(), y=y_fit.tolist(), categorical=mask.tolist(),
                     deterministic=deterministic,
                     upstream=(oracle.marginal_log_likelihood()+prior.default_log_prior(oracle)).item()))
out["fits"] = fits
with open(sys.argv[1], "w", encoding="utf-8", newline="\n") as output:
    json.dump(out, output, indent=2, allow_nan=False)
    output.write("\n")
