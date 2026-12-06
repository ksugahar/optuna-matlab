function run_visualization_checks(directory)
%RUN_VISUALIZATION_CHECKS Compare native graphics coordinates with live Optuna.
addpath(fullfile(pwd,"matlab"));
reference=jsondecode(fileread(fullfile(directory,"visualization-upstream.json")));
previous=get(groot,"DefaultFigureVisible");
restore=onCleanup(@() set(groot,"DefaultFigureVisible",previous));
set(groot,"DefaultFigureVisible","off");
figures=visualization_fixture(reference.rows);
names=string(fieldnames(figures));
closeFigures=onCleanup(@() close(figureHandles(figures)));
assert(numel(names)==12);
results=struct("plot",{},"quantity",{},"count",{},"max_relative_error",{});
failures=strings(0,1);
for i=1:numel(names)
    name=names(i);
    try
        fig=figures.(name);
        assert(isa(fig,"matlab.ui.Figure"));
        ax=findobj(fig,Type="axes");
        assert(isscalar(ax),"%s did not create a single panel.",name);
        expected=reference.cases.(name);
        if isfield(expected,"xlabel")
            checkText("title",ax.Title.String,expected.title);
            checkText("x label",ax.XLabel.String,expected.xlabel);
            checkText("y label",ax.YLabel.String,expected.ylabel);
        end
        switch name
            case {"edf","hypervolume_history","intermediate_values","optimization_history","slice"}
                for k=1:numel(expected.traces)
                    trace=expected.traces(k);
                    actual=getTrace(ax,trace.name);
                    x=actual.XData;
                    if iscell(trace.x)
                        x=ax.XTickLabel(x+1);
                        checkText("x categories",x,trace.x);
                    else
                        check("x",x,trace.x);
                    end
                    check("y",actual.YData,trace.y);
                end
            case "param_importances"
                trace=expected.traces;
                actual=getTrace(ax,trace.name);
                check("importance",actual.YData,trace.x);
                checkText("parameters",ax.YTickLabel,trace.y);
            case "pareto_front"
                actual=flipud(findobj(ax,Type="scatter"));
                assert(numel(actual)==numel(expected.traces));
                for k=1:numel(actual)
                    trace=expected.traces(k);
                    check("x",actual(k).XData,trace.x);
                    check("y",actual(k).YData,trace.y);
                    check("trial ordering",actual(k).UserData,trace.trials);
                end
            case "terminator_improvement"
                segments=flipud(findall(ax,DisplayName="Terminator Improvement"));
                assert(numel(segments)==2);
                for k=1:numel(segments)
                    check("trial",segments(k).XData,expected.traces(k).x);
                    check("improvement",segments(k).YData,expected.traces(k).y);
                end
                actual=getTrace(ax,"Error");
                check("error trial",actual.XData,expected.traces(end).x);
                check("error",actual.YData,expected.traces(end).y);
            case "timeline"
                lines=findall(ax,Type="line");
                assert(numel(lines)==numel(expected.bars));
                for k=1:numel(expected.bars)
                    bar=expected.bars(k);
                    actual=lines(arrayfun(@(h)h.YData(1)==bar.trial,lines));
                    checkText("state",actual.DisplayName,bar.label);
                    check("start and end",posixtime(actual.XData), ...
                        posixtime(datetime([string(bar.start),string(bar.end_time)], ...
                        InputFormat="yyyy-MM-dd'T'HH:mm:ss",TimeZone="local")));
                end
            case "contour"
                checkText("title",ax.Title.String,expected.title);
                checkText("x label",ax.XLabel.String,"group");
                checkText("y label",ax.YLabel.String,"x");
                contour=findobj(ax,Type="contour");
                check("x grid",contour.XData,expected.x);
                check("y grid",contour.YData,expected.y);
                check("surface",contour.ZData,expected.z);
            case "rank"
                checkText("title",ax.Title.String,expected.title);
                checkText("x label",ax.XLabel.String,"group");
                checkText("y label",ax.YLabel.String,"x");
                check("ranks",ax.UserData.Ranks,expected.ranks);
                points=findobj(ax,Type="scatter");
                [~,order]=sort([points.UserData]);
                colors=cell(numel(points),1); x=cell(numel(points),1); y=x;
                for k=1:numel(points)
                    h=points(k);
                    colors{k}=repmat(h.CData,1+(size(h.CData,1)==1)*(numel(h.XData)-1),1);
                    x{k}=h.XData(:); y{k}=h.YData(:);
                end
                rgb=vertcat(colors{:}); xs=vertcat(x{:}); ys=vertcat(y{:});
                check("colors",rgb(order,:),expected.colors);
                check("y",ys(order),expected.y);
                checkText("x categories",ax.XTickLabel(xs(order)+1),expected.x);
            case "parallel_coordinate"
                checkText("title",ax.Title.String,expected.title);
                checkText("dimension labels",ax.XTickLabel,expected.labels);
                check("raw coordinates",ax.UserData.Coordinates,expected.values);
                check("color ranks",ax.UserData.ColorValues,expected.scores);
        end
    catch problem
        failures(end+1,1)=name+newline+string(getReport(problem,"extended"));
    end
end
receipt=struct(source_sha=string(getenv("GITHUB_SHA")),plots=numel(names), ...
    relative_tolerance=1e-12,checks=results);
receipt.failures=failures;
writelines(string(jsonencode(receipt,PrettyPrint=true)),fullfile(directory,"visualization-validation.json"));
if ~isfolder(fullfile(directory,"visualization-png")), mkdir(fullfile(directory,"visualization-png")); end
for i=1:numel(names)
    try
        exportgraphics(figures.(names(i)),fullfile(directory,"visualization-png",names(i)+".png"));
    catch problem
        warning("optuna:VisualizationPng","%s: %s",names(i),problem.message);
    end
end

assert(isempty(failures),"%s",strjoin(failures,newline));

    function check(quantity,actual,expected)
        assert(numel(actual)==numel(expected),"%s %s coordinate count differs.",name,quantity);
        actual=double(actual(:)); expected=double(expected(:));
        atZero=(expected==0);
        errors=abs(actual-expected);
        errors(~atZero)=errors(~atZero)./abs(expected(~atZero));
        errors(atZero & actual~=0)=Inf;
        worst=max([0;errors]);
        assert(worst<=1e-12,"%s %s relative error %.17g exceeds 1e-12.",name,quantity,worst);
        results(end+1)=struct(plot=name,quantity=quantity,count=numel(actual),max_relative_error=worst);
    end

    function checkText(quantity,actual,expected)
        actual=string(actual);
        expected=string(expected);
        assert(isequal(actual(:),expected(:)),"%s %s differs.",name,quantity);
        results(end+1)=struct(plot=name,quantity=quantity,count=numel(actual),max_relative_error=0);
    end
end

function actual=getTrace(ax,label)
actual=findall(ax,"-property","DisplayName","DisplayName",label);
assert(isscalar(actual),"Expected exactly one trace named %s.",label);
end

function handles=figureHandles(figures)
items=struct2cell(figures);
handles=[items{:}];
end
