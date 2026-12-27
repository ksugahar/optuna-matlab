function fig=visualization(kind,study,varargin)
%VISUALIZATION Plot trial snapshots with native MATLAB graphics.
[options,targetAxes]=parseOptions(kind,varargin);
if isempty(targetAxes)
    fig=figure(Name=options.title,NumberTitle="off");
else
    fig=ancestor(targetAxes,"figure");
end
try
    switch kind
        case {"slice","rank","contour","parallel_coordinate"}
            optuna.internal.parameterVisualization(kind,study,options,fig,targetAxes);
        otherwise
            ax=targetAxes;
            if isempty(ax), ax=axes(fig); end
            wasHeld=ishold(ax);
            hold(ax,"on");
            restore=onCleanup(@() restoreHold(ax,wasHeld));
            switch kind
                case "edf"
                    drawEdf(ax,study,options);
                case "optimization_history"
                    drawHistory(ax,study,options);
                case "intermediate_values"
                    drawIntermediate(ax,study);
                case "hypervolume_history"
                    drawHypervolume(ax,study,options.reference_point);
                case "pareto_front"
                    drawPareto(ax,study,options);
                case "param_importances"
                    drawImportances(ax,study,options);
                case "terminator_improvement"
                    drawImprovement(ax,study,options);
                case "timeline"
                    drawTimeline(ax,study,options.n_recent_trials);
            end
            title(ax,options.title,Interpreter="none");
    end
catch cause
    if isempty(targetAxes) && isgraphics(fig), delete(fig); end
    rethrow(cause);
end
end

function [o,ax]=parseOptions(kind,input)
o=struct(target=[],target_name="Objective Value",params=strings(1,0), ...
    reference_point=[],error_bar=false,evaluator=[],target_names=[], ...
    include_dominated_trials=true,constraints_func=[],targets=[], ...
    plot_error=false,improvement_evaluator=[],error_evaluator=[], ...
    min_n_trials=20,n_recent_trials=[],title="");
switch kind
    case "contour"
        o.title="Contour Plot"; positional=["params"];
    case "slice"
        o.title="Slice Plot"; positional=["params"];
    case "rank"
        positional=["params"];
    case "parallel_coordinate"
        o.title="Parallel Coordinate Plot"; positional=["params"];
    case "edf"
        o.title="Empirical Distribution Function Plot"; positional=strings(1,0);
    case "optimization_history"
        o.title="Optimization History Plot"; positional=strings(1,0);
    case "intermediate_values"
        o.title="Intermediate Values Plot"; positional=strings(1,0);
    case "hypervolume_history"
        o.title="Hypervolume History Plot"; positional=["reference_point"];
    case "pareto_front"
        o.title="Pareto-front Plot"; positional=["target_names"];
    case "param_importances"
        o.title="Hyperparameter Importances"; positional=["evaluator","params"];
    case "terminator_improvement"
        o.title="Terminator Improvement Plot"; positional=["plot_error"];
    case "timeline"
        o.title="Timeline Plot"; positional=["n_recent_trials"];
end
ax=[];
names=string(fieldnames(o));
aliases=erase(names,"_");
p=1;
i=1;
while i<=numel(input)
    arg=input{i};
    if (ischar(arg) || (isstring(arg)&&isscalar(arg)))
        name=erase(lower(string(arg)),"_");
        match=find(aliases==name,1);
        if name=="ax" || (name=="target" && i<numel(input) && isgraphics(input{i+1},"axes"))
            match=0;
        end
        if ~isempty(match)
            if i==numel(input), error("optuna:PlotOptions","Missing value for %s.",arg); end
            if match==0
                ax=input{i+1};
                if ~isscalar(ax) || ~isgraphics(ax,"axes")
                    error("optuna:PlotAxes","Target must be an axes.");
                end
            else
                o.(names(match))=input{i+1};
            end
            i=i+2;
            continue
        end
    end
    if p>numel(positional), error("optuna:PlotOptions","Unexpected plot argument."); end
    o.(positional(p))=arg;
    p=p+1;
    i=i+1;
end
o.target_name=string(o.target_name);
if kind=="rank", o.title="Rank ("+o.target_name+")"; end
end

function restoreHold(ax,wasHeld)
if ~wasHeld && isgraphics(ax), hold(ax,"off"); end
end

