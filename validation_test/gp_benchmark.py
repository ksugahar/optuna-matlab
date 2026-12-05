"""Live upstream side of the native GPSampler benchmark."""
import json
import math
import sys
import time

import numpy as np
import optuna
import torch

CASES = {
    "branin": ([(-5., 10.), (0., 15.)], 0.39788735772973816),
    "hartmann6": ([(0., 1.)]*6, -3.32236801141551),
    "rosenbrock5": ([(-2., 2.)]*5, 0.),
    "mixed": ([(0., 1.), (0, 4), ["a", "b", "c"]], 0.),
    "constrained": ([(0., 1.), (0., 1.)], 0.),
    "two_objective": ([(0., 1.), (0., 1.)], 3.5),
}

def outcome(name, x):
    if name == "branin":
        return (x[1]-5.1*x[0]**2/(4*math.pi**2)+5*x[0]/math.pi-6)**2 + 10*(1-1/(8*math.pi))*math.cos(x[0])+10
    if name == "hartmann6":
        a = np.array([[10,3,17,3.5,1.7,8],[.05,10,17,.1,8,14],[3,3.5,1.7,10,17,8],[17,8,.05,10,.1,14]])
        p = 1e-4*np.array([[1312,1696,5569,124,8283,5886],[2329,4135,8307,3736,1004,9991],
                            [2348,1451,3522,2883,3047,6650],[4047,8828,8732,5743,1091,381]])
        return -np.dot([1.,1.2,3.,3.2],np.exp(-np.sum(a*(x-p)**2,axis=1)))
    if name == "rosenbrock5":
        x = np.asarray(x)
        return np.sum(100*(x[1:]-x[:-1]**2)**2+(1-x[:-1])**2)
    if name == "mixed":
        return (x[0]-.3)**2+.15*(x[1]-2)**2+.2*(x[2]!="b")
    if name == "constrained":
        return (x[0]-.25)**2+(x[1]-.75)**2
    return x[0]+x[1]**2, 1-x[0]+x[1]**2

def hypervolume(values):
    area, height = 0., 2.
    for x, y in sorted(values):
        if y < height:
            area += (2-x)*(height-y)
            height = y
    return area

def run(name, bounds, seed):
    def objective(trial):
        x = []
        for dim, bound in enumerate(bounds,1):
            key = f"x{dim}"
            if isinstance(bound,list):
                x.append(trial.suggest_categorical(key,bound))
            elif isinstance(bound[0],int):
                x.append(trial.suggest_int(key,*bound))
            else:
                x.append(trial.suggest_float(key,*bound))
        if name == "constrained":
            trial.set_constraint("budget",sum(x)-1.2)
        return outcome(name,x)

    multi = name == "two_objective"
    sampler = optuna.samplers.GPSampler(seed=seed,n_startup_trials=10)
    study = optuna.create_study(sampler=sampler,directions=["minimize"]*(1+multi))
    start = time.perf_counter()
    study.optimize(objective,n_trials=50)
    value = hypervolume([t.values for t in study.trials]) if multi else study.best_value
    return {"seed":seed,"best":float(value),"seconds":time.perf_counter()-start}

if __name__ == "__main__":
    torch.set_num_threads(1)
    optuna.logging.set_verbosity(optuna.logging.ERROR)
    names = [sys.argv[2]] if len(sys.argv) > 2 else list(CASES)
    report = {}
    for name in names:
        bounds, optimum = CASES[name]
        runs = []
        for seed in range(20):
            record = run(name,bounds,seed)
            runs.append(record)
            print(f"{name} seed={seed} best={record['best']:.17g} seconds={record['seconds']:.3f}",flush=True)
        report[name] = {"optimum":optimum,"runs":runs}
        with open(sys.argv[1],"w",encoding="utf-8") as stream:
            json.dump(report,stream,indent=2,allow_nan=False)
