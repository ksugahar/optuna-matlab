function parameterVisualization(kind,study,o,fig,targetAxes)
%PARAMETERVISUALIZATION Prepare parameter coordinates and draw their panels.
trials=reshape(study.get_trials("COMPLETE"),1,[]);
multi=numel(study.Directions)>1 && isempty(o.target);
if multi && kind~="parallel_coordinate"
    error("optuna:PlotTarget","Specify a target for a multi-objective study.");
end
if isempty(o.target)
    objective=reshape([trials.Values],numel(study.Directions),[]).';
else
    objective=arrayfun(o.target,trials).';
end
finite=all(isfinite(objective),2);
trials=trials(finite);
objective=objective(finite,:);
feasible=arrayfun(@(t)all(t.Constraints<=0),trials);
parameterRows=study.ParamTable;
parameterRows=parameterRows(ismember(parameterRows.TrialNumber,[trials.Number]),:);
allParams=unique(parameterRows.Name);
params=sort(unique(reshape(string(o.params),1,[])));
if isempty(params), params=reshape(allParams,1,[]); end
if isempty(trials), params=strings(1,0); end
if ~all(ismember(params,allParams))
    error("optuna:PlotParameters","A requested parameter does not exist in the study.");
end
dimensions=cell(1,numel(params));
for i=1:numel(params)
    rows=parameterRows(parameterRows.Name==params(i),:);
    dimensions{i}=parameterAxis([trials.Number],rows,params(i),kind);
end
if kind=="parallel_coordinate"
    ax=singleAxes(fig,targetAxes);
    drawParallel(ax,study,trials,objective,dimensions,feasible,o,multi);
    title(ax,o.title,Interpreter="none");
    return
end
if isempty(params) || (kind=="contour" && numel(params)<2)
    ax=singleAxes(fig,targetAxes);
    title(ax,o.title,Interpreter="none");
    return
end
if kind=="slice"
    rows=1; columns=numel(params);
elseif numel(params)==2
    rows=1; columns=1;
else
    rows=numel(params); columns=rows;
end
if rows*columns>1
    if ~isempty(targetAxes)
        error("optuna:PlotAxes","This plot requires more than one axes.");
    end
    layout=tiledlayout(fig,rows,columns,TileSpacing="compact");
    title(layout,o.title,Interpreter="none");
else
    ax=singleAxes(fig,targetAxes);
    title(ax,o.title,Interpreter="none");
end
if kind=="rank", [ranks,colors,palette]=rankColors(objective); end
for row=1:rows
    for column=1:columns
        if rows*columns>1, ax=nexttile(layout); end
        wasHeld=ishold(ax); hold(ax,"on");
        x=dimensions{column};
        if kind=="slice"
            drawSlice(ax,x,objective,feasible,trials,o);
        else
            if numel(params)==2 && rows==1, y=dimensions{2}; else, y=dimensions{row}; end
            if kind=="contour"
                if x.Name~=y.Name
                    drawContour(ax,study,x,y,objective,o);
                    scatterPair(ax,x,y,feasible,trials,[]);
                end
            else
                scatterPair(ax,x,y,feasible,trials,colors);
                ax.UserData=struct(Ranks=ranks,TrialNumbers=[trials.Number]);
                if row==1 && column==columns, drawRankScale(ax,objective,palette); end
            end
            formatAxis(ax,y,"y");
        end
        formatAxis(ax,x,"x");
        if ~wasHeld, hold(ax,"off"); end
    end
end
end

function ax=singleAxes(fig,target)
ax=target;
if isempty(ax), ax=axes(fig); end
end

function d=parameterAxis(trialNumbers,rows,name,kind)
[present,locations]=ismember(trialNumbers,rows.TrialNumber);
rows=rows(locations(present),:);
params=num2cell(rows.ValueNumeric);
for i=find(~isfinite(rows.ValueNumeric)).'
    params{i}=jsondecode(rows.ValueText(i));