function labels(ax,x,y)
xlabel(ax,x,Interpreter="none");
ylabel(ax,y,Interpreter="none");
end

function showLegend(ax)
legend(ax,"show",Interpreter="none",Location="best");
end

function values=targetValues(study,trials,target)
if isempty(target)
    if numel(study.Directions)>1
        error("optuna:PlotTarget","Specify a target for a multi-objective study.");
    end
    values=[trials.Value];
else
    values=arrayfun(target,trials);
end
end

function drawEdf(ax,studies,o)
labels(ax,o.target_name,"Cumulative Probability");
values=cell(1,numel(studies));
for i=1:numel(studies)
    data=targetValues(studies(i),studies(i).get_trials("COMPLETE"),o.target);
    values{i}=data(isfinite(data));
end
allValues=[values{:}];
if isempty(allValues), return; end
x=linspace(min(allValues),max(allValues),100);
for i=1:numel(studies)
    if isempty(values{i}), continue; end
    plot(ax,x,mean(values{i}(:)<=x,1),DisplayName=studies(i).Name);
end
ylim(ax,[0,1]);
showLegend(ax);
end

function drawHistory(ax,studies,o)
labels(ax,"Trial",o.target_name);
numbers=cell(1,numel(studies));
values=numbers; best=numbers; rejected=numbers; accepted=numbers;
for i=1:numel(studies)
    study=studies(i);
    trials=reshape(study.get_trials(),1,[]);
    complete=[trials.State]=="COMPLETE";
    numbers{i}=[trials.Number];
    y=nan(size(complete));
    y(complete)=targetValues(study,trials(complete),o.target);
    feasible=arrayfun(@(t)all(t.Constraints<=0),trials);
    accepted{i}=complete & feasible;
    rejected{i}=y;
    rejected{i}(feasible)=NaN;
    y(~feasible)=NaN;
    values{i}=y;
    if isempty(o.target)
        if study.Directions(1)=="minimize"
            best{i}=cummin(fillmissing(y,"constant",Inf));
        else
            best{i}=cummax(fillmissing(y,"constant",-Inf));
        end
    end
end
if o.error_bar && ~isempty(studies)
    acceptedNumbers=cellfun(@(n,m)n(m),numbers,accepted,UniformOutput=false);
    x=unique([acceptedNumbers{:}]);
    historyAggregate(ax,x,numbers,values,accepted,o.target_name,"o");
    if isempty(o.target)
        allTrials=cellfun(@(n)true(size(n)),numbers,UniformOutput=false);
        historyAggregate(ax,x,numbers,best,allTrials,"Best Value","-");
    end
else
    for i=1:numel(studies)
        if isempty(numbers{i}), continue; end
        suffix="";
        if numel(studies)>1, suffix=" of "+studies(i).Name; end
        mask=~isnan(values{i});
        plot(ax,numbers{i}(mask),values{i}(mask),"o",DisplayName=o.target_name+suffix);
        if ~isempty(best{i}), plot(ax,numbers{i},best{i},DisplayName="Best Value"+suffix); end
    end
end
x=[numbers{:}]; y=[rejected{:}]; visible=~isnan(y);
if any(visible)
    scatter(ax,x(visible),y(visible),DisplayName="Infeasible Trial",HandleVisibility="off");
end
if ~isempty(ax.Children), showLegend(ax); end
end

function historyAggregate(ax,x,numbers,values,included,name,style)
if isempty(x), return; end
data=nan(numel(numbers),numel(x));
hasNaN=false(size(x));
for i=1:numel(numbers)
    [present,idx]=ismember(numbers{i},x);
    keep=present & included{i} & ~isinf(values{i});
    data(i,idx(keep))=values{i}(keep);
    hasNaN(idx(keep & isnan(values{i})))=true;
end
means=mean(data,1,"omitnan");
deviations=std(data,1,1,"omitnan");
means(hasNaN)=NaN;
deviations(hasNaN)=NaN;
errorbar(ax,x,means,deviations,style,DisplayName=name);
end

