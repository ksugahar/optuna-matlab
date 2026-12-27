function result=get_param_importances(study,options)
%GET_PARAM_IMPORTANCES Evaluate parameter importance natively using the pinned Optuna algorithms.
arguments
    study (1,1) optuna.Study
    options.evaluator (1,1) string = "ped_anova"
    options.params string = strings(1,0)
    options.normalize (1,1) logical = true
    options.objective_index double {mustBeInteger,mustBePositive} = []
    options.seed (1,1) double {mustBeInteger,mustBeNonnegative} = 0
    options.n_trees (1,1) double {mustBeInteger,mustBePositive} = 64
    options.max_depth (1,1) double {mustBeInteger,mustBePositive} = 64
    options.target_quantile (1,1) double = 0.1
    options.region_quantile (1,1) double = 1.0
    options.evaluate_on_local (1,1) logical = true
    options.target = []
end
objective = options.objective_index;
if ~isempty(objective) && (~isscalar(objective) || objective>numel(study.Directions))
    error("optuna:ImportanceObjective", ...
        "objective_index exceeds the number of study objectives.");
end
numbers = study.TrialTable.TrialNumber(study.TrialTable.State=="COMPLETE");
if isempty(numbers)
    error("optuna:ImportanceTrials", ...
        "Parameter importance requires at least one COMPLETE trial.");
end
evaluator = lower(options.evaluator);
joint = isempty(objective) && isempty(options.target) && ...
    numel(study.Directions)>1 && ismember(evaluator,["ped_anova","ped-anova"]);
if isempty(objective), objective=1; end
targets = zeros(size(numbers));
if isempty(options.target)
    selected = objective;
    if joint, selected=1:numel(study.Directions); end
    targets = zeros(numel(numbers),numel(selected));
    for column = 1:numel(selected)
        objectives = study.ObjectiveTable( ...
            study.ObjectiveTable.ObjectiveIndex == selected(column),:);
        [found,index] = ismember(numbers,objectives.TrialNumber);
        if ~all(found)
            error("optuna:ImportanceObjective","A completed trial lacks the selected objective.");
        end
        targets(:,column) = objectives.Value(index);
    end
else
    trials = study.get_trials();
    [found,index] = ismember(numbers,[trials.Number]);
    if ~all(found)
        error("optuna:ImportanceTarget","Could not resolve completed trials.");
    end
    for n = 1:numel(numbers)
        value = options.target(trials(index(n)));
        if ~isnumeric(value) || ~isreal(value) || ~isscalar(value)
            error("optuna:ImportanceTarget", ...
                "The target callback must return a real numeric scalar.");
        end
        targets(n) = value;
    end
end
switch evaluator
    case {"ped_anova","ped-anova"}
        if ~joint && isempty(options.target) && study.Directions(objective)=="maximize"
            targets = -targets;
        end
        [names,values] = optuna.internal.pedAnovaImportance(study,numbers,targets,options);
    case {"fanova","mdi","mean_decrease_impurity"}
        [names,values] = optuna.internal.forestImportance( ...
            study,numbers,targets,options,evaluator=="fanova");
    otherwise
        error("optuna:ImportanceEvaluator","evaluator must be fanova, mdi, or ped_anova.");
end
[~,order] = sort(values,"ascend");
order = flipud(order(:));
names = names(order);
values = values(order);
if options.normalize && ~isempty(values)
    total = sum(values);
    if total == 0
        values(:) = 1/numel(values);
    else
        values = values/total;
    end
end
result = table(names(:),values(:),'VariableNames',{'Parameter','Importance'});
end
