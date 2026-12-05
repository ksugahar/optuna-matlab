function run_terminator_checks(mode,inputFile,outputFile)
% Compare against live Optuna references produced on this runner.
addpath(fullfile(pwd,"matlab"));
staticError=optuna.StaticErrorEvaluator(0.1);
rows=jsondecode(fileread(inputFile));
comparisons=cell(numel(rows),1);
for index=1:numel(rows)
    row=rows(index);
    if mode=="components"
        trials=optuna.FrozenTrial.empty(0,1);
        bounds=repmat([0 1],size(row.x,2),1);
        for n=1:numel(row.y)
            trials(n,1)=makeTrial(row.x(n,:),row.y(n),bounds);
        end
        if string(row.name)=="regret"
            model=fixedModel(row.models(1),false);
            [bound,terms]=optuna.internal.TerminatorGP.regret(model,model.x,row.samples,0.1);
            y=row.y;
            if string(row.direction)=="minimize", y=-y; end
            sorted=sort(y,"descend");
            actual=bound*max(1e-10,std(y(y>=sorted(5)),1));
        else
            previous=fixedModel(row.models(1),row.deterministic);
            current=fixedModel(row.models(2),row.deterministic);
            [actual,terms]=optuna.internal.TerminatorGP.emmr(current.x,row.models(2).y,previous,current,row.samples,0.1);
        end
        errorValue=staticError.evaluate(trials,row.direction);
        actual=[terms,actual,errorValue];
        expected=[row.terms(:)',row.improvement,row.error];
        tolerance=max(1e-12,1e-10*abs(expected));
        comparisons{index}=struct(name=row.name,direction=row.direction, ...
            actual=actual,expected=expected,tolerance=tolerance,legacy=row.legacy, ...
            stop=(actual(end-1)<errorValue),expected_stop=row.stop);
    else
        study=optuna.Study(AutoSave=false);
        terminator=optuna.Terminator(ImprovementEvaluator= ...
            optuna.RegretBoundEvaluator(min_n_trials=8,seed=row.seed), ...
            ErrorEvaluator=optuna.StaticErrorEvaluator(row.threshold),MinNTrials=8);
        stop=numel(row.y)+1;
        for n=1:numel(row.y)
            study.add_trial(makeTrial(row.x(n,:),row.y(n),row.bounds));
            if terminator.should_terminate(study)
                stop=n;
                break
            end
        end
        delete(study);
        comparisons{index}=struct(name=row.name,seed=row.seed, ...
            actual=stop,expected=row.stop);
    end
end
result=struct(source_sha=getenv("GITHUB_SHA"),mode=mode,comparisons={comparisons});
writelines(string(jsonencode(result)),outputFile);
if mode=="components"
    for row=comparisons'
        check=row{1};
        assert(all(abs(check.actual-check.expected)<=check.tolerance) && ...
            check.stop==check.expected_stop,"T1 mismatch for %s (%s).",check.name,check.direction);
    end
else
    results=[comparisons{:}];
    for name=unique(string({results.name}))
        selected=results(string({results.name})==name);
        assert(numel(selected)==20 && all(arrayfun(@(r) ...
            isscalar(r.actual) && isscalar(r.expected),selected)),"Missing stop for %s.",name);
        assert(nnz([selected.expected]<=100)>=10,"Upstream did not stop on most %s seeds.",name);
        differences=abs([selected.actual]-[selected.expected]);
        assert(nnz(differences==0)>=18 && all(differences<=2),"T2 mismatch for %s.",name);
    end
end
end

function model=fixedModel(data,deterministic)
model=optuna.internal.TerminatorGP.model(data.x,data.y(:), ...
    false(1,size(data.x,2)),deterministic,data.theta(:));
end

function trial=makeTrial(x,y,bounds)
params=struct();
distributions=struct();
for axis=1:numel(x)
    name="x"+axis;
    params.(name)=x(axis);
    distributions.(name)=optuna.FloatDistribution(bounds(axis,1),bounds(axis,2));
end
trial=optuna.create_trial(value=y,params=params,distributions=distributions);
end
