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
builders=struct();
builders.edf=@()optuna.plot_edf(multi,target=target,target_name="Benefit");
builders.hypervolume_history=@()optuna.plot_hypervolume_history(multi,[10,0]);
builders.intermediate_values=@()optuna.plot_intermediate_values(single);
builders.optimization_history=@()optuna.plot_optimization_history(single);
builders.param_importances=@()optuna.plot_param_importances(single);
builders.pareto_front=@()optuna.plot_pareto_front(multi);
builders.slice=@()optuna.plot_slice(multi,"group",target=target,target_name="Benefit");
builders.terminator_improvement=@()optuna.plot_terminator_improvement(single,plot_error=true, ...
    improvement_evaluator=optuna.BestValueStagnationEvaluator(10),min_n_trials=1);
builders.timeline=@()optuna.plot_timeline(single,n_recent_trials=8);
builders.contour=@()optuna.plot_contour(single,["group","x"]);
builders.rank=@()optuna.plot_rank(single,["group","x"]);
builders.parallel_coordinate=@()optuna.plot_parallel_coordinate(multi,["group","x"]);
figures=struct();
failures=strings(0,1);
for name=reshape(string(fieldnames(builders)),1,[])
    draw=builders.(name);
    try
        figures.(name)=draw();
    catch problem
        failures(end+1,1)=name+newline+string(getReport(problem,"extended"));
    end
end
if ~isempty(failures)
    items=struct2cell(figures);
    close([items{:}]);
    error("optuna:VisualizationFixture","%s",strjoin(failures,newline));
end
assert(optuna.is_available());
end
