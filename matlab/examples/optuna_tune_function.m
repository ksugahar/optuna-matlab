function study = optuna_tune_function()
%OPTUNA_TUNE_FUNCTION Minimize a function with a conditional search space.
study = optuna.create_study(direction="minimize", sampler=optuna.TPESampler(Seed=42));
study.optimize(@objective,12);
best = study.bestSolution();
assert(isfinite(best.value));
end

function loss = objective(trial)
method = trial.suggest_categorical("method", ["linear","quadratic"]);
x = trial.suggest_float("x",-3,3);
loss = (x-1)^2;
if string(method) == "quadratic"
    y = trial.suggest_float("y",-2,2);
    loss = loss + (y+0.5)^2;
end
end
