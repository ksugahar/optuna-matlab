function values = optuna_pareto_example()
%OPTUNA_PARETO_EXAMPLE Find a front for two competing objectives.
study = optuna.create_study(directions=["minimize","minimize"], ...
    sampler=optuna.NSGAIISampler(Seed=7,PopulationSize=8));
study.optimize(@objectives,24);
front = study.best_trials;
values = reshape([front.Values],2,[]).';
assert(size(values,1)>1 && all(isfinite(values),"all"));
end

function values = objectives(trial)
x = trial.suggest_float("x",-1,3);
values = [x^2,(x-2)^2];
end