function drawIntermediate(ax,study)
labels(ax,"Step","Intermediate Value");
trials=study.get_trials(["PRUNED","COMPLETE","RUNNING"]);
for t=reshape(trials,1,[])
    if isempty(t.IntermediateValues), continue; end
    values=sortrows(t.IntermediateValues,"Step");
    plot(ax,values.Step,values.Value,"-o",DisplayName="Trial"+t.Number);
end
end

function [trials,points,signs]=objectivePoints(study)
trials=reshape(study.get_trials("COMPLETE"),1,[]);
signs=1-2*(study.Directions=="maximize");
points=reshape([trials.Values],numel(signs),[]).';
end

function drawHypervolume(ax,study,ref)
labels(ax,"Trial","Hypervolume");
[trials,points,signs]=objectivePoints(study);
if numel(signs)<2 || numel(ref)~=numel(signs)
    error("optuna:PlotReference","Reference point must match the multi-objective study.");
end
ref=reshape(ref,1,[]).*signs;
points=points.*signs;
valid=all(points<=ref,2) & arrayfun(@(t)all(t.Constraints<=0),trials).';
volume=zeros(1,numel(trials));
for i=1:numel(trials)
    used=find(valid(1:i));
    volume(i)=boxUnion(points(used,:),ref);
end
plot(ax,[trials.Number],volume,"-o");
end

function volume=boxUnion(points,ref)
if isempty(points)
    volume=0;
elseif numel(ref)==1
    volume=ref-min(points);
else
    edges=unique([points(:,1);ref(1)]);
    volume=0;
    for i=1:numel(edges)-1
        active=points(:,1)<=edges(i);
        volume=volume+(edges(i+1)-edges(i))*boxUnion(points(active,2:end),ref(2:end));
    end
end
end

function drawPareto(ax,study,o)
[trials,points,signs]=objectivePoints(study);
if isempty(o.constraints_func)
    feasible=arrayfun(@(t)all(t.Constraints<=0),trials);
else
    feasible=arrayfun(@(t)all(o.constraints_func(t)<=0),trials);
end
dominates=points.*signs;
front=feasible;
for i=find(feasible)
    front(i)=~any(feasible.' & all(dominates<=dominates(i,:),2) & ...
        any(dominates<dominates(i,:),2));
end
names=string(o.target_names);
if isempty(o.targets)
    coordinates=points;
else
    rows=arrayfun(o.targets,trials,UniformOutput=false);
    if isempty(rows)
        coordinates=zeros(0,numel(names));
    else
        rows=cellfun(@(x)reshape(x,1,[]),rows,UniformOutput=false);
        coordinates=vertcat(rows{:});
    end
end
n=size(coordinates,2);
if ~ismember(n,[2,3]), error("optuna:PlotTargets","Pareto plots require two or three targets."); end
if isempty(names), names=study.metric_names(); end
if isempty(names), names="Objective "+(0:n-1); end
if numel(names)~=n, error("optuna:PlotTargets","Target names must match target count."); end
labels(ax,names(1),names(2));
if n==3, zlabel(ax,names(3),Interpreter="none"); view(ax,3); end
groups={~feasible,feasible & ~front,front};
colors={[.8 .8 .8],[.25 .52 .8],[.87 .23 .23]};
for g=1:numel(groups)
    if g==2 && ~o.include_dominated_trials, continue; end
    selected=groups{g};
    if ~any(selected), continue; end
    x=coordinates(selected,:);
    if n==2
        h=scatter(ax,x(:,1),x(:,2),32,colors{g},"filled");
    else
        h=scatter3(ax,x(:,1),x(:,2),x(:,3),32,colors{g},"filled");
    end
    h.UserData=[trials(selected).Number];
end
end

function drawImportances(ax,study,o)
labels(ax,"Hyperparameter Importance","Hyperparameter");
if isempty(study.get_trials("COMPLETE")), return; end
names=study.metric_names();
if isempty(names)
    names=o.target_name;
    if numel(study.Directions)>1, names=o.target_name+" "+(0:numel(study.Directions)-1); end
