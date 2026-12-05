function run_importance_checks(resultDirectory)
% Compare the native evaluators to live references from this CI platform.
root = pwd;
addpath(fullfile(root,"matlab"));
reference = jsondecode(fileread(fullfile(resultDirectory,"importance-upstream.json")));
assert(numel(reference.studies)>=20);
results = struct("study",{},"evaluator",{},"selector",{},"normalized",{}, ...
    "parameter",{},"reference",{},"actual",{});
for s = 1:numel(reference.studies)
    sample = reference.studies(s);
    study = optuna.Study(Directions=string(sample.directions(:)).',AutoSave=false);
    for t = 1:numel(sample.trials)
        row = sample.trials(t);
        params = struct();
        distributions = struct();
        for p = 1:numel(row.params)
            item = row.params(p);
            name = string(item.name);
            value = str2double(item.value);
            switch name
                case "x"
                    dist = optuna.FloatDistribution(-2,2);
                case "integer"
                    dist = optuna.IntDistribution(1,9,Step=2);
                case "log_float"
                    dist = optuna.FloatDistribution(0.01,100,Log=true);
                case "log_integer"
                    dist = optuna.IntDistribution(1,64,Log=true);
                case "mode"
                    dist = optuna.CategoricalDistribution(["A","B","C"]);
                    value = string(item.value);
                case "conditional"
                    dist = optuna.FloatDistribution(-1,1);
            end
            distributions.(name) = dist;
            params.(name) = value;
        end
        study.add_trial(optuna.create_trial(state=string(row.state), ...
            values=reshape(row.values,1,[]),params=params,distributions=distributions));
    end
    for c = 1:numel(sample.checks)
        check = sample.checks(c);
        index = 1 + (string(check.selector)=="objective_index");
        target = [];
        if string(check.selector)=="target"
            target = @(trial) trial.Values(2)+0.125*trial.Params.x;
        end
        tableResult = optuna.get_param_importances(study, ...
            evaluator=string(check.evaluator),normalize=check.normalize, ...
            objective_index=index,target=target,seed=sample.seed, ...
            n_trees=12,max_depth=6,target_quantile=0.25,region_quantile=0.8, ...
            evaluate_on_local=mod(sample.index,4)~=0);
        [found,rows] = ismember(string(check.names),tableResult.Parameter);
        assert(all(found) && height(tableResult)==numel(check.names));
        for p = 1:numel(rows)
            results(end+1) = struct("study",sample.index,"evaluator",check.evaluator, ...
                "selector",check.selector,"normalized",check.normalize, ...
                "parameter",check.names{p},"reference",check.values(p), ...
                "actual",tableResult.Importance(rows(p))); %#ok<AGROW>
        end
    end
end
receipt = struct(source_sha=getenv("GITHUB_SHA"), versions=reference.versions, ...
    studies=numel(reference.studies), comparisons=results);
writelines(string(jsonencode(receipt)),fullfile(resultDirectory,"importance-validation.json"));
expected = [results.reference];
measured = [results.actual];
errorRatio = abs(measured-expected)./max(1e-12,1e-10*abs(expected));
assert(all(errorRatio<=1),"Importance criterion exceeded. Maximum threshold ratio %.17g.",max(errorRatio));
end