end
dist=optuna.internal.DistributionCodec.decode(rows.Kind(1),rows.Distribution(1));
isCat=string(dist.kind)=="categorical";
choices={}; numericCategories=false;
if isCat
    choices=dist.choices;
    if ~iscell(choices)
        choices=arrayfun(@(i)choices(i),1:numel(choices),UniformOutput=false);
    end
    numericCategories=all(cellfun(@(v)isnumeric(v) && isscalar(v),choices));
    isCat=~numericCategories || ismember(kind,["slice","parallel_coordinate"]);
end
d=struct(Name=name,Values=nan(size(trialNumbers)),Labels=strings(1,0), ...
    IsLog=logical(dist.log),IsCategorical=isCat,Present=present,NumericCategories=numericCategories);
if isCat
    text=string(cellfun(@categoryText,params,UniformOutput=false));
    if kind=="slice"
        d.Labels=string(cellfun(@sliceCategoryText,choices,UniformOutput=false));
        text=string(cellfun(@sliceCategoryText,params,UniformOutput=false));
    elseif kind=="parallel_coordinate"
        d.Labels=unique(text,"stable");
        if numericCategories
            numeric=cellfun(@double,params);
            [~,order]=sort(numeric);
            d.Labels=unique(text(order),"stable");
        end
    else
        d.Labels=unique(text);
    end
    [~,positions]=ismember(text,d.Labels);
    d.Values(present)=positions-1;
else
    d.Values(present)=cellfun(@double,params);
end
end

function text=categoryText(value)
if isempty(value)
    text="None";
elseif islogical(value)
    if value, text="True"; else, text="False"; end
else
    text=string(value);
end
end

function text=sliceCategoryText(value)
text=categoryText(value);
if isstring(value) || ischar(value)
    quote="'";
    if contains(text,quote) && ~contains(text,'"'), quote='"'; end
    text=replace(text,char(92),string([char(92),char(92)]));
    text=replace(text,quote,string(char(92))+quote);
    text=quote+text+quote;
end
end

function formatAxis(ax,d,orientation)
if orientation=="x"
    xlabel(ax,d.Name,Interpreter="none");
    if d.IsLog, ax.XScale="log"; end
    if d.IsCategorical
        xticks(ax,0:numel(d.Labels)-1);
        xticklabels(ax,d.Labels);
    end
else
    ylabel(ax,d.Name,Interpreter="none");
    if d.IsLog, ax.YScale="log"; end
    if d.IsCategorical
        yticks(ax,0:numel(d.Labels)-1);
        yticklabels(ax,d.Labels);
    end
end
ax.TickLabelInterpreter="none";
end

function drawSlice(ax,x,y,feasible,trials,o)
ylabel(ax,o.target_name,Interpreter="none");
groups={x.Present & feasible,x.Present & ~feasible};
names=["Feasible Trial","Infeasible Trial"];
for i=1:2
    selected=groups{i};
    indices=find(selected);
    if isempty(indices), continue; end
    if x.IsCategorical
        [~,order]=sort(x.Values(indices));
        indices=indices(order);
    end
    h=scatter(ax,x.Values(indices),y(indices),32,"filled",DisplayName=names(i));
    h.UserData=[trials(indices).Number];
end

end

function scatterPair(ax,x,y,feasible,trials,colors)
present=x.Present & y.Present;
for selected={present & feasible,present & ~feasible}
    indices=selected{1};
    if ~any(indices), continue; end
    if isequal(indices,present & ~feasible)
        marker=[.8 .8 .8];
    elseif isempty(colors)
        marker=[.13 .13 .13];
    else
        marker=colors(indices,:);
    end
    h=scatter(ax,x.Values(indices),y.Values(indices),28,marker,"filled");
    h.UserData=[trials(indices).Number];
end
end

function drawContour(ax,study,x,y,objective,o)
present=x.Present & y.Present;
if x.Name==y.Name || ~any(present) || ...
        numel(unique(x.Values(x.Present)))<2 || numel(unique(y.Values(y.Present)))<2
    return