end
if ~isempty(o.target), names=o.target_name; end
series=cell(1,numel(names));
params=strings(0,1);
for i=1:numel(names)
    target=o.target;
    if isempty(target) && numel(study.Directions)>1, target=@(t)t.Values(i); end
    if isempty(o.evaluator)
        result=optuna.get_param_importances(study,params=string(o.params),target=target);
    elseif isa(o.evaluator,"optuna.BaseImportanceEvaluator")
        result=o.evaluator.evaluate(study,string(o.params),target=target);
    else
        result=optuna.get_param_importances(study,evaluator=string(o.evaluator), ...
            params=string(o.params),target=target);
    end
    series{i}=flipud(result);
    params=unique([params;series{i}.Parameter],"stable");
end
data=nan(numel(params),numel(names));
for i=1:numel(names)
    [~,idx]=ismember(series{i}.Parameter,params);
    data(idx,i)=series{i}.Importance;
end
if isempty(params), return; end
h=barh(ax,1:numel(params),data);
for i=1:numel(h), h(i).DisplayName=names(i); end
yticks(ax,1:numel(params)); yticklabels(ax,params);
ax.TickLabelInterpreter="none";
showLegend(ax);
end

function drawImprovement(ax,study,o)
labels(ax,"Trial","Terminator Improvement");
if numel(study.Directions)>1
    error("optuna:PlotTarget","Terminator improvement requires a single objective.");
end
improvement=o.improvement_evaluator;
err=o.error_evaluator;
if isempty(improvement), improvement=optuna.RegretBoundEvaluator(); end
if isempty(err)
    if isa(improvement,"optuna.BestValueStagnationEvaluator")
        err=optuna.StaticErrorEvaluator(0);
    else
        err=optuna.CrossValidationErrorEvaluator();
    end
end
trials=reshape(study.get_trials(),1,[]);
complete=[trials.State]=="COMPLETE";
first=find(complete,1);
if isempty(first), return; end
x=[trials(first:end).Number];
y=zeros(size(x)); errors=y;
for i=first:numel(trials)
    prefix=trials(1:i);
    prefix=prefix(complete(1:i));
    y(i-first+1)=improvement.evaluate(prefix,study.Directions(1));
    if o.plot_error, errors(i-first+1)=err.evaluate(prefix,study.Directions(1)); end
end
last=min(numel(x),o.min_n_trials+1);
light=plot(ax,x(1:last),y(1:last),"-o",Color=[.6,.75,.89], ...
    DisplayName="Terminator Improvement");
if numel(x)>o.min_n_trials
    light.HandleVisibility="off";
    plot(ax,x(last:end),y(last:end),"-o",Color=[.0,.45,.74], ...
        DisplayName="Terminator Improvement");
end
if o.plot_error, plot(ax,x,errors,"-o",DisplayName="Error"); end
showLegend(ax);
end

function drawTimeline(ax,study,recent)
labels(ax,"Datetime","Trial");
trials=reshape(study.get_trials(),1,[]);
if isempty(trials), return; end
starts=[trials.DatetimeStart]; ends=[trials.DatetimeComplete];
nowTime=datetime("now",TimeZone="local");
latest=max(ends,[],"omitmissing");
if isnat(latest), latest=nowTime; end
running=[trials.State]=="RUNNING";
durations=ends-starts;
maxDuration=max(durations,[],"omitmissing");
if any(running) && (ismissing(maxDuration) || any(nowTime-starts(running)<5*maxDuration))
    latest=nowTime;
end
small=seconds(1);
starts(isnat(starts))=latest;
ends(running)=latest+small;
missing=isnat(ends); ends(missing)=starts(missing)+small;
if ~isempty(recent) && recent>0
    selected=max(1,numel(trials)-recent+1):numel(trials);
    trials=trials(selected); starts=starts(selected); ends=ends(selected);
end
states=[trials.State];
infeasible=arrayfun(@(t)any(t.Constraints>0),trials);
states(states=="COMPLETE" & infeasible)="INFEASIBLE";
names=["INFEASIBLE","COMPLETE","FAIL","PRUNED","RUNNING","WAITING"];
colors=[.8 .8 .8;0 0 1;1 0 0;1 .65 0;0 .5 0;.5 .5 .5];
for g=1:numel(names)
    indices=find(states==names(g));
    for i=indices
        h=plot(ax,[starts(i),ends(i)],repmat(trials(i).Number,1,2), ...
            LineWidth=6,Color=colors(g,:),DisplayName=names(g));
        if i~=indices(1), h.HandleVisibility="off"; end
    end
end
showLegend(ax);
end
