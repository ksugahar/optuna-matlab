function figures=visualization_fixture(rows)
%VISUALIZATION_FIXTURE Build single- and multi-objective trials without Python.
single=optuna.Study(Name="Single",AutoSave=false);
multi=optuna.Study(Name="Multi",Directions=["minimize","maximize"],AutoSave=false);
cleanup=onCleanup(@() delete([single,multi]));
multi.set_metric_names(["Cost","Benefit"]);
distributions=struct(x=optuna.FloatDistribution(.1,10,Log=true), ...
    group=optuna.CategoricalDistribution(["z","a"]));
for i=1:numel(rows)
    r=rows(i);
    values=NaN;
    pair=NaN;
    if string(r.state)=="COMPLETE"
        values=r.value;
        pair=[r.value,r.benefit];
    end
    params=struct(x=r.x,group=string(r.group));
    start=datetime(r.start,InputFormat="yyyy-MM-dd'T'HH:mm:ss");
    finish=datetime(r.end_time,InputFormat="yyyy-MM-dd'T'HH:mm:ss");
    intermediate=table([0;2],r.steps(:),[start;finish], ...
        VariableNames={'Step','Value','Timestamp'});
    for study=[single,multi]
        if study==single, objectives=values; else, objectives=pair; end
        study.add_trial(optuna.create_trial(state=string(r.state),values=objectives, ...
            params=params,distributions=distributions,intermediate_values=intermediate, ...
            constraints=struct(limit=r.constraint),datetime_start=start,datetime_complete=finish));
    end
end
target=@(t)t.Values(2);
figures=struct();
figures.edf=optuna.plot_edf(multi,target=target,target_name="Benefit");
figures.hypervolume_history=optuna.plot_hypervolume_history(multi,[10,0]);
figures.intermediate_values=optuna.plot_intermediate_values(single);
figures.optimization_history=optuna.plot_optimization_history(single);
figures.param_importances=optuna.plot_param_importances(single);
figures.pareto_front=optuna.plot_pareto_front(multi);
figures.slice=optuna.plot_slice(multi,"group",target=target,target_name="Benefit");
figures.terminator_improvement=optuna.plot_terminator_improvement(single,plot_error=true, ...
    improvement_evaluator=optuna.BestValueStagnationEvaluator(10),min_n_trials=1);
figures.timeline=optuna.plot_timeline(single,n_recent_trials=8);
figures.contour=optuna.plot_contour(single,["group","x"]);
figures.rank=optuna.plot_rank(single,["group","x"]);
figures.parallel_coordinate=optuna.plot_parallel_coordinate(multi,["group","x"]);
assert(optuna.is_available());
end