end
n=100;
xGrid=contourAxis(x,n);
yGrid=contourAxis(y,n);
coords=[x.Values(present).',y.Values(present).'];
values=objective(present);
[~,~,group]=unique(coords,"rows");
for k=1:max(group)
    same=group==k;
    if ~isempty(o.target)
        values(same)=values(find(same,1,"last"));
    elseif study.Directions(1)=="minimize"
        values(same)=min(values(same));
    else
        values(same)=max(values(same));
    end
end
[~,xi]=min(abs(coords(:,1)-xGrid),[],2);
[~,yi]=min(abs(coords(:,2)-yGrid),[],2);
fixed=sub2ind([n,n],xi,yi);
[fixed,last]=unique(fixed,"last");
b=zeros(n*n,1);
b(fixed)=values(last);
path=spdiags([-ones(n,1),2*ones(n,1),-ones(n,1)],[-1,0,1],n,n);
path(1,1)=1; path(n,n)=1;
laplacian=kron(speye(n),path)+kron(path,speye(n));
laplacian(fixed,:)=0;
laplacian=laplacian+sparse(fixed,fixed,1,n*n,n*n);
z=reshape(laplacian\b,n,n).';
contourf(ax,xGrid,yGrid,z,15);
optunaColor=colorbar(ax);
optunaColor.Label.String=o.target_name;
optunaColor.Label.Interpreter="none";
end

function grid=contourAxis(dim,n)
values=dim.Values(dim.Present);
if dim.IsLog, values=log10(values); end
limits=[min(values),max(values)];
padding=0.05*diff(limits);
first=limits(1)-padding;
last=limits(2)+padding;
% Upstream builds NumPy linspace as start + arange * step. Reproducing
% this order also preserves first-minimum ties when snapping trial points.
grid=(0:n-1)*((last-first)/(n-1));
grid=grid+first;
grid(end)=last;
if dim.IsLog, grid=10.^grid; end
end

function [ranks,colors,palette]=rankColors(y)
[~,~,groups]=unique(y);
counts=accumarray(groups,1);
groupRanks=cumsum(counts)-(counts+1)/2;
ranks=groupRanks(groups);
if numel(y)==1, unit=.5; else, unit=ranks/(numel(y)-1); end
palette=[49 54 149;69 117 180;116 173 209;171 217 233;224 243 248; ...
    255 255 191;254 224 144;253 174 97;244 109 67;215 48 39;165 0 38];
palette=palette/255;
rgb=255*interp1(linspace(0,1,size(palette,1)),palette,unit);
lower=floor(rgb);
rounded=lower+(rgb-lower>.5 | (rgb-lower==.5 & mod(lower,2)==1));
colors=rounded/255;
end

function drawRankScale(ax,objective,palette)
ticks=0:.25:1;
sorted=sort(objective);
locations=1+ticks*(numel(sorted)-1);
lower=floor(locations); upper=ceil(locations);
a=reshape(sorted(lower),1,[]); b=reshape(sorted(upper),1,[]);
q=a+(b-a).*(locations-lower);
colormap(ax,interp1(linspace(0,1,size(palette,1)),palette,linspace(0,1,256)));
clim(ax,[0,1]);
scale=colorbar(ax);
scale.Ticks=ticks;
scale.TickLabels=["min.","25%","50%","75%","max."]+" ("+compose("%3g",q)+")";
end

function drawParallel(ax,study,trials,values,dims,feasible,o,multi)
if isempty(trials) || isempty(dims), return; end
nObjectives=size(values,2);
names=o.target_name;
if multi
    names=study.metric_names();
    if isempty(names), names="Objective "+(0:nObjectives-1); end
end
raw=values;
for i=1:numel(dims)
    d=dims{i};
    column=d.Values(:);
    if d.IsLog, column=log10(column); end
    minVal=min(column,[],"omitnan");
    maxVal=max(column,[],"omitnan");
    if d.IsCategorical
        column(d.Present)=column(d.Present)+any(~d.Present);
        column(~d.Present)=0;
    elseif maxVal==minVal
        column(~d.Present)=minVal-1;
    else
        column(~d.Present)=minVal-(maxVal-minVal)*.12/.88;
    end
    raw(:,end+1)=column;
    label=d.Name;
    if strlength(label)>=20, label=extractBefore(label,18)+"..."; end
    names(end+1)=label;
end
minimum=min(raw,[],1);
span=max(raw,[],1)-minimum;
unit=(raw-minimum)./span;
unit(:,span==0)=.5;
if multi
    score=paretoRanks(values.*(1-2*(study.Directions=="maximize")));
else
    score=values(:,1);
end
hasConstraints=arrayfun(@(t)~isempty(t.Constraints),trials);
numericCategories=cellfun(@(d)d.NumericCategories,dims);
if any(numericCategories)
    [~,permutation]=sortrows(raw,nObjectives+find(numericCategories));
    raw=raw(permutation,:); unit=unit(permutation,:);
    score=score(permutation); trials=trials(permutation);
    feasible=feasible(permutation); hasConstraints=hasConstraints(permutation);
end
if multi
    [~,order]=sort(score,"descend");
else
    order=1:numel(trials);
end
if any(hasConstraints), feasible=feasible & hasConstraints; end
colorRange=[min(score),max(score)];
if multi, colorRange=[-.5,max(score)+.5]; end
if diff(colorRange)==0, colorRange=colorRange+[-.5,.5]; end
colorValue=(score-colorRange(1))/diff(colorRange);
reverse=multi || ~isempty(o.target) || study.Directions(1)=="minimize";
if reverse
    colorValue=1-colorValue;
end
palette=[247 251 255;222 235 247;198 219 239;158 202 225;107 174 214; ...
    66 146 198;33 113 181;8 81 156;8 48 107]/255;
rgb=interp1(linspace(0,1,size(palette,1)),palette,colorValue);
wasHeld=ishold(ax); hold(ax,"on");
for i=1:size(raw,2)
    line(ax,[i-1,i-1],[0,1],Color=[.65 .65 .65],HandleVisibility="off");
end
styles=[":","-"];
for i=reshape(order,1,[])
    line(ax,0:size(raw,2)-1,unit(i,:),Color=rgb(i,:), ...
        LineStyle=styles(1+feasible(i)),UserData=trials(i).Number,HandleVisibility="off");
end
if any(hasConstraints)
    line(ax,NaN,NaN,Color=[.18 .23 .32],LineStyle="-",DisplayName="Feasible");
    line(ax,NaN,NaN,Color=[.18 .23 .32],LineStyle=":",DisplayName="Infeasible");
    legend(ax,"show",Interpreter="none");
end
colormap(ax,interp1(linspace(0,1,size(palette,1)),palette, ...
    linspace(double(reverse),double(~reverse),256)));
clim(ax,colorRange);
scale=colorbar(ax);
scale.Label.String=o.target_name;
scale.Label.Interpreter="none";
if multi
    scale.Label.String="Pareto Rank";
    scale.Ticks=0:max(score);
end
xlim(ax,[-.2,size(raw,2)-.8]);
xticks(ax,0:numel(names)-1); xticklabels(ax,names);
ax.TickLabelInterpreter="none";
ax.YTick=[];
ylim(ax,[-.08,1.08]);
ax.UserData=struct(Coordinates=raw,ColorValues=score,TrialNumbers=[trials.Number]);
if ~wasHeld, hold(ax,"off"); end
end

function ranks=paretoRanks(values)
ranks=zeros(size(values,1),1);
remaining=true(size(ranks));
rank=0;
while any(remaining)
    front=remaining;
    for i=find(remaining).'
        front(i)=~any(remaining & all(values<=values(i,:),2) & any(values<values(i,:),2));
    end
    ranks(front)=rank;
    remaining(front)=false;
    rank=rank+1;
end
end
