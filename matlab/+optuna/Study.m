classdef Study < handle
    %STUDY Table-backed implementation of the verified the pinned Optuna release surface.

    properties (SetAccess=private)
        Name (1,1) string
        Directions string
        StoragePath (1,1) string = ""
        Sampler
        Pruner
        AutoSave (1,1) logical = true
        SaveEvery (1,1) double {mustBeInteger,mustBePositive} = 10
        UserAttrTable table
        SystemAttrTable table
        ConstraintTable table
        ConstraintCountTable table
        SamplerStateTable table
        QueueParamTable table
        ProgressFcn = []
        UserAttrs struct = struct()
        SystemAttrs struct = struct()
        MetricNames string = strings(1,0)
    end

    properties (Dependent, SetAccess=private)
        % Public compatibility views.  The optimizer's hot path uses the
        % column stores below and materializes these tables only on demand.
        TrialTable
        ParamTable
        ObjectiveTable
        IntermediateTable
    end

    properties (Access=private)
        AttributeSource struct = struct("User",struct(),"System",struct())
        StorageFingerprint (1,1) string = ""
        RecoveryFingerprint (1,1) string = ""
        DatabaseBaseline struct = struct("Identity","","Name","","JSON","")
        StorageRevisionKnown (1,1) logical = false
        PendingRelativeProposals = []
        FinishedSinceSave (1,1) double = 0
        NextTrialNumber (1,1) double = 0
        StopRequested (1,1) logical = false
        InOptimize (1,1) logical = false
        TrialNumberData double = zeros(0,1)
        TrialStateData string = strings(0,1)
        % COMPLETE, PRUNED, RUNNING, WAITING; maintained at transitions.
        TrialStateCounts (1,4) double = zeros(1,4)
        TrialValueData double = zeros(0,1)
        TrialStartTimeData double = zeros(0,1)
        TrialEndTimeData double = zeros(0,1)
        TrialDurationData double = zeros(0,1)
        TrialParamsData cell = cell(0,1)
        TrialIntermediateData cell = cell(0,1)
        TrialErrorData string = strings(0,1)
        ParamTrialNumberData double = zeros(0,1)
        ParamNameData string = strings(0,1)
        ParamKindData string = strings(0,1)
        ParamValueNumericData double = zeros(0,1)
        ParamValueTextData string = strings(0,1)
        ParamDistributionData string = strings(0,1)
        ObjectiveTrialNumberData double = zeros(0,1)
        ObjectiveIndexData double = zeros(0,1)
        ObjectiveValueData double = zeros(0,1)
        IntermediateTrialNumberData double = zeros(0,1)
        IntermediateStepData double = zeros(0,1)
        IntermediateValueData double = zeros(0,1)
        IntermediateTimestampData double = zeros(0,1)
        TrialTableCache = table()
        ParamTableCache = table()
        ObjectiveTableCache = table()
        IntermediateTableCache = table()
        TrialTableDirty (1,1) logical = true
        ParamTableDirty (1,1) logical = true
        ObjectiveTableDirty (1,1) logical = true
        IntermediateTableDirty (1,1) logical = true
        ParamIndex
        ParamNameRows
        ParamNameIndexedRows (1,1) double = 0
        ParamSingleName (1,1) string = ""
        ParamHasMultipleNames (1,1) logical = false
        ObjectiveIndex
        IntermediateIndex
        UserAttrIndex
        SystemAttrIndex
        ConstraintIndex
        SamplerHasBeforeTrial (1,1) logical = false
        SamplerHasAfterTrial (1,1) logical = false
    end

    properties (Constant, Access=private)
        StorageSchema = "optuna.study"
        StorageVersion = 7
        StorageFields = ["Schema","Version","Name","Directions", ...
            "NextTrialNumber","TrialTable","ParamTable", ...
            "IntermediateTable","TrialIntermediateSnapshots", ...
            "UserAttrTable","SystemAttrTable","ConstraintTable", ...
            "ConstraintCountTable","UserAttrs","SystemAttrs", ...
            "MetricNames","ObjectiveTable","SamplerStateTable", ...
            "QueueParamTable"]
        StorageColumns = struct( ...
            "TrialTable", ["TrialNumber","State","Value","StartTime", ...
                "EndTime","Duration_s","Params","ErrorMessage"], ...
            "ParamTable", ["TrialNumber","Name","Kind","ValueNumeric", ...
                "ValueText","Distribution"], ...
            "IntermediateTable", ["TrialNumber","Step","Value","Timestamp"], ...
            "TrialIntermediateSnapshots", ...
                ["TrialNumber","Step","Value","Timestamp"], ...
            "UserAttrTable", ["TrialNumber","Name","ValueJSON"], ...
            "SystemAttrTable", ["TrialNumber","Name","ValueJSON"], ...
            "ConstraintTable", ["TrialNumber","ConstraintIndex","Name","Value"], ...
            "ConstraintCountTable", ["TrialNumber","Count"], ...
            "ObjectiveTable", ["TrialNumber","ObjectiveIndex","Value"], ...
            "SamplerStateTable", ["Sampler","Schema","Revision", ...
                "TrialNumber","Generation","State","Timestamp"], ...
            "QueueParamTable", ["TrialNumber","Name","Value"])
    end

    methods
        function obj = Study(options)
            arguments
                options.Name (1,1) string = ""
                options.StoragePath (1,1) string = ""
                options.LoadExisting (1,1) logical = true
                options.Directions = "minimize"
                options.Sampler = []
                options.Pruner = []
                options.AutoSave (1,1) logical = true
                options.SaveEvery (1,1) double {mustBeInteger,mustBePositive} = 10
                options.ProgressFcn = []
            end
            obj.Name = options.Name;
            if strlength(obj.Name) == 0
                obj.Name = obj.generateStudyName();
            end
            obj.Directions = ...
                optuna.StudyDirection.toStorage(options.Directions);
            if isempty(obj.Directions) || any(~ismember(obj.Directions, ["minimize", "maximize"]))
                error("optuna:Direction", ...
                    "Directions must contain only 'minimize' or 'maximize'.");
            end
            obj.StoragePath = options.StoragePath;
            optuna.Study.requireHdf5Path(obj.StoragePath);
            if strlength(obj.StoragePath) > 0
                obj.StoragePath = optuna.Study.canonicalStoragePath(obj.StoragePath);
            end
            obj.AutoSave = options.AutoSave;
            obj.SaveEvery = options.SaveEvery;
            if ~isempty(options.ProgressFcn) && ~isa(options.ProgressFcn, "function_handle")
                error("optuna:ProgressFcn", ...
                    "ProgressFcn must be a function handle.");
            end
            obj.ProgressFcn = options.ProgressFcn;
            obj.Sampler = options.Sampler;
            obj.Pruner = options.Pruner;
            if isempty(obj.Sampler)
                % the pinned Optuna release selects TPESampler for both single- and
                % multi-objective studies. TPESampler resolves its automatic
                % multivariate mode from the number of objectives.
                obj.Sampler = optuna.TPESampler(NStartupTrials=10);
            end
            if isempty(obj.Pruner)
                obj.Pruner = optuna.MedianPruner();
            end
            obj.SamplerHasBeforeTrial=ismethod(obj.Sampler,"beforeTrial");
            obj.SamplerHasAfterTrial=ismethod(obj.Sampler,"afterTrial");
            obj.ParamIndex=optuna.internal.TrialRowIndex();
            obj.ParamNameRows=containers.Map('KeyType','char','ValueType','any');
            obj.ObjectiveIndex=optuna.internal.TrialRowIndex();
            obj.IntermediateIndex=optuna.internal.TrialRowIndex();
            obj.UserAttrIndex=optuna.internal.TrialRowIndex();
            obj.SystemAttrIndex=optuna.internal.TrialRowIndex();
            obj.ConstraintIndex=optuna.internal.TrialRowIndex();
            obj.initializeTables();
            if options.LoadExisting && strlength(obj.StoragePath) > 0 && ...
                    (isfile(obj.StoragePath) || isfile(obj.backupStoragePath()))
                obj.loadState();
            elseif strlength(obj.StoragePath) > 0
                % Upstream create_study registers even an empty study in
                % its storage immediately.
                obj.persist();
            end
        end

        function trial = ask(obj, fixedDistributions)
            if nargin < 2
                fixedDistributions = struct();
            end
            if ~isstruct(fixedDistributions) || ~isscalar(fixedDistributions)
                error("optuna:FixedDistributions", ...
                    "fixedDistributions must be a scalar struct of distributions.");
            end
            waiting=[];
            if obj.TrialStateCounts(4)>0
                waiting=find(obj.TrialStateData=="WAITING",1);
            end
            if isempty(waiting)
                trial = optuna.Trial(obj, obj.NextTrialNumber);
                obj.NextTrialNumber = obj.NextTrialNumber + 1;
                obj.appendTrialRecord(trial.Number,"RUNNING",NaN, ...
                    trial.startTimeSerial(),NaN,NaN, ...
                    trial.Params,trial.IntermediateValues,"");
            else
                number=obj.TrialNumberData(waiting);
                trial=optuna.Trial(obj,number);
                claimedAt=trial.startTimeSerial();
                rows=obj.QueueParamTable.TrialNumber==number;
                queuedParams=obj.QueueParamTable(rows,:);
                snapshot=obj.freezeTrial(number);
                if ~isfield(snapshot.SystemAttrs,"fixed_params")
                    % Older MATLAB checkpoints stored only the queue rows.
                    obj.recordFixedParameters(number,queuedParams.Name,queuedParams.Value);
                    snapshot=obj.freezeTrial(number);
                end
                trial.restoreSnapshot(snapshot);
                trial.markRunning(claimedAt);
                trial.setFixedParameters(queuedParams.Name,queuedParams.Value);
                obj.TrialStateData(waiting)="RUNNING";
                obj.TrialStateCounts(3)=obj.TrialStateCounts(3)+1;
                obj.TrialStateCounts(4)=obj.TrialStateCounts(4)-1;
                obj.TrialStartTimeData(waiting)=trial.startTimeSerial();
                obj.TrialEndTimeData(waiting)=NaN;
                obj.TrialDurationData(waiting)=NaN;
                obj.TrialErrorData(waiting)="";
                obj.TrialTableDirty=true;
            end
            try
                if obj.SamplerHasBeforeTrial
                    obj.Sampler.beforeTrial(obj, trial);
                end
                if ~isempty(fieldnames(fixedDistributions))
                    obj.suggestFixedDistributions(trial, fixedDistributions);
                end
                if ~isempty(waiting) || ~isempty(fieldnames(fixedDistributions))
                    obj.updateTrialSnapshot(trial);
                end
                if ~isempty(obj.ProgressFcn)
                    obj.reportProgress("TRIAL_STARTED", trial);
                end
            catch cause
                if obj.TrialStateData(obj.trialRow(trial.Number))=="RUNNING"
                    obj.finishTrial(trial,"FAIL",NaN,string(cause.message),false);
                end
                rethrow(cause)
            end
        end

        function frozen = tell(obj, trial, value, options)
            arguments
                obj
                trial
                value double = double.empty(1,0)
                options.State = string.empty
                options.SkipIfFinished (1,1) logical = false
            end
            trial=obj.resolveTrial(trial);
            if obj.skipFinishedTrial(trial, options.SkipIfFinished)
                if nargout>0
                    frozen=obj.freezeTrial(trial.Number);
                end
                return
            end
            if isempty(options.State)
                state="";
            else
                state=optuna.TrialState.toStorage(options.State);
            end
            if ~ismember(state, ["", "COMPLETE", "PRUNED", "FAIL"])
                error("optuna:TrialState", ...
                    "tell state must be COMPLETE, PRUNED, FAIL, or empty.");
            end
            value = reshape(double(value), 1, []);
            if state == ""
                if isempty(value) || any(isnan(value))
                    warning("optuna:InvalidObjectiveValue", ...
                        "The objective value is missing or NaN; the trial is marked FAIL.");
                    state = "FAIL";
                else
                    state = "COMPLETE";
                end
            end
            if state == "COMPLETE"
                if numel(value) ~= numel(obj.Directions) || any(isnan(value))
                    error("optuna:Value", ...
                        "A COMPLETE trial requires one non-NaN value per direction.");
                end
            elseif ~isempty(value)
                error("optuna:Value", ...
                    "Values cannot be specified for a PRUNED or FAIL trial.");
            elseif state == "PRUNED" && ~isempty(trial.IntermediateValues)
                ordered = sortrows(trial.IntermediateValues, "Step");
                value = ordered.Value(end);
            else
                value = NaN;
            end
            obj.finishTrial(trial, state, value, "");
            if nargout>0
                frozen=obj.freezeTrial(trial.Number);
            end
        end

        function fail(obj, trial, message, options)
            arguments
                obj
                trial (1,1) optuna.Trial
                message (1,1) string
                options.SkipIfFinished (1,1) logical = false
            end
            if obj.skipFinishedTrial(trial, options.SkipIfFinished)
                return
            end
            obj.finishTrial(trial, "FAIL", NaN, message);
        end

        function enqueueTrial(obj,params,options)
            arguments
                obj
                params (1,1)
                options.UserAttrs (1,1) struct = struct()
                options.SkipIfExists (1,1) logical = false
            end
            if isstruct(params)
                names=string(fieldnames(params));
                fixedValues=struct2cell(params);
            elseif isa(params,"dictionary")
                if isConfigured(params)
                    rawNames=keys(params);
                    if ~isstring(rawNames)
                        error("optuna:FixedParameter","Dictionary keys must be strings.");
                    end
                    names=rawNames(:);
                    fixedValues=values(params,"cell");
                    fixedValues=fixedValues(:);
                else
                    names=strings(0,1);
                    fixedValues=cell(0,1);
                end
            else
                error("optuna:FixedParameter", ...
                    "Enqueued parameters must be a scalar struct or dictionary.");
            end
            if options.SkipIfExists && obj.containsParameterSet(names,fixedValues)
                return
            end
            number=obj.NextTrialNumber;
            obj.NextTrialNumber=number+1;
            notATime=NaN;
            obj.appendTrialRecord(number,"WAITING",NaN,notATime, ...
                notATime,NaN,struct(),table(),"");
            for index=1:numel(names)
                obj.QueueParamTable(end+1,:)={number,names(index),fixedValues(index)};
            end
            obj.recordFixedParameters(number,names,fixedValues);
            attrNames=string(fieldnames(options.UserAttrs));
            for index=1:numel(attrNames)
                obj.UserAttrTable(end+1,:)={number,attrNames(index), ...
                    string(jsonencode(options.UserAttrs.(attrNames(index))))};
            end
        end

        function enqueue_trial(obj,params,options)
            arguments
                obj
                params (1,1)
                options.UserAttrs (1,1) struct = struct()
                options.SkipIfExists (1,1) logical = false
            end
            obj.enqueueTrial(params,UserAttrs=options.UserAttrs, ...
                SkipIfExists=options.SkipIfExists);
        end

        function results = optimize(obj, objective, nTrials, options)
            arguments
                obj
                objective (1,1) function_handle
                nTrials (1,1) double {mustBeInteger, mustBeNonnegative}
                options.Timeout (1,1) double = Inf
                options.Callbacks = {}
                options.Catch string = strings(1,0)
            end
            if ~(isinf(options.Timeout) || ...
                    (isfinite(options.Timeout) && options.Timeout>=0))
                error("optuna:Timeout", ...
                    "Timeout must be nonnegative or Inf.");
            end
            if obj.InOptimize
                error("optuna:NestedOptimize", ...
                    "Nested Study.optimize calls are not supported.");
            end
            callbacks=obj.normalizeCallbacks(options.Callbacks);
            obj.InOptimize=true;
            obj.StopRequested=false;
            cleanup=onCleanup(@()obj.finishOptimize());
            started=tic;
            for k = 1:nTrials
                if obj.StopRequested || toc(started)>=options.Timeout
                    break
                end
                trial = obj.ask();
                try
                    value = objective(trial);
                    if trial.State == "RUNNING"
                        obj.tell(trial, value);
                    end
                catch exception
                    if exception.identifier == "optuna:TrialPruned"
                        if trial.State == "RUNNING"
                            obj.tell(trial, State="PRUNED");
                        end
                    else
                        if trial.State == "RUNNING"
                            obj.fail(trial, exception.message);
                        end
                        caught=any(options.Catch==string(exception.identifier)) || ...
                            any(options.Catch=="*");
                        if ~caught
                            rethrow(exception);
                        end
                    end
                end
                if ~isempty(callbacks)
                    frozen=obj.freezeTrial(trial.Number);
                    for callback=callbacks
                        callback{1}(obj,frozen);
                    end
                end
            end
            results = obj.TrialTable;
            clear cleanup
        end

        function stop(obj)
            if ~obj.InOptimize
                error("optuna:StopOutsideOptimize", ...
                    "Study.stop() may only be called from an objective or callback.");
            end
            obj.StopRequested=true;
        end

        function results = optimizeSimulink(obj, runner, nTrials)
            arguments
                obj
                runner (1,1) optuna.SimulinkRunner
                nTrials (1,1) double {mustBeInteger, mustBeNonnegative}
            end
            results = runner.optimize(obj, nTrials);
        end

        function value = sampleFloat(obj, trial, name, low, high, options)
            value = obj.Sampler.sampleFloat(obj, trial, name, low, high, options);
        end

        function value = sampleInteger(obj, trial, name, low, high)
            value = obj.Sampler.sampleInteger(obj, trial, name, low, high);
        end

        function value = sampleCategorical(obj, trial, name, choices)
            value = obj.Sampler.sampleCategorical(obj, trial, name, choices);
        end

        function values = sampleJoint(obj, trial, names, lows, highs, options)
            arguments
                obj
                trial (1,1) optuna.Trial
                names (1,:) string
                lows (1,:) double
                highs (1,:) double
                options.Log (1,:) logical = false(1, numel(names))
            end
            if numel(names) ~= numel(lows) || numel(names) ~= numel(highs)
                error("optuna:JointShape", ...
                    "Joint names and bounds must have the same length.");
            end
            if numel(options.Log) ~= numel(names)
                error("optuna:JointShape", ...
                    "Joint Log flags must have the same length as names.");
            end
            if ismethod(obj.Sampler, "sampleJoint")
                values = obj.Sampler.sampleJoint(obj, trial, names, lows, ...
                    highs, options);
            else
                values = zeros(1, numel(names));
                for index = 1:numel(names)
                    values(index) = obj.sampleFloat(trial, names(index), ...
                        lows(index), highs(index), struct( ...
                        "Log", options.Log(index), "Step", NaN));
                end
            end
            values = reshape(double(values), 1, []);
            if numel(values) ~= numel(names) || any(~isfinite(values))
                error("optuna:JointValue", ...
                    "Joint sampler returned invalid values.");
            end
        end

        function setUserAttr(obj, name, value)
            arguments
                obj
                name (1,1) string
                value
            end
            [key,obj.AttributeSource.User]=obj.claimStudyAttribute( ...
                obj.UserAttrs,obj.AttributeSource.User,name,value);
            obj.UserAttrs.(key)=value;
        end

        function set_user_attr(obj, name, value)
            obj.setUserAttr(name, value);
        end

        function value = user_attrs(obj,name)
            value = obj.UserAttrs;
            if nargin>1
                registry=obj.studyAttributeNames(value,obj.AttributeSource.User);
                value=optuna.Trial.namedAttribute(value,registry,name);
            end
        end

        function setInternalAttribute(obj,name,value)
            arguments
                obj
                name (1,1) string
                value
            end
            [key,obj.AttributeSource.System]=obj.claimStudyAttribute( ...
                obj.SystemAttrs,obj.AttributeSource.System,name,value);
            obj.SystemAttrs.(key)=value;
        end

        function value = internalAttributes(obj,name)
            value=obj.SystemAttrs;
            if nargin>1
                registry=obj.studyAttributeNames(value,obj.AttributeSource.System);
                value=optuna.Trial.namedAttribute(value,registry,name);
            end
        end

        function setMetricNames(obj,names)
            names=reshape(string(names),1,[]);
            if numel(names)~=numel(obj.Directions) || ...
                    any(strlength(names)==0) || numel(unique(names))~=numel(names)
                error("optuna:MetricNames", ...
                    "Metric names must be unique, nonempty, and match Directions.");
            end
            obj.MetricNames=names;
        end

        function set_metric_names(obj,names)
            obj.setMetricNames(names);
        end

        function value = metric_names(obj)
            value=obj.MetricNames;
        end

        function result = bestTrial(obj)
            if numel(obj.Directions) ~= 1
                error("optuna:MultiObjectiveBest", ...
                    "Use paretoFront() for a multi-objective study.");
            end
            complete = obj.TrialTable.State == "COMPLETE" & ...
                ~isnan(obj.TrialTable.Value);
            if ~any(complete)
                result = obj.TrialTable([],:);
                return;
            end
            rows = find(complete);
            [feasible, constrained] = obj.feasibleTrials( ...
                obj.TrialTable.TrialNumber(rows));
            rows = rows(feasible);
            if constrained && isempty(rows)
                error("optuna:NoFeasibleTrial", ...
                    "The study has completed trials, but none has a " + ...
                    "complete set of constraints satisfying c <= 0.");
            end
            values = obj.TrialTable.Value(rows);
            if obj.Directions(1) == "minimize"
                [~, index] = min(values);
            else
                [~, index] = max(values);
            end
            result = obj.TrialTable(rows(index),:);
        end

        function value = bestValue(obj)
            %BESTVALUE Return the remembered single-objective best value.
            best = obj.bestTrial();
            if isempty(best)
                value = NaN;
            else
                value = best.Value(1);
            end
        end

        function params = bestParams(obj)
            %BESTPARAMS Return the parameters associated with the best trial.
            best = obj.bestTrial();
            if isempty(best)
                params = struct();
            else
                params = best.Params{1};
                if isempty(params)
                    params = struct();
                end
            end
        end

        function result = bestSolution(obj)
            %BESTSOLUTION Return a reloadable best-solution snapshot.
            best = obj.bestTrial();
            if isempty(best)
                result = struct( ...
                    "available", false, ...
                    "trial_number", NaN, ...
                    "value", NaN, ...
                    "params", struct(), ...
                    "state", "NONE", ...
                    "end_time", NaT);
                return;
            end
            result = struct( ...
                "available", true, ...
                "trial_number", best.TrialNumber(1), ...
                "value", best.Value(1), ...
                "params", best.Params{1}, ...
                "state", best.State(1), ...
                "end_time", best.EndTime(1));
        end

        function result = paretoFront(obj)
            complete = obj.TrialTable.State == "COMPLETE";
            trialNumbers = obj.TrialTable.TrialNumber(complete);
            if isempty(trialNumbers)
                result = obj.emptyParetoFront();
                return;
            end
            feasible = obj.feasibleTrials(trialNumbers);
            trialNumbers = trialNumbers(feasible);
            if isempty(trialNumbers)
                result = obj.emptyParetoFront();
                return;
            end
            values = NaN(numel(trialNumbers), numel(obj.Directions));
            for k = 1:numel(trialNumbers)
                rows = obj.ObjectiveTable.TrialNumber == trialNumbers(k);
                objectiveRows = obj.ObjectiveTable(rows,:);
                for j = 1:height(objectiveRows)
                    values(k, objectiveRows.ObjectiveIndex(j)) = objectiveRows.Value(j);
                end
            end
            valid = all(~isnan(values),2);
            trialNumbers = trialNumbers(valid); values = values(valid,:);
            if isempty(trialNumbers)
                result = obj.emptyParetoFront();
                return;
            end
            dominated = false(size(trialNumbers));
            signs = ones(1,numel(obj.Directions));
            signs(obj.Directions == "maximize") = -1;
            normalized = values .* signs;
            for i = 1:size(normalized,1)
                dominated(i) = any(all(normalized <= normalized(i,:),2) & ...
                    any(normalized < normalized(i,:),2));
            end
            keep = ~dominated;
            params = cell(sum(keep),1);
            keptNumbers = trialNumbers(keep);
            for k = 1:numel(keptNumbers)
                row = obj.TrialTable.TrialNumber == keptNumbers(k);
                params{k} = obj.TrialTable.Params{find(row,1)};
            end
            result = table(keptNumbers, num2cell(values(keep,:),2), params, ...
                'VariableNames',{'TrialNumber','Values','Params'});
        end

        function result = trials(obj, states)
            if nargin < 2 || isempty(states)
                result = obj.TrialTable;
            else
                result = obj.TrialTable(ismember(obj.TrialTable.State, string(states)),:);
            end
        end

        function result = best_trial(obj)
            best = obj.bestTrial();
            if isempty(best)
                error("optuna:NoCompletedTrials", ...
                    "No trials are completed yet.");
            end
            result = obj.freezeTrial(best.TrialNumber(1));
        end

        function value = best_value(obj)
            value = obj.bestValue();
        end

        function params = best_params(obj)
            params = obj.bestParams();
        end

        function result = best_solution(obj)
            result = obj.bestSolution();
        end

        function result = best_trials(obj)
            front=obj.paretoFront();
            result=obj.freezeTrials(front.TrialNumber);
        end

        function result = trials_dataframe(obj,options)
            %TRIALS_DATAFRAME Export upstream-shaped trial columns as a table.
            %   MATLAB tables have no pandas MultiIndex. When multi_index is
            %   true, the exact two-level upstream column labels are retained
            %   in result.Properties.UserData.column_levels while the table
            %   variables keep the flattened Optuna names for direct access.
            arguments
                obj
                options.attrs (1,:) string = ["number","value", ...
                    "datetime_start","datetime_complete","duration", ...
                    "params","user_attrs","system_attrs","state"]
                options.multi_index (1,1) logical = false
            end
            result=obj.buildTrialsDataframe( ...
                options.attrs,options.multi_index);
        end

        function value = direction(obj)
            if numel(obj.Directions)~=1
                error("optuna:MultiObjectiveDirection", ...
                    "Use Directions for a multi-objective study.");
            end
            value=optuna.StudyDirection.from(obj.Directions(1));
        end

        function result = get_trials(obj, states)
            if nargin < 2
                rows = obj.TrialTable;
            else
                rows = obj.trials(states);
            end
            result=obj.freezeTrials(rows.TrialNumber);
        end

        function values = intermediateValuesAtStep(obj, step)
            rows = obj.IntermediateStepData == step;
            completedNumbers = obj.TrialNumberData( ...
                obj.TrialStateData == "COMPLETE");
            completedRows = ismember( ...
                obj.IntermediateTrialNumberData, completedNumbers);
            values = obj.IntermediateValueData(rows & completedRows);
        end

        function recovered = recoverStaleRunning(obj, timeoutSeconds, options)
            %RECOVERSTALERUNNING Mark abandoned RUNNING trials as FAIL.
            %   This deliberately does not reconstruct a Trial handle or
            %   resubmit parameters. A scheduler may inspect the returned
            %   rows and explicitly ask for replacement work.
            arguments
                obj
                timeoutSeconds (1,1) double {mustBeFinite,mustBeNonnegative}
                options.Message (1,1) string = ""
            end
            nowTime = now; %#ok<TNOW1> hot-path serial timestamp
            ages = (nowTime-obj.TrialStartTimeData)*86400;
            rows = obj.TrialStateData == "RUNNING" & ...
                isfinite(ages) & ages >= timeoutSeconds;
            if ~any(rows)
                recovered = obj.TrialTable([],:);
                return
            end
            message = options.Message;
            if strlength(message) == 0
                message = "Recovered stale RUNNING trial after timeout.";
            end
            trialNumbers = obj.TrialNumberData(rows);
            for number = reshape(trialNumbers,1,[])
                obj.removePendingRelativeProposal(number);
            end
            obj.TrialStateCounts(3)=obj.TrialStateCounts(3)-sum(rows);
            obj.TrialStateData(rows) = "FAIL";
            obj.TrialValueData(rows) = NaN;
            obj.TrialEndTimeData(rows) = nowTime;
            obj.TrialDurationData(rows) = ages(rows);
            obj.TrialErrorData(rows) = message;
            keep=~ismember(obj.ObjectiveTrialNumberData,trialNumbers);
            obj.ObjectiveTrialNumberData=obj.ObjectiveTrialNumberData(keep);
            obj.ObjectiveIndexData=obj.ObjectiveIndexData(keep);
            obj.ObjectiveValueData=obj.ObjectiveValueData(keep);
            obj.ObjectiveIndex.invalidate();
            obj.TrialTableDirty=true;
            obj.ObjectiveTableDirty=true;
            obj.persist();
            recovered = obj.TrialTable(rows,:);
        end

        function recovered = recover_stale_running(obj, timeoutSeconds, options)
            arguments
                obj
                timeoutSeconds (1,1) double {mustBeFinite,mustBeNonnegative}
                options.Message (1,1) string = ""
            end
            recovered = obj.recoverStaleRunning( ...
                timeoutSeconds, Message=options.Message);
        end

        function save(obj,options)
            arguments
                obj
                options.Storage = []
                options.Append (1,1) logical = false
            end
            storage = options.Storage;
            if isscalar(storage) && ismember(string(class(storage)), ...
                    ["optuna.RDBStorage","optuna.JournalStorage"])
                obj.saveDatabase(storage,obj.Name,options.Append);
                return
            end
            if options.Append
                error("optuna:Storage", "Append requires an RDBStorage or JournalStorage object.");
            end
            if isempty(storage)
                storage = obj.StoragePath;
            end
            if ~(isstring(storage) && isscalar(storage)) && ...
                    ~(ischar(storage) && isrow(storage))
                error("optuna:Storage", ...
                    "Storage must be an HDF5 path, RDBStorage or JournalStorage object.");
            end
            obj.saveHdf5(string(storage),obj.Name);
        end
    end

    methods (Hidden)
        function saveHdf5(obj,path,name)
            if strlength(path) == 0
                error("optuna:Storage", "StoragePath is empty.");
            end
            optuna.Study.requireHdf5Path(path);
            % Version 6 flattens per-trial snapshots, avoiding thousands of
            % serialized empty tables. Keep their original timestamps/order:
            % the public normalized IntermediateTable has its own timestamps.
            storedTrials=obj.TrialTable;
            nested=storedTrials.IntermediateValues;
            counts=cellfun(@height,nested);
            present=find(counts>0);
            snapshots=obj.IntermediateTable([],:);
            if ~isempty(present)
                observations=vertcat(nested{present});
                numbers=repelem(storedTrials.TrialNumber(present),counts(present));
                numbers=numbers(:);
                snapshots=addvars(observations,numbers,'Before',1, ...
                    'NewVariableNames','TrialNumber');
            end
            storedTrials.IntermediateValues=[];
            StudyData = struct( ...
                "Schema", obj.StorageSchema, ...
                "Version", obj.StorageVersion, ...
                "Name", name, ...
                "Directions", obj.Directions, ...
                "NextTrialNumber", obj.NextTrialNumber, ...
                "TrialTable", storedTrials, ...
                "ParamTable", obj.ParamTable, ...
                "IntermediateTable", obj.IntermediateTable, ...
                "TrialIntermediateSnapshots", snapshots, ...
                "UserAttrTable", obj.UserAttrTable, ...
                "SystemAttrTable", obj.SystemAttrTable, ...
                "ConstraintTable", obj.ConstraintTable, ...
                "ConstraintCountTable", obj.ConstraintCountTable, ...
                "UserAttrs", obj.UserAttrs, ...
                "SystemAttrs", obj.SystemAttrs, ...
                "MetricNames", obj.MetricNames, ...
                "ObjectiveTable", obj.ObjectiveTable, ...
                "SamplerStateTable", obj.SamplerStateTable, ...
                "QueueParamTable",obj.QueueParamTable);
            key="optuna_matlab_attribute_source";
            if ~isempty(fieldnames(obj.AttributeSource.User)) || ...
                    ~isempty(fieldnames(obj.AttributeSource.System)) || ...
                    isfield(StudyData.SystemAttrs,key) || obj.DatabaseBaseline.JSON~=""
                attributeSource=obj.AttributeSource;
                groups=["User","System"];
                values={obj.UserAttrs,obj.SystemAttrs};
                for index=1:numel(groups)
                    group=groups(index);
                    records=attributeSource.(group);
                    attrs=values{index};
                    for field=reshape(string(fieldnames(records)),1,[])
                        if isfield(attrs,field)
                            [~,records.(field).JSON]=obj.encodeAttribute(field,attrs.(field),records);
                        else
                            records=rmfield(records,field);
                        end
                    end
                    attributeSource.(group)=records;
                end
                envelope=struct("Tag","optuna-matlab/storage-metadata/1", ...
                    "AttributeSource",attributeSource,"DatabaseBaseline",obj.DatabaseBaseline);
                if isfield(StudyData.SystemAttrs,key)
                    envelope.EscapedValue={StudyData.SystemAttrs.(key)};
                end
                StudyData.SystemAttrs.(key)=envelope;
            end
            targetPath = optuna.Study.canonicalStoragePath(path);
            folder = fileparts(targetPath);
            if ~isfolder(folder)
                mkdir(folder);
            end
            ownPath = strlength(obj.StoragePath) > 0 && ...
                java.io.File(char(targetPath)).equals(java.io.File(char(obj.StoragePath)));
            lock = obj.lockStorage(targetPath);
            expected = "";
            if ownPath
                expected = obj.StorageFingerprint;
            end
            backupPath = targetPath + ".bak";
            recoveryChanged = ownPath && obj.RecoveryFingerprint ~= "" && ...
                obj.storageFingerprint(backupPath) ~= obj.RecoveryFingerprint;
            if recoveryChanged || obj.storageFingerprint(targetPath) ~= expected || ...
                    ((~ownPath || ~obj.StorageRevisionKnown) && isfile(targetPath + ".bak"))
                error("optuna:StorageConflict", ...
                    "Study storage '%s' changed since it was opened.",targetPath);
            end
            temporaryPath = string(tempname(folder)) + ".h5";
            cleanup = onCleanup(@() obj.removeTemporaryFile(temporaryPath));
            optuna.Study.writeStorageFile(temporaryPath, StudyData);
            obj.readStudyData(temporaryPath);
            fingerprint = obj.storageFingerprint(temporaryPath);
            obj.replaceStorageFile(temporaryPath, targetPath, targetPath + ".bak");
            if ownPath
                obj.StorageFingerprint = fingerprint;
                obj.RecoveryFingerprint = "";
                obj.StorageRevisionKnown = true;
            end
            % Refresh the backup after the primary has been committed.
            obj.copyValidStudyFile(targetPath, targetPath + ".bak");
            if ownPath
                obj.FinishedSinceSave = 0;
            end
            clear cleanup lock
        end

        function saveDatabase(obj,storage,name,append)
            snapshot=optuna.export_study(obj);
            for index=1:numel(snapshot.trials)
                trial=snapshot.trials{index};
                queued=obj.QueueParamTable(obj.QueueParamTable.TrialNumber==trial.number,:);
                if ~isempty(queued)
                    trial.queued=queued;
                    snapshot.trials{index}=trial;
                end
            end
            identity=storage.baselineIdentity();
            baseline="";
            if append && obj.DatabaseBaseline.Identity==identity && obj.DatabaseBaseline.Name==name
                baseline=obj.DatabaseBaseline.JSON;
            end
            baseline=storage.writeStudySnapshot(name,obj.Directions,obj.UserAttrs, ...
                obj.SystemAttrs,obj.MetricNames,obj.get_trials(),snapshot.trials, ...
                append,obj.AttributeSource,baseline);
            obj.setDatabaseBaseline(identity,name,baseline);
        end

        function setDatabaseBaseline(obj,identity,name,baseline)
            obj.DatabaseBaseline=struct("Identity",identity,"Name",name,"JSON",baseline);
        end

        function restoreDatabase(obj,trials,originalNames,userAttrs,systemAttrs,metricNames,attributeSource)
            obj.AttributeSource=attributeSource;
            obj.UserAttrs=userAttrs;
            obj.SystemAttrs=systemAttrs;
            if ~isempty(metricNames)
                obj.setMetricNames(metricNames);
            end
            for index=1:numel(trials)
                if trials(index).Number~=index-1
                    error("optuna:StorageTrial", "Upstream trial numbers must be consecutive.");
                end
                names=originalNames{index};
                obj.addTrial(trials(index),OriginalNames=names.Params, ...
                    OriginalUserAttrNames=names.User,OriginalSystemAttrNames=names.System, ...
                    OriginalUserAttrSource=names.UserSource,OriginalSystemAttrSource=names.SystemSource);
                for item=1:numel(names.FixedNames)
                    obj.QueueParamTable(end+1,:)={index-1,names.FixedNames(item), ...
                        names.FixedValues(item)};
                end
            end
        end

        function flushAutoSave(obj)
            obj.persist();
        end
    end

    methods
        function value=get.TrialTable(obj)
            if obj.TrialTableDirty
                value=table(obj.TrialNumberData,obj.TrialStateData, ...
                    obj.TrialValueData,obj.serialDatetimes(obj.TrialStartTimeData), ...
                    obj.serialDatetimes(obj.TrialEndTimeData),obj.TrialDurationData, ...
                    obj.TrialParamsData,obj.TrialIntermediateData, ...
                    obj.TrialErrorData, ...
                    'VariableNames',{'TrialNumber','State','Value', ...
                    'StartTime','EndTime','Duration_s','Params', ...
                    'IntermediateValues','ErrorMessage'});
                obj.TrialTableCache=value;
                obj.TrialTableDirty=false;
            else
                value=obj.TrialTableCache;
            end
        end

        function set.TrialTable(obj,value)
            obj.TrialNumberData=reshape(double(value.TrialNumber),[],1);
            obj.TrialStateData=reshape(string(value.State),[],1);
            obj.TrialStateCounts=[sum(obj.TrialStateData=="COMPLETE"), ...
                sum(obj.TrialStateData=="PRUNED"),sum(obj.TrialStateData=="RUNNING"), ...
                sum(obj.TrialStateData=="WAITING")];
            obj.TrialValueData=reshape(double(value.Value),[],1);
            obj.TrialStartTimeData=reshape(datenum(value.StartTime),[],1); %#ok<DATNM>
            obj.TrialEndTimeData=reshape(datenum(value.EndTime),[],1); %#ok<DATNM>
            obj.TrialDurationData=reshape(double(value.Duration_s),[],1);
            obj.TrialParamsData=reshape(value.Params,[],1);
            obj.TrialIntermediateData=reshape(value.IntermediateValues,[],1);
            obj.TrialErrorData=reshape(string(value.ErrorMessage),[],1);
            obj.TrialTableCache=value;
            obj.TrialTableDirty=false;
        end

        function value=get.ParamTable(obj)
            if obj.ParamTableDirty
                value=table(obj.ParamTrialNumberData,obj.ParamNameData, ...
                    obj.ParamKindData,obj.ParamValueNumericData, ...
                    obj.ParamValueTextData,obj.ParamDistributionData, ...
                    'VariableNames',{'TrialNumber','Name','Kind', ...
                    'ValueNumeric','ValueText','Distribution'});
                obj.ParamTableCache=value;
                obj.ParamTableDirty=false;
            else
                value=obj.ParamTableCache;
            end
        end

        function set.ParamTable(obj,value)
            obj.ParamTrialNumberData=reshape(double(value.TrialNumber),[],1);
            obj.ParamNameData=reshape(string(value.Name),[],1);
            obj.ParamKindData=reshape(string(value.Kind),[],1);
            obj.ParamValueNumericData=reshape(double(value.ValueNumeric),[],1);
            obj.ParamValueTextData=reshape(string(value.ValueText),[],1);
            obj.ParamDistributionData=reshape(string(value.Distribution),[],1);
            obj.ParamTableCache=value;
            obj.ParamTableDirty=false;
            obj.invalidateIndex(obj.ParamIndex);
            obj.ParamNameRows=containers.Map('KeyType','char','ValueType','any');
            obj.ParamNameIndexedRows=0;
            obj.ParamSingleName="";
            obj.ParamHasMultipleNames=false;
            if ~isempty(obj.ParamNameData)
                obj.ParamSingleName=obj.ParamNameData(1);
                obj.ParamHasMultipleNames=any(obj.ParamNameData~=obj.ParamSingleName);
            end
        end

        function value=get.ObjectiveTable(obj)
            if obj.ObjectiveTableDirty
                value=table(obj.ObjectiveTrialNumberData, ...
                    obj.ObjectiveIndexData,obj.ObjectiveValueData, ...
                    'VariableNames',{'TrialNumber','ObjectiveIndex','Value'});
                obj.ObjectiveTableCache=value;
                obj.ObjectiveTableDirty=false;
            else
                value=obj.ObjectiveTableCache;
            end
        end

        function set.ObjectiveTable(obj,value)
            obj.ObjectiveTrialNumberData=reshape(double(value.TrialNumber),[],1);
            obj.ObjectiveIndexData=reshape(double(value.ObjectiveIndex),[],1);
            obj.ObjectiveValueData=reshape(double(value.Value),[],1);
            obj.ObjectiveTableCache=value;
            obj.ObjectiveTableDirty=false;
            obj.invalidateIndex(obj.ObjectiveIndex);
        end

        function value=get.IntermediateTable(obj)
            if obj.IntermediateTableDirty
                value=table(obj.IntermediateTrialNumberData, ...
                    obj.IntermediateStepData,obj.IntermediateValueData, ...
                    obj.serialDatetimes(obj.IntermediateTimestampData), ...
                    'VariableNames', ...
                    {'TrialNumber','Step','Value','Timestamp'});
                obj.IntermediateTableCache=value;
                obj.IntermediateTableDirty=false;
            else
                value=obj.IntermediateTableCache;
            end
        end

        function set.IntermediateTable(obj,value)
            obj.IntermediateTrialNumberData= ...
                reshape(double(value.TrialNumber),[],1);
            obj.IntermediateStepData=reshape(double(value.Step),[],1);
            obj.IntermediateValueData=reshape(double(value.Value),[],1);
            obj.IntermediateTimestampData= ...
                reshape(datenum(value.Timestamp),[],1); %#ok<DATNM>
            obj.IntermediateTableCache=value;
            obj.IntermediateTableDirty=false;
            obj.invalidateIndex(obj.IntermediateIndex);
        end

    end

    methods (Hidden=true)

        function invalidateIndex(~,index)
            % Dependent-property setters can run before construction ends.
            if ~isempty(index)
                index.invalidate();
            end
        end

        function result=buildTrialsDataframe(obj,attrs,multiIndex)
            attrs=reshape(string(attrs),1,[]);
            if isempty(attrs)
                error("optuna:TrialsDataframeAttrs", ...
                    "attrs must contain at least one FrozenTrial field.");
            end
            allowed=["number","value","values","datetime_start", ...
                "datetime_complete","duration","params","user_attrs", ...
                "system_attrs","state","intermediate_values", ...
                "distributions"];
            unknown=attrs(~ismember(attrs,allowed));
            if ~isempty(unknown)
                error("optuna:TrialsDataframeAttribute", ...
                    "FrozenTrial has no public field '%s'.",unknown(1));
            end

            if isempty(obj.TrialNumberData)
                result=table();
                result.Properties.UserData=obj.dataframeMetadata( ...
                    strings(0,1),strings(0,1),logical(multiIndex));
                return
            end

            if numel(obj.Directions)>1 && any(attrs=="value")
                attrs(attrs=="value")="values";
            end
            columns=struct('Top',{},'Sub',{},'Values',{});
            for attr=attrs
                switch attr
                    case "number"
                        columns=obj.appendDataframeColumn(columns,attr,"", ...
                            obj.TrialNumberData);
                    case "value"
                        if isempty(obj.MetricNames)
                            columns=obj.appendDataframeColumn( ...
                                columns,attr,"",obj.TrialValueData);
                        else
                            columns=obj.dataframeObjectiveColumns( ...
                                columns,"value");
                        end
                    case "values"
                        columns=obj.dataframeObjectiveColumns( ...
                            columns,"values");
                    case "datetime_start"
                        columns=obj.appendDataframeColumn(columns,attr,"", ...
                            obj.serialDatetimes(obj.TrialStartTimeData));
                    case "datetime_complete"
                        columns=obj.appendDataframeColumn(columns,attr,"", ...
                            obj.serialDatetimes(obj.TrialEndTimeData));
                    case "duration"
                        columns=obj.appendDataframeColumn(columns,attr,"", ...
                            seconds(obj.TrialDurationData));
                    case "params"
                        columns=obj.dataframeParameterColumns( ...
                            columns,"params",false);
                    case "distributions"
                        columns=obj.dataframeParameterColumns( ...
                            columns,"distributions",true);
                    case "user_attrs"
                        columns=obj.dataframeAttributeColumns( ...
                            columns,"user_attrs",obj.UserAttrTable);
                    case "system_attrs"
                        columns=obj.dataframeAttributeColumns( ...
                            columns,"system_attrs",obj.SystemAttrTable);
                    case "intermediate_values"
                        columns=obj.dataframeIntermediateColumns(columns);
                    case "state"
                        columns=obj.appendDataframeColumn(columns,attr,"", ...
                            obj.TrialStateData);
                end
            end

            top=reshape(string({columns.Top}),[],1);
            sub=reshape(string({columns.Sub}),[],1);
            metadata=obj.dataframeMetadata(top,sub,logical(multiIndex));
            storageNames=matlab.lang.makeUniqueStrings( ...
                cellstr(metadata.flat_columns));
            columnValues={columns.Values};
            result=table(columnValues{:},'VariableNames',storageNames);
            result.Properties.UserData=metadata;
            descriptions=top;
            nested=strlength(sub)>0;
            descriptions(nested)=top(nested)+"."+sub(nested);
            result.Properties.VariableDescriptions=cellstr(descriptions);
        end

        function metadata=dataframeMetadata(~,top,sub,multiIndex)
            flat=top;
            nested=strlength(sub)>0;
            flat(nested)=top(nested)+"_"+sub(nested);
            metadata=struct( ...
                "schema","optuna.trials-dataframe.v1", ...
                "multi_index",logical(multiIndex), ...
                "column_levels",[top,sub], ...
                "flat_columns",flat);
        end

        function columns=appendDataframeColumn(~,columns,top,sub,values)
            entry=struct();
            entry.Top=string(top);
            entry.Sub=string(sub);
            entry.Values=reshape(values,[],1);
            columns(end+1)=entry;
        end

        function columns=dataframeObjectiveColumns(obj,columns,top)
            objectiveCount=numel(obj.Directions);
            if ~isempty(obj.MetricNames)
                labels=reshape(obj.MetricNames,[],1);
                indices=(1:objectiveCount)';
            else
                labels=string((0:objectiveCount-1)');
                indices=(1:objectiveCount)';
            end
            for item=1:numel(indices)
                values=NaN(numel(obj.TrialNumberData),1);
                sources=find(obj.ObjectiveIndexData==indices(item));
                [present,targets]=obj.dataframeTrialRows( ...
                    obj.ObjectiveTrialNumberData(sources));
                values(targets(present))= ...
                    obj.ObjectiveValueData(sources(present));
                columns=obj.appendDataframeColumn( ...
                    columns,top,labels(item),values);
            end
        end

        function columns=dataframeParameterColumns( ...
                obj,columns,top,decodeDistribution)
            names=sort(unique(obj.ParamNameData));
            trialCount=numel(obj.TrialNumberData);
            for name=reshape(names,1,[])
                raw=cell(trialCount,1);
                present=false(trialCount,1);
                rows=find(obj.ParamNameData==name);
                [known,targets]=obj.dataframeTrialRows( ...
                    obj.ParamTrialNumberData(rows));
                rows=rows(known);
                targets=targets(known);
                if decodeDistribution
                    for item=1:numel(rows)
                        source=rows(item);
                        target=targets(item);
                        raw{target}=optuna.internal.DistributionCodec. ...
                            decode(obj.ParamKindData(source), ...
                            obj.ParamDistributionData(source));
                    end
                else
                    numeric=isfinite(obj.ParamValueNumericData(rows));
                    raw(targets(numeric))=num2cell( ...
                        obj.ParamValueNumericData(rows(numeric)));
                    textRows=~numeric;
                    raw(targets(textRows))=obj.decodeDataframeJsonArray( ...
                        obj.ParamValueTextData(rows(textRows)));
                end
                present(targets)=true;
                values=obj.coerceDataframeColumn(raw,present);
                columns=obj.appendDataframeColumn( ...
                    columns,top,name,values);
            end
        end

        function columns=dataframeAttributeColumns( ...
                obj,columns,top,attributes)
            names=sort(unique(attributes.Name));
            trialCount=numel(obj.TrialNumberData);
            for name=reshape(names,1,[])
                raw=cell(trialCount,1);
                present=false(trialCount,1);
                rows=find(attributes.Name==name);
                [known,targets]=obj.dataframeTrialRows( ...
                    attributes.TrialNumber(rows));
                rows=rows(known);
                targets=targets(known);
                raw(targets)=obj.decodeDataframeJsonArray( ...
                    attributes.ValueJSON(rows));
                present(targets)=true;
                values=obj.coerceDataframeColumn(raw,present);
                columns=obj.appendDataframeColumn( ...
                    columns,top,name,values);
            end
        end

        function columns=dataframeIntermediateColumns(obj,columns)
            steps=sort(unique(obj.IntermediateTable.Step));
            trialCount=numel(obj.TrialNumberData);
            for step=reshape(steps,1,[])
                values=NaN(trialCount,1);
                rows=find(obj.IntermediateTable.Step==step);
                [present,targets]=obj.dataframeTrialRows( ...
                    obj.IntermediateTable.TrialNumber(rows));
                values(targets(present))= ...
                    obj.IntermediateTable.Value(rows(present));
                columns=obj.appendDataframeColumn( ...
                    columns,"intermediate_values",string(step),values);
            end
        end

        function values=coerceDataframeColumn(~,raw,present)
            selected=raw(present);
            numeric=all(cellfun('isclass',selected,'double'));
            text=all(cellfun('isclass',selected,'char')) || ...
                all(cellfun('isclass',selected,'string'));
            if numeric
                values=NaN(numel(raw),1);
                values(present)=reshape(cell2mat(selected),[],1);
            elseif text
                values=strings(numel(raw),1);
                values(:)=missing;
                values(present)=string(selected);
            else
                values=raw;
                values(~present)={[]};
            end
        end

        function [present,rows]=dataframeTrialRows(obj,trialNumbers)
            trialNumbers=reshape(double(trialNumbers),[],1);
            rows=trialNumbers+1;
            present=isfinite(rows) & rows==floor(rows) & ...
                rows>=1 & rows<=numel(obj.TrialNumberData);
            indices=find(present);
            present(indices)=obj.TrialNumberData(rows(indices))== ...
                trialNumbers(indices);
        end

        function values=decodeDataframeJsonArray(~,encoded)
            encoded=reshape(string(encoded),[],1);
            values=cell(numel(encoded),1);
            if isempty(encoded)
                return
            end
            try
                decoded=jsondecode(char("["+strjoin(encoded,",")+"]"));
                if iscell(decoded)
                    values=reshape(decoded,[],1);
                elseif isstruct(decoded)
                    values=reshape(num2cell(decoded),[],1);
                elseif numel(decoded)==numel(encoded)
                    values=num2cell(reshape(decoded,[],1));
                else
                    error("optuna:TrialsDataframeJSON", ...
                        "Decoded JSON array has an unexpected shape.");
                end
                if numel(values)~=numel(encoded)
                    error("optuna:TrialsDataframeJSON", ...
                        "Decoded JSON array has an unexpected length.");
                end
            catch
                for index=1:numel(encoded)
                    values{index}=jsondecode(char(encoded(index)));
                end
            end
        end

        function data=trialData(obj)
            data=struct('TrialNumber',obj.TrialNumberData, ...
                'State',obj.TrialStateData,'Value',obj.TrialValueData, ...
                'StartTime',obj.TrialStartTimeData, ...
                'EndTime',obj.TrialEndTimeData, ...
                'Duration_s',obj.TrialDurationData, ...
                'Params',{obj.TrialParamsData}, ...
                'IntermediateValues',{obj.TrialIntermediateData}, ...
                'ErrorMessage',obj.TrialErrorData);
        end

        function data=parameterData(obj,name)
            if nargin<2 || (~obj.ParamHasMultipleNames && ...
                    (isempty(obj.ParamNameData) || string(name)==obj.ParamSingleName))
                data=struct('TrialNumber',obj.ParamTrialNumberData, ...
                    'Name',obj.ParamNameData,'Kind',obj.ParamKindData, ...
                    'ValueNumeric',obj.ParamValueNumericData, ...
                    'ValueText',obj.ParamValueTextData, ...
                    'Distribution',obj.ParamDistributionData);
                return
            else
                % Index only newly appended rows. Names are exact keys (not
                % MATLAB identifiers), and buckets retain history order.
                first=obj.ParamNameIndexedRows+1;
                if first<=numel(obj.ParamNameData)
                    [names,~,groups]=unique(obj.ParamNameData(first:end));
                    buckets=accumarray(groups,(first:numel(obj.ParamNameData))', ...
                        [numel(names),1],@(indices){sort(indices)},{zeros(0,1)});
                else
                    names=strings(0,1);
                    buckets=cell(0,1);
                end
                for index=1:numel(names)
                    key=char(names(index));
                    if isKey(obj.ParamNameRows,key)
                        obj.ParamNameRows(key)=[obj.ParamNameRows(key);buckets{index}];
                    else
                        obj.ParamNameRows(key)=buckets{index};
                    end
                end
                obj.ParamNameIndexedRows=numel(obj.ParamNameData);
                key=char(string(name));
                if isKey(obj.ParamNameRows,key)
                    rows=obj.ParamNameRows(key);
                else
                    rows=zeros(0,1);
                end
            end
            data=struct('TrialNumber',obj.ParamTrialNumberData(rows), ...
                'Name',obj.ParamNameData(rows),'Kind',obj.ParamKindData(rows), ...
                'ValueNumeric',obj.ParamValueNumericData(rows), ...
                'ValueText',obj.ParamValueTextData(rows), ...
                'Distribution',obj.ParamDistributionData(rows));
        end

        function data=objectiveData(obj)
            data=struct('TrialNumber',obj.ObjectiveTrialNumberData, ...
                'ObjectiveIndex',obj.ObjectiveIndexData, ...
                'Value',obj.ObjectiveValueData);
        end

        function appendTrialRecord(obj,number,state,value,startTime, ...
                endTime,duration,params,intermediate,errorMessage)
            row=numel(obj.TrialNumberData)+1;
            obj.TrialNumberData(row,1)=double(number);
            obj.TrialStateData(row,1)=string(state);
            obj.TrialStateCounts=obj.TrialStateCounts+ ...
                double(state==["COMPLETE","PRUNED","RUNNING","WAITING"]);
            obj.TrialValueData(row,1)=double(value);
            obj.TrialStartTimeData(row,1)=double(startTime);
            obj.TrialEndTimeData(row,1)=double(endTime);
            obj.TrialDurationData(row,1)=double(duration);
            obj.TrialParamsData{row,1}=params;
            obj.TrialIntermediateData{row,1}=intermediate;
            obj.TrialErrorData(row,1)=string(errorMessage);
            obj.TrialTableDirty=true;
        end

        function row=trialRow(obj,number)
            candidate=double(number)+1;
            if candidate>=1 && candidate<=numel(obj.TrialNumberData) && ...
                    obj.TrialNumberData(candidate)==number
                row=candidate;
            else
                row=find(obj.TrialNumberData==number);
            end
        end

        function rows=trialRowsFor(obj,numbers)
            %TRIALROWSFOR Vectorized trialRow; zero marks an unknown trial.
            numbers=reshape(double(numbers),[],1);
            rows=zeros(size(numbers));
            candidate=numbers+1;
            direct=candidate>=1 & candidate<=numel(obj.TrialNumberData);
            direct(direct)= ...
                obj.TrialNumberData(candidate(direct))==numbers(direct);
            rows(direct)=candidate(direct);
            for index=reshape(find(~direct),1,[])
                match=find(obj.TrialNumberData==numbers(index),1);
                if ~isempty(match)
                    rows(index)=match;
                end
            end
        end

        function count=nonRunningTrialCount(obj)
            %NONRUNNINGTRIALCOUNT COMPLETE and PRUNED TPE history trials.
            count=obj.TrialStateCounts(1)+obj.TrialStateCounts(2);
        end

        function [counts,multipleParameters]=trialStateCounts(obj)
            %TRIALSTATECOUNTS COMPLETE, PRUNED, RUNNING, WAITING; no history copy.
            counts=obj.TrialStateCounts;
            multipleParameters=obj.ParamHasMultipleNames;
        end

        function count=trialCount(obj)
            count=numel(obj.TrialNumberData);
        end

        function [steps,values]=lastIntermediateValues(obj,trialNumbers)
            %LASTINTERMEDIATEVALUES Deepest reported step and its value.
            trialNumbers=reshape(double(trialNumbers),[],1);
            steps=NaN(size(trialNumbers));
            values=NaN(size(trialNumbers));
            allNumbers=obj.IntermediateTrialNumberData;
            if isempty(allNumbers)
                return
            end
            for index=1:numel(trialNumbers)
                selected=obj.IntermediateIndex.lookup( ...
                    allNumbers,trialNumbers(index));
                if isempty(selected)
                    continue
                end
                [steps(index),position]=max( ...
                    obj.IntermediateStepData(selected));
                values(index)=obj.IntermediateValueData(selected(position));
            end
        end

        function value=serialDatetimes(~,serial)
            value=datetime(serial,'ConvertFrom','datenum','TimeZone','local');
        end

        function name = generateStudyName(~)
            % Match Optuna's anonymous-study naming shape.
            try
                identifier = string(java.util.UUID.randomUUID());
            catch
                [~, identifier] = fileparts(string(tempname(tempdir)));
            end
            name = "no-name-" + identifier;
        end

        function suggestFixedDistributions(~, trial, distributions)
            names = string(fieldnames(distributions));
            for index = 1:numel(names)
                name = names(index);
                distribution = distributions.(name);
                if ~optuna.internal.DistributionCodec.isSpec(distribution)
                    error("optuna:FixedDistributions", ...
                        "Distribution '%s' is not a Optuna MATLAB distribution.", ...
                        name);
                end
                distribution=optuna.internal.DistributionCodec.normalize( ...
                    distribution);
                switch string(distribution.kind)
                    case "float"
                        trial.suggest_float(name, distribution.low, ...
                            distribution.high, Log=distribution.log, ...
                            Step=distribution.step);
                    case "integer"
                        trial.suggest_int(name, distribution.low, ...
                            distribution.high, Step=distribution.step, ...
                            Log=distribution.log);
                    case "categorical"
                        trial.suggest_categorical(name, ...
                            distribution.choices);
                    otherwise
                        error("optuna:FixedDistributions", ...
                            "Unsupported distribution kind '%s'.", ...
                            string(distribution.kind));
                end
            end
        end

        function stopWhenOptimizing(obj)
            if obj.InOptimize
                obj.StopRequested=true;
            end
        end

        function initializeTables(obj)
            persistent templates
            if ~isempty(templates)
                % Constructor-only: column stores already have their empty
                % defaults. Do not decode empty table columns back into them.
                obj.TrialTableCache=templates.TrialTable;
                obj.ParamTableCache=templates.ParamTable;
                obj.IntermediateTableCache=templates.IntermediateTable;
                obj.ObjectiveTableCache=templates.ObjectiveTable;
                obj.TrialTableDirty=false;
                obj.ParamTableDirty=false;
                obj.IntermediateTableDirty=false;
                obj.ObjectiveTableDirty=false;
                obj.UserAttrTable=templates.UserAttrTable;
                obj.SystemAttrTable=templates.SystemAttrTable;
                obj.ConstraintTable=templates.ConstraintTable;
                obj.ConstraintCountTable=templates.ConstraintCountTable;
                obj.SamplerStateTable=templates.SamplerStateTable;
                obj.QueueParamTable=templates.QueueParamTable;
                return
            end
            trialTable = table('Size', [0, 9], ...
                'VariableTypes', {'double','string','double','datetime','datetime', ...
                'double','cell','cell','string'}, ...
                'VariableNames', {'TrialNumber','State','Value','StartTime','EndTime', ...
                'Duration_s','Params','IntermediateValues','ErrorMessage'});
            trialTable.StartTime.TimeZone = "local";
            trialTable.EndTime.TimeZone = "local";
            obj.TrialTable = trialTable;
            obj.ParamTable = table('Size', [0, 6], ...
                'VariableTypes', {'double','string','string','double','string','string'}, ...
                'VariableNames', {'TrialNumber','Name','Kind','ValueNumeric','ValueText','Distribution'});
            intermediateTable = table('Size', [0, 4], ...
                'VariableTypes', {'double','double','double','datetime'}, ...
                'VariableNames', {'TrialNumber','Step','Value','Timestamp'});
            intermediateTable.Timestamp.TimeZone = "local";
            obj.IntermediateTable = intermediateTable;
            obj.UserAttrTable = table('Size', [0, 3], ...
                'VariableTypes', {'double','string','string'}, ...
                'VariableNames', {'TrialNumber','Name','ValueJSON'});
            obj.SystemAttrTable = table('Size', [0, 3], ...
                'VariableTypes', {'double','string','string'}, ...
                'VariableNames', {'TrialNumber','Name','ValueJSON'});
            obj.ConstraintTable = table('Size', [0, 4], ...
                'VariableTypes', {'double','double','string','double'}, ...
                'VariableNames', {'TrialNumber','ConstraintIndex','Name','Value'});
            obj.ConstraintCountTable = table('Size', [0, 2], ...
                'VariableTypes', {'double','double'}, ...
                'VariableNames', {'TrialNumber','Count'});
            obj.ObjectiveTable = table('Size', [0, 3], ...
                'VariableTypes', {'double','double','double'}, ...
                'VariableNames', {'TrialNumber','ObjectiveIndex','Value'});
            obj.SamplerStateTable = table('Size', [0, 7], ...
                'VariableTypes', ...
                {'string','string','double','double','double','cell','datetime'}, ...
                'VariableNames', {'Sampler','Schema','Revision','TrialNumber', ...
                'Generation','State','Timestamp'});
            obj.QueueParamTable=table('Size',[0,3], ...
                'VariableTypes',{'double','string','cell'}, ...
                'VariableNames',{'TrialNumber','Name','Value'});
            obj.SamplerStateTable.Timestamp.TimeZone = "local";
            templates=struct('TrialTable',obj.TrialTable, ...
                'ParamTable',obj.ParamTable, ...
                'IntermediateTable',obj.IntermediateTable, ...
                'UserAttrTable',obj.UserAttrTable, ...
                'SystemAttrTable',obj.SystemAttrTable, ...
                'ConstraintTable',obj.ConstraintTable, ...
                'ConstraintCountTable',obj.ConstraintCountTable, ...
                'ObjectiveTable',obj.ObjectiveTable, ...
                'SamplerStateTable',obj.SamplerStateTable, ...
                'QueueParamTable',obj.QueueParamTable);
        end

        function loadState(obj)
            primaryPath = obj.StoragePath;
            lock = obj.lockStorage(primaryPath,true);
            obj.StorageFingerprint = obj.storageFingerprint(primaryPath);
            obj.StorageRevisionKnown = true;
            backupPath = primaryPath + ".bak";
            primaryFailure = "Primary storage file does not exist.";
            backupFailure = "Backup storage file does not exist.";
            obj.RecoveryFingerprint = "";
            loadedFromBackup = false;
            loadedSuccessfully = false;
            if isfile(primaryPath)
                try
                    data = obj.readStudyData(primaryPath);
                    loadedSuccessfully = true;
                catch exception
                    primaryFailure = string(exception.message);
                end
            end
            if ~loadedSuccessfully && isfile(backupPath)
                try
                    backupFingerprint = obj.storageFingerprint(backupPath);
                    data = obj.readStudyData(backupPath);
                    obj.RecoveryFingerprint = backupFingerprint;
                    loadedSuccessfully = true;
                    loadedFromBackup = true;
                catch exception
                    backupFailure = string(exception.message);
                end
            end
            if ~loadedSuccessfully
                error("optuna:StorageRecovery", ...
                    "Unable to load study storage '%s' or its backup. " + ...
                    "Primary: %s Backup: %s", primaryPath, ...
                    primaryFailure, backupFailure);
            end
            if isempty(lock) && (obj.storageFingerprint(primaryPath) ~= obj.StorageFingerprint || ...
                    (loadedFromBackup && obj.storageFingerprint(backupPath) ~= obj.RecoveryFingerprint))
                error("optuna:StorageConflict", ...
                    "Study storage '%s' changed during the read.",primaryPath);
            end
            if loadedFromBackup
                warning("optuna:RecoveredStorage", ...
                    "Loaded study from backup '%s' after primary load failed: %s", ...
                    backupPath, primaryFailure);
            end
            obj.Name = string(data.Name);
            obj.Directions = string(data.Directions);
            obj.NextTrialNumber = data.NextTrialNumber;
            count=height(data.TrialTable);
            values=repmat({optuna.Trial.emptyIntermediateTable()},count,1);
            observations=data.TrialIntermediateSnapshots;
            if ~isempty(observations)
                [~,owners]=ismember(observations.TrialNumber,data.TrialTable.TrialNumber);
                [orderedOwners,order]=sort(owners);
                starts=[1;find(diff(orderedOwners)~=0)+1];
                ends=[starts(2:end)-1;numel(order)];
                for index=1:numel(starts)
                    rows=order(starts(index):ends(index));
                    values{orderedOwners(starts(index))}= ...
                        observations(rows,{'Step','Value','Timestamp'});
                end
            end
            data.TrialTable.IntermediateValues=values;
            data.TrialTable=movevars(data.TrialTable,'IntermediateValues', ...
                'Before','ErrorMessage');
            obj.TrialTable = data.TrialTable;
            obj.ParamTable = data.ParamTable;
            obj.IntermediateTable = data.IntermediateTable;
            obj.UserAttrTable = data.UserAttrTable;
            obj.SystemAttrTable = data.SystemAttrTable;
            obj.ConstraintTable = data.ConstraintTable;
            obj.ConstraintCountTable = data.ConstraintCountTable;
            obj.UserAttrs = data.UserAttrs;
            obj.SystemAttrs = data.SystemAttrs;
            key="optuna_matlab_attribute_source";
            if isfield(obj.SystemAttrs,key)
                stored=obj.SystemAttrs.(key);
                source=[];
                tagged=isstruct(stored) && isscalar(stored) && isfield(stored,"Tag") && ...
                    isequal(stored.Tag,"optuna-matlab/storage-metadata/1") && ...
                    isfield(stored,"AttributeSource") && ...
                    (~isfield(stored,"EscapedValue") || ...
                    (iscell(stored.EscapedValue) && isscalar(stored.EscapedValue)));
                if tagged
                    source=stored.AttributeSource;
                elseif ischar(stored) || (isstring(stored) && isscalar(stored))
                    try
                        source=jsondecode(stored);
                    catch
                        % Legacy files can use this key as a system attribute.
                    end
                end
                if obj.validAttributeSource(source)
                    obj.AttributeSource=source;
                    obj.SystemAttrs=rmfield(obj.SystemAttrs,key);
                    if tagged && isfield(stored,"DatabaseBaseline")
                        baseline=stored.DatabaseBaseline;
                        if isstruct(baseline) && isscalar(baseline) && ...
                                isequal(sort(string(fieldnames(baseline))),["Identity";"JSON";"Name"]) && ...
                                all(structfun(@(x) isstring(x) && isscalar(x),baseline))
                            obj.DatabaseBaseline=baseline;
                        end
                    end
                    if tagged && isfield(stored,"EscapedValue")
                        obj.SystemAttrs.(key)=stored.EscapedValue{1};
                    end
                end
            end
            obj.MetricNames = string(data.MetricNames);
            obj.ObjectiveTable = data.ObjectiveTable;
            obj.SamplerStateTable = data.SamplerStateTable;
            pending = obj.samplerState("GPSampler", "pending-relative-proposals/1");
            obj.PendingRelativeProposals = [];
            if ~isempty(pending) && ~isempty(pending.Numbers)
                obj.PendingRelativeProposals = containers.Map( ...
                    num2cell(pending.Numbers),pending.Proposals);
            end
            obj.QueueParamTable = data.QueueParamTable;
            obj.invalidateIndex(obj.UserAttrIndex);
            obj.invalidateIndex(obj.SystemAttrIndex);
            obj.invalidateIndex(obj.ConstraintIndex);
        end

        function frozen = freezeTrial(obj,trialNumber,timestamps)
            if nargin<3
                timestamps=[];
            end
            row=obj.trialRow(trialNumber);
            if numel(row)~=1
                error("optuna:UnknownTrial", ...
                    "Trial %d does not identify exactly one row.",trialNumber);
            end
            values=NaN;
            objectiveRows=obj.ObjectiveIndex.lookup( ...
                obj.ObjectiveTrialNumberData,trialNumber);
            if ~isempty(objectiveRows)
                [~,order]=sort(obj.ObjectiveIndexData(objectiveRows));
                objectiveValues=obj.ObjectiveValueData(objectiveRows);
                values=reshape(objectiveValues(order),1,[]);
            elseif ~isnan(obj.TrialValueData(row))
                values=obj.TrialValueData(row);
            end
            distributions=struct();
            parameterRows=reshape(obj.ParamIndex.lookup( ...
                obj.ParamTrialNumberData,trialNumber),1,[]);
            parameterKeys=optuna.Trial.claimKeys( ...
                obj.ParamNameData(parameterRows));
            for index=1:numel(parameterRows)
                parameterRow=parameterRows(index);
                distributions.(char(parameterKeys(index)))= ...
                    optuna.internal.DistributionCodec.decode( ...
                    obj.ParamKindData(parameterRow), ...
                    obj.ParamDistributionData(parameterRow));
            end
            [userAttrs,userNames]=obj.attributesForTrial(obj.UserAttrTable,trialNumber, ...
                obj.UserAttrIndex);
            [systemAttrs,systemNames]=obj.attributesForTrial(obj.SystemAttrTable, ...
                trialNumber,obj.SystemAttrIndex);
            intermediateRows=obj.IntermediateIndex.lookup( ...
                obj.IntermediateTrialNumberData,trialNumber);
            if isempty(intermediateRows)
                intermediate=optuna.Trial.emptyIntermediateTable();
            else
                if isempty(timestamps)
                    intermediateStamps=obj.serialDatetimes( ...
                        obj.IntermediateTimestampData(intermediateRows));
                else
                    intermediateStamps= ...
                        timestamps.Intermediate(intermediateRows);
                end
                intermediate=table( ...
                    obj.IntermediateStepData(intermediateRows), ...
                    obj.IntermediateValueData(intermediateRows), ...
                    intermediateStamps, ...
                    'VariableNames',{'Step','Value','Timestamp'});
            end
            if isempty(timestamps)
                startedAt=obj.serialDatetimes(obj.TrialStartTimeData(row));
                completedAt=obj.serialDatetimes(obj.TrialEndTimeData(row));
            else
                startedAt=timestamps.TrialStart(row);
                completedAt=timestamps.TrialEnd(row);
            end
            [constraintPresent,constraints,constraintNames]= ...
                obj.constraintRecord(trialNumber);
            frozen=optuna.FrozenTrial(Number=trialNumber, ...
                State=obj.TrialStateData(row),Values=values, ...
                Params=obj.TrialParamsData{row}, ...
                Distributions=distributions, ...
                IntermediateValues=intermediate,UserAttrs=userAttrs, ...
                SystemAttrs=systemAttrs,UserAttributeNames=userNames, ...
                SystemAttributeNames=systemNames,ParameterNames= ...
                cell2struct(cellstr(reshape(obj.ParamNameData(parameterRows),[],1)),cellstr(parameterKeys(:)),1), ...
                Constraints=constraints, ...
                ConstraintNames=constraintNames, ...
                ConstraintPresent=constraintPresent, ...
                DatetimeStart=startedAt,DatetimeComplete=completedAt, ...
                ErrorMessage=obj.TrialErrorData(row));
        end

        function frozen = freezeTrials(obj,trialNumbers)
            trialNumbers=reshape(double(trialNumbers),[],1);
            if isempty(trialNumbers)
                frozen=optuna.FrozenTrial.empty(0,1);
                return
            end
            timestamps=struct( ...
                'TrialStart',obj.serialDatetimes(obj.TrialStartTimeData), ...
                'TrialEnd',obj.serialDatetimes(obj.TrialEndTimeData), ...
                'Intermediate', ...
                obj.serialDatetimes(obj.IntermediateTimestampData));
            frozen(numel(trialNumbers),1)= ...
                obj.freezeTrial(trialNumbers(end),timestamps);
            for index=1:numel(trialNumbers)
                frozen(index,1)= ...
                    obj.freezeTrial(trialNumbers(index),timestamps);
            end
        end

        function trial=resolveTrial(obj,value)
            if isa(value,"optuna.Trial")
                if ~isscalar(value)
                    error("optuna:Trial", ...
                        "tell requires one Trial or one trial number.");
                end
                trial=value;
                return
            end
            if ~(isnumeric(value) && isscalar(value) && isfinite(value) && ...
                    value==floor(value) && value>=0)
                error("optuna:Trial", ...
                    "tell requires one Trial or one nonnegative trial number.");
            end
            number=double(value);
            rows=obj.trialRow(number);
            if numel(rows)~=1
                error("optuna:UnknownTrial", ...
                    "Trial %d does not identify exactly one row.",number);
            end
            trial=optuna.Trial(obj,number);
            trial.restoreSnapshot(obj.freezeTrial(number));
        end

        function addTrial(obj,frozen,options)
            %ADDTRIAL Import a trial, optionally retaining non-field names.
            arguments
                obj
                frozen (1,1) optuna.FrozenTrial
                options.OriginalNames (1,1) struct = struct()
                options.OriginalUserAttrNames (1,1) struct = struct()
                options.OriginalSystemAttrNames (1,1) struct = struct()
                options.OriginalUserAttrSource (1,1) struct = struct()
                options.OriginalSystemAttrSource (1,1) struct = struct()
            end
            if frozen.State=="COMPLETE" && ...
                    (numel(frozen.Values)~=numel(obj.Directions) || ...
                    any(isnan(frozen.Values)))
                error("optuna:AddTrialValue", ...
                    "A COMPLETE trial must have one non-NaN value per direction.");
            end
            names=string(fieldnames(frozen.Params));
            distributionNames=string(fieldnames(frozen.Distributions));
            if ~isempty(names) && ~all(ismember(names,distributionNames))
                error("optuna:AddTrialDistribution", ...
                    "Every imported parameter requires a distribution.");
            end
            number=obj.NextTrialNumber;
            obj.NextTrialNumber=number+1;
            startTime=frozen.DatetimeStart;
            endTime=frozen.DatetimeComplete;
            if frozen.State=="WAITING"
                startTime=datetime(NaT,"TimeZone","local");
                endTime=datetime(NaT,"TimeZone","local");
                duration=NaN;
            elseif frozen.State=="RUNNING"
                if isnat(startTime)
                    startTime=datetime("now","TimeZone","local");
                elseif strlength(string(startTime.TimeZone))==0
                    startTime.TimeZone="local";
                end
                endTime=datetime(NaT,"TimeZone","local");
                duration=NaN;
            else
                if isnat(startTime)
                    startTime=datetime("now","TimeZone","local");
                elseif strlength(string(startTime.TimeZone))==0
                    startTime.TimeZone="local";
                end
                if isnat(endTime), endTime=startTime; end
                if strlength(string(endTime.TimeZone))==0
                    endTime.TimeZone="local";
                end
                duration=seconds(endTime-startTime);
            end
            scalarValue=NaN;
            if ismember(frozen.State,["COMPLETE","PRUNED"])
                scalarValue=frozen.Values(1);
            end
            startSerial=datenum(startTime); %#ok<DATNM>
            endSerial=datenum(endTime); %#ok<DATNM>
            obj.appendTrialRecord(number,frozen.State,scalarValue, ...
                startSerial,endSerial,duration,frozen.Params, ...
                frozen.IntermediateValues,frozen.ErrorMessage);
            if frozen.State=="COMPLETE" || numel(frozen.Values)>1
                count=numel(frozen.Values);
                newRows=numel(obj.ObjectiveTrialNumberData)+(1:count);
                obj.ObjectiveTrialNumberData(newRows,1)=number;
                obj.ObjectiveIndexData(newRows,1)=(1:count)';
                obj.ObjectiveValueData(newRows,1)= ...
                    reshape(frozen.Values,[],1);
                for objectiveRow=newRows
                    obj.ObjectiveIndex.append(number,objectiveRow);
                end
                obj.ObjectiveTableDirty=true;
            end
            for name=reshape(names,1,[])
                distribution=frozen.Distributions.(name);
                storedName=name;
                if isfield(options.OriginalNames,name)
                    storedName=string(options.OriginalNames.(name));
                end
                obj.appendImportedParameter(number,storedName, ...
                    frozen.Params.(name),distribution);
            end
            obj.UserAttrTable=obj.appendImportedAttributes( ...
                obj.UserAttrTable,number,frozen.UserAttrs, ...
                options.OriginalUserAttrNames,options.OriginalUserAttrSource);
            obj.SystemAttrTable=obj.appendImportedAttributes( ...
                obj.SystemAttrTable,number,frozen.SystemAttrs, ...
                options.OriginalSystemAttrNames,options.OriginalSystemAttrSource);
            obj.UserAttrIndex.invalidate();
            obj.SystemAttrIndex.invalidate();
            if frozen.ConstraintPresent
                obj.ConstraintCountTable(end+1,:)={number,numel(frozen.Constraints)};
                if ~isempty(frozen.Constraints)
                    firstConstraintRow=height(obj.ConstraintTable)+1;
                    obj.ConstraintTable=[obj.ConstraintTable;table( ...
                        repmat(number,numel(frozen.Constraints),1), ...
                        (1:numel(frozen.Constraints))', ...
                        reshape(frozen.ConstraintNames,[],1), ...
                        reshape(frozen.Constraints,[],1), ...
                        'VariableNames',obj.ConstraintTable.Properties.VariableNames)];
                    for constraintRow=firstConstraintRow:height(obj.ConstraintTable)
                        obj.ConstraintIndex.append(number,constraintRow);
                    end
                end
            end
            if ~isempty(frozen.IntermediateValues)
                count=height(frozen.IntermediateValues);
                newRows=numel(obj.IntermediateTrialNumberData)+(1:count);
                obj.IntermediateTrialNumberData(newRows,1)=number;
                obj.IntermediateStepData(newRows,1)= ...
                    reshape(double(frozen.IntermediateValues.Step),[],1);
                obj.IntermediateValueData(newRows,1)= ...
                    reshape(double(frozen.IntermediateValues.Value),[],1);
                obj.IntermediateTimestampData(newRows,1)= ...
                    reshape(datenum(frozen.IntermediateValues.Timestamp),[],1); %#ok<DATNM>
                for intermediateRow=newRows
                    obj.IntermediateIndex.append(number,intermediateRow);
                end
                obj.IntermediateTableDirty=true;
            end
        end

        function add_trial(obj,frozen)
            obj.addTrial(frozen);
        end

        function addTrials(obj,trials)
            for index=1:numel(trials)
                obj.addTrial(trials(index));
            end
        end

        function add_trials(obj,trials)
            obj.addTrials(trials);
        end

        function recordPendingRelativeProposal(obj,number,names,values)
            if isempty(obj.PendingRelativeProposals)
                obj.PendingRelativeProposals=containers.Map('KeyType','double','ValueType','any');
            end
            obj.PendingRelativeProposals(number)=struct("names",names,"values",{values});
            obj.persistPendingRelativeProposals(number);
        end

        function proposal=pendingRelativeProposal(obj,number)
            proposal=struct("names",strings(1,0),"values",{{}});
            if ~isempty(obj.PendingRelativeProposals) && isKey(obj.PendingRelativeProposals,number)
                proposal=obj.PendingRelativeProposals(number);
            end
        end

        function recordSamplerState(obj, sampler, schema, trialNumber, ...
                generation, state)
            if ~isstruct(state) || ~isscalar(state)
                error("optuna:SamplerState", ...
                    "Sampler state must be one scalar struct.");
            end
            sampler = string(sampler);
            schema = string(schema);
            rows = obj.SamplerStateTable.Sampler == sampler & ...
                obj.SamplerStateTable.Schema == schema;
            revision = 1;
            target = height(obj.SamplerStateTable)+1;
            if any(rows)
                revision = max(obj.SamplerStateTable.Revision(rows)) + 1;
                if rows(end) && nnz(rows)==1
                    % The usual single-sampler update replaces the last row.
                    % Preserve the public remove-and-append ordering without
                    % deleting/reallocating all seven table columns each ask.
                    target = height(obj.SamplerStateTable);
                else
                    obj.SamplerStateTable(rows,:) = [];
                    target = height(obj.SamplerStateTable)+1;
                end
            end
            obj.SamplerStateTable(target,:) = {sampler, schema, revision, ...
                double(trialNumber), double(generation), {state}, ...
                datetime("now", "TimeZone", "local")};
        end

        function state = samplerState(obj, sampler, schema)
            sampler = string(sampler);
            schema = string(schema);
            rows = obj.SamplerStateTable.Sampler == sampler & ...
                obj.SamplerStateTable.Schema == schema;
            if ~any(rows)
                state = [];
                return
            end
            selected = obj.SamplerStateTable(rows,:);
            [~, index] = max(selected.Revision);
            state = selected.State{index};
        end

        function recordParameter(obj, trial, name, kind, value, distribution)
            candidates=obj.ParamIndex.lookup( ...
                obj.ParamTrialNumberData,trial.Number);
            existing=candidates(obj.ParamNameData(candidates)==name);
            numeric = NaN;
            text = "";
            if isnumeric(value) && isscalar(value)
                numeric = double(value);
            else
                text = string(jsonencode(value));
            end
            if isempty(existing)
                row=numel(obj.ParamTrialNumberData)+1;
            else
                row=existing(1);
                obj.ParamNameRows=containers.Map('KeyType','char','ValueType','any');
                obj.ParamNameIndexedRows=0;
                if ~isscalar(existing)
                    stale=existing(2:end);
                    obj.ParamTrialNumberData(stale)=[];
                    obj.ParamNameData(stale)=[];
                    obj.ParamKindData(stale)=[];
                    obj.ParamValueNumericData(stale)=[];
                    obj.ParamValueTextData(stale)=[];
                    obj.ParamDistributionData(stale)=[];
                    obj.ParamIndex.invalidate();
                end
            end
            appended=row>numel(obj.ParamTrialNumberData);
            obj.ParamTrialNumberData(row,1)=trial.Number;
            obj.ParamNameData(row,1)=string(name);
            if row==1
                obj.ParamSingleName=string(name);
            elseif string(name)~=obj.ParamSingleName
                obj.ParamHasMultipleNames=true;
            end
            obj.ParamKindData(row,1)=string(kind);
            obj.ParamValueNumericData(row,1)=numeric;
            obj.ParamValueTextData(row,1)=text;
            obj.ParamDistributionData(row,1)=string(distribution);
            if appended
                obj.ParamIndex.append(trial.Number,row);
            end
            obj.ParamTableDirty=true;
            trialRow=obj.trialRow(trial.Number);
            obj.TrialParamsData{trialRow}=trial.Params;
            obj.TrialIntermediateData{trialRow}=trial.IntermediateValues;
            obj.TrialTableDirty=true;

        end

        function recordIntermediate(obj, trial, value, step)
            candidates=obj.IntermediateIndex.lookup( ...
                obj.IntermediateTrialNumberData,trial.Number);
            stale=candidates(obj.IntermediateStepData(candidates)==step);
            if ~isempty(stale)
                obj.IntermediateTrialNumberData(stale)=[];
                obj.IntermediateStepData(stale)=[];
                obj.IntermediateValueData(stale)=[];
                obj.IntermediateTimestampData(stale)=[];
                obj.IntermediateIndex.invalidate();
            end
            row=numel(obj.IntermediateTrialNumberData)+1;
            obj.IntermediateTrialNumberData(row,1)=trial.Number;
            obj.IntermediateStepData(row,1)=step;
            obj.IntermediateValueData(row,1)=value;
            obj.IntermediateTimestampData(row,1)=now; %#ok<TNOW1>
            obj.IntermediateIndex.append(trial.Number,row);
            obj.IntermediateTableDirty=true;
            obj.updateTrialSnapshot(trial);
        end

        function recordUserAttribute(obj, trial, name, value)
            rows=obj.UserAttrIndex.lookup( ...
                obj.UserAttrTable.TrialNumber,trial.Number);
            stale=rows(obj.UserAttrTable.Name(rows)==name);
            encoded=string(jsonencode(value));
            if isempty(stale)
                obj.UserAttrTable(end+1,:)={trial.Number,name,encoded};
                obj.UserAttrIndex.append(trial.Number,height(obj.UserAttrTable));
            else
                obj.UserAttrTable.ValueJSON(stale)=encoded;
            end
        end

        function recordSystemAttribute(obj,trial,name,value)
            rows=obj.SystemAttrIndex.lookup( ...
                obj.SystemAttrTable.TrialNumber,trial.Number);
            stale=rows(obj.SystemAttrTable.Name(rows)==name);
            encoded=string(jsonencode(value));
            if isempty(stale)
                obj.SystemAttrTable(end+1,:)={trial.Number,name,encoded};
                obj.SystemAttrIndex.append(trial.Number,height(obj.SystemAttrTable));
            else
                obj.SystemAttrTable.ValueJSON(stale)=encoded;
            end
        end

        function recordConstraints(obj, trial, values)
            values = reshape(double(values), [], 1);
            if any(isnan(values))
                error("optuna:Constraints", ...
                    "Constraint values must not contain NaN.");
            end
            if ~isempty(values) && ( ...
                    isa(obj.Sampler, "optuna.CmaEsSampler"))
                error("optuna:SamplerConstraints", ...
                    "The configured sampler does not implement " + ...
                    "constraint-aware ranking. Use TPESampler, " + ...
                    "TPESampler or NSGAIISampler.");
            end
            stale=obj.ConstraintIndex.lookup( ...
                obj.ConstraintTable.TrialNumber,trial.Number);
            if ~isempty(stale)
                obj.ConstraintTable(stale,:)=[];
                obj.ConstraintIndex.invalidate();
            end
            obj.ConstraintCountTable( ...
                obj.ConstraintCountTable.TrialNumber == trial.Number, :) = [];
            obj.ConstraintCountTable(end+1,:) = ...
                {trial.Number,double(numel(values))};
            if ~isempty(values)
                firstRow=height(obj.ConstraintTable)+1;
                obj.ConstraintTable = [obj.ConstraintTable; table( ...
                    repmat(trial.Number, numel(values), 1), ...
                    (1:numel(values))',string(0:numel(values)-1)',values, ...
                    'VariableNames', obj.ConstraintTable.Properties.VariableNames)];
                for row=firstRow:height(obj.ConstraintTable)
                    obj.ConstraintIndex.append(trial.Number,row);
                end
            end
            trial.setConstraints(values);
        end

        function recordConstraint(obj,trial,name,value)
            arguments
                obj
                trial (1,1) optuna.Trial
                name (1,1) string
                value (1,1) double
            end
            [present,values,names]=obj.constraintRecord(trial.Number);
            if any(names==name)
                return
            end
            if ~present
                obj.ConstraintCountTable(end+1,:)={trial.Number,0};
            end
            index=numel(values)+1;
            obj.ConstraintTable(end+1,:)={trial.Number,index,name,value};
            obj.ConstraintCountTable.Count( ...
                obj.ConstraintCountTable.TrialNumber==trial.Number)=index;
            obj.ConstraintIndex.append(trial.Number,height(obj.ConstraintTable));
        end

        function values = constraintsForTrial(obj, trialNumber)
            [present,values] = obj.constraintRecord(trialNumber);
            if ~present
                values = zeros(1,0);
            end
        end

        function [present, values, names] = constraintRecord(obj, trialNumber)
            countRows = obj.ConstraintCountTable.TrialNumber == trialNumber;
            if sum(countRows) > 1
                error("optuna:ConstraintShape", ...
                    "Trial %d has duplicate constraint-count records.",trialNumber);
            end
            present = any(countRows);
            if ~present
                values = zeros(1,0);
                names = strings(1,0);
                return
            end
            count = obj.ConstraintCountTable.Count(countRows);
            if ~isscalar(count) || ~isfinite(count) || count < 0 || ...
                    count ~= floor(count)
                error("optuna:ConstraintShape", ...
                    "Trial %d has an invalid constraint count.",trialNumber);
            end
            rows=obj.ConstraintIndex.lookup( ...
                obj.ConstraintTable.TrialNumber,trialNumber);
            selected=sortrows(obj.ConstraintTable(rows,:),"ConstraintIndex");
            expectedIndices = (1:count)';
            if height(selected) ~= count || ...
                    ~isequal(selected.ConstraintIndex,expectedIndices)
                error("optuna:ConstraintShape", ...
                    "Trial %d has an incomplete constraint vector.",trialNumber);
            end
            values = reshape(selected.Value,1,[]);
            names = reshape(string(selected.Name),1,[]);
            if numel(unique(names))~=numel(names)
                error("optuna:ConstraintShape", ...
                    "Trial %d has duplicate constraint names.",trialNumber);
            end
            if any(isnan(values))
                error("optuna:Constraints", ...
                    "Trial %d has NaN constraint values.",trialNumber);
            end
        end

        function result = hasConstraintRecords(obj)
            % Optuna 5 regards an empty/missing constraint dictionary as
            % unconstrained. Only a named value activates constrained
            % optimization.
            result = ~isempty(obj.ConstraintCountTable) && ...
                any(obj.ConstraintCountTable.Count > 0);
        end

        function persistPendingRelativeProposals(obj,number)
            proposals=obj.PendingRelativeProposals;
            obj.recordSamplerState("GPSampler","pending-relative-proposals/1",number,0, ...
                struct("Numbers",cell2mat(keys(proposals)),"Proposals",{values(proposals)}));
        end

        function removePendingRelativeProposal(obj,number)
            if ~isempty(obj.PendingRelativeProposals) && isKey(obj.PendingRelativeProposals,number)
                remove(obj.PendingRelativeProposals,number);
                obj.persistPendingRelativeProposals(number);
            end
        end

        function finishTrial(obj, trial, state, value, message, notify)
            if nargin<6
                notify=true;
            end
            obj.ensureTrialOwnership(trial);
            rows = obj.trialRow(trial.Number);
            if numel(rows) ~= 1
                error("optuna:UnknownTrial", ...
                    "Trial %d does not identify exactly one row in this study.", ...
                    trial.Number);
            end
            storedState = obj.TrialStateData(rows);
            if trial.State ~= "RUNNING" || storedState ~= "RUNNING"
                if trial.State ~= "RUNNING"
                    finishedState = trial.State;
                else
                    finishedState = storedState;
                end
                error("optuna:TrialState", "Trial %d is already %s.", ...
                    trial.Number, finishedState);
            end
            endTime = now; %#ok<TNOW1> hot-path serial timestamp
            trial.markFinished(state, value, endTime, message);
            elapsed = (endTime-trial.startTimeSerial())*86400;
            objectiveRows=obj.ObjectiveIndex.lookup( ...
                obj.ObjectiveTrialNumberData,trial.Number);
            if ~isempty(objectiveRows)
                obj.ObjectiveTrialNumberData(objectiveRows)=[];
                obj.ObjectiveIndexData(objectiveRows)=[];
                obj.ObjectiveValueData(objectiveRows)=[];
                obj.ObjectiveIndex.invalidate();
            end
            if state == "COMPLETE"
                values = reshape(double(value),[],1);
                count=numel(values);
                newRows=numel(obj.ObjectiveTrialNumberData)+(1:count);
                obj.ObjectiveTrialNumberData(newRows,1)=trial.Number;
                obj.ObjectiveIndexData(newRows,1)=(1:count)';
                obj.ObjectiveValueData(newRows,1)=values;
                for objectiveRow=newRows
                    obj.ObjectiveIndex.append(trial.Number,objectiveRow);
                end
            end
            obj.ObjectiveTableDirty=true;
            obj.TrialStateData(rows)=state;
            obj.TrialStateCounts=obj.TrialStateCounts+ ...
                double(state==["COMPLETE","PRUNED","RUNNING","WAITING"])-[0,0,1,0];
            obj.TrialValueData(rows)=value(1);
            obj.TrialEndTimeData(rows)=endTime;
            obj.TrialDurationData(rows)=elapsed;
            obj.TrialErrorData(rows)=message;
            obj.TrialParamsData{rows}=trial.Params;
            obj.TrialIntermediateData{rows}=trial.IntermediateValues;
            obj.TrialTableDirty=true;
            obj.removePendingRelativeProposal(trial.Number);
            obj.FinishedSinceSave = obj.FinishedSinceSave + 1;
            if ~notify
                % A failed ask must not call a sampler that did not finish
                % preparing the trial, or invoke the failing callback again.
                return
            end
            if obj.SamplerHasAfterTrial
                try
                    obj.Sampler.afterTrial(obj, trial);
                catch exception
                    % Optuna commits the requested trial state in a finally
                    % block even when sampler post-processing raises.
                    obj.checkpointFinishedTrials();
                    rethrow(exception)
                end
            end

            obj.checkpointFinishedTrials();
            if ~isempty(obj.ProgressFcn)
                obj.reportProgress("TRIAL_FINISHED", trial);
            end
        end

        function updateTrialSnapshot(obj, trial)
            rows = obj.trialRow(trial.Number);
            obj.TrialParamsData{rows}=trial.Params;
            obj.TrialIntermediateData{rows}=trial.IntermediateValues;
            obj.TrialTableDirty=true;
        end

        function checkpointFinishedTrials(obj)
            if obj.FinishedSinceSave >= obj.SaveEvery
                obj.flushAutoSave();
            end
        end

        function persist(obj)
            if obj.AutoSave && strlength(obj.StoragePath) > 0
                obj.save();
            end
        end

        function reportProgress(obj, eventName, trial)
            if isempty(obj.ProgressFcn)
                return;
            end
            snapshot = struct( ...
                "event", string(eventName), ...
                "trial_number", trial.Number, ...
                "trial_state", trial.State, ...
                "trial_value", trial.Value, ...
                "trial_table", obj.TrialTable, ...
                "param_table", obj.ParamTable, ...
                "pareto_front", obj.paretoFront());
            if isscalar(obj.Directions)
                try
                    snapshot.best_trial = obj.bestTrial();
                catch exception
                    if string(exception.identifier) ~= ...
                            "optuna:NoFeasibleTrial"
                        rethrow(exception)
                    end
                    snapshot.best_trial = obj.TrialTable([],:);
                end
            else
                snapshot.best_trial = obj.TrialTable([],:);
            end
            obj.ProgressFcn(snapshot);
        end

        function skip = skipFinishedTrial(obj, trial, skipIfFinished)
            obj.ensureTrialOwnership(trial);
            rows = obj.trialRow(trial.Number);
            if numel(rows) ~= 1
                error("optuna:UnknownTrial", ...
                    "Trial %d does not identify exactly one row in this study.", ...
                    trial.Number);
            end
            storedState = obj.TrialStateData(rows);
            finished = trial.State ~= "RUNNING" || storedState ~= "RUNNING";
            skip = finished && skipIfFinished;
            if finished && ~skip
                if trial.State ~= "RUNNING"
                    finishedState = trial.State;
                else
                    finishedState = storedState;
                end
                error("optuna:TrialState", ...
                    "Trial %d is already %s.", trial.Number, finishedState);
            end
        end

        function [feasible, constrained] = feasibleTrials(obj, trialNumbers)
            % Optuna 5 exposes a dictionary per trial. Missing storage rows
            % materialize as an empty dictionary and are therefore feasible.
            trialNumbers = reshape(double(trialNumbers), [], 1);
            constrained = obj.hasConstraintRecords();
            feasible = true(size(trialNumbers));
            if ~constrained
                return
            end
            for index = 1:numel(trialNumbers)
                [present,values] = obj.constraintRecord(trialNumbers(index));
                feasible(index) = ~present || all(values <= 0);
            end
        end

        function result = emptyParetoFront(~)
            result = table('Size',[0,3], ...
                'VariableTypes',{'double','cell','cell'}, ...
                'VariableNames',{'TrialNumber','Values','Params'});
        end

        function path = backupStoragePath(obj)
            path = obj.StoragePath + ".bak";
        end

        function data = readStudyData(obj, path)
            data = optuna.Study.readStorageFile(path);
            if string(data.Schema) ~= obj.StorageSchema || ...
                    data.Version ~= obj.StorageVersion
                error("optuna:StorageVersion", ...
                    "Storage '%s' has unsupported StudyData schema/version.", ...
                    path);
            end
            trials=data.TrialTable;
            observations=data.TrialIntermediateSnapshots;
            if ~isdatetime(observations.Timestamp) || ...
                    numel(unique(trials.TrialNumber))~=height(trials) || ...
                    any(~ismember(observations.TrialNumber,trials.TrialNumber))
                error("optuna:StorageFormat", ...
                    "Storage '%s' has invalid normalized intermediate observations.",path);
            end
        end

        function cleanup = lockStorage(~, path, readOnlyFallback)
            % The OS releases the lock when the process exits. Keep the
            % sidecar in place so contenders always lock the same file.
            if nargin < 3
                readOnlyFallback = false;
            end
            try
                file = java.io.RandomAccessFile(char(path + ".lock"), 'rw');
            catch exception
                if readOnlyFallback && isa(exception,'matlab.exception.JavaException') && ...
                        isa(exception.ExceptionObject,'java.io.FileNotFoundException')
                    cleanup = [];
                    return
                end
                error("optuna:Storage", ...
                    "Cannot open the lock for '%s'. Saving requires a writable folder and lock file: %s", ...
                    path,exception.message);
            end
            cleanup = onCleanup(@() file.close());
            channel = file.getChannel();
            if isempty(channel.tryLock())
                error("optuna:StorageConflict", "Study storage '%s' is locked.", path);
            end
        end

        function fingerprint = storageFingerprint(~, path)
            fingerprint = "";
            if ~isfile(path)
                return
            end
            file = fopen(path, 'rb');
            if file < 0
                error("optuna:Storage", "Cannot read study storage '%s'.", path);
            end
            cleanup = onCleanup(@() fclose(file));
            digest = java.security.MessageDigest.getInstance('SHA-256');
            info = dir(path);
            remaining = info.bytes;
            while remaining > 0
                count = min(remaining, 1024 * 1024);
                bytes = fread(file, count, '*uint8');
                if numel(bytes) ~= count
                    error("optuna:Storage", "Cannot read study storage '%s'.", path);
                end
                digest.update(typecast(bytes(:),'int8'));
                remaining = remaining - count;
            end
            fingerprint = string(reshape(dec2hex(typecast(digest.digest(),'uint8'),2).',1,[]));
        end

        function replaceStorageFile(obj, temporaryPath, targetPath, backupPath)
            if isfile(targetPath) && ~isfile(backupPath)
                try
                    obj.readStudyData(targetPath);
                    obj.copyValidStudyFile(targetPath, backupPath);
                catch
                    % Do not seed the backup from a damaged primary.
                end
            end
            obj.atomicMoveFile(temporaryPath, targetPath);
        end

        function copyValidStudyFile(obj, sourcePath, targetPath)
            folder = string(fileparts(targetPath));
            temporaryPath = string(tempname(folder)) + ".h5";
            cleanup = onCleanup(@() obj.removeTemporaryFile(temporaryPath));
            [copied, message, messageId] = copyfile( ...
                sourcePath, temporaryPath, "f");
            if ~copied
                error("optuna:StorageBackup", ...
                    "Unable to create storage backup (%s): %s", ...
                    messageId, message);
            end
            obj.readStudyData(temporaryPath);
            obj.atomicMoveFile(temporaryPath, targetPath);
            clear cleanup
        end

        function atomicMoveFile(~, sourcePath, targetPath)
            % Java NIO requests a same-filesystem atomic replace. movefile
            % remains a compatibility fallback for no-JVM deployments.
            try
                emptyStrings = javaArray('java.lang.String', 0);
                source = javaMethod('get', 'java.nio.file.Paths', ...
                    char(sourcePath), emptyStrings);
                target = javaMethod('get', 'java.nio.file.Paths', ...
                    char(targetPath), emptyStrings);
                options = javaArray('java.nio.file.CopyOption', 2);
                options(1) = javaMethod('valueOf', ...
                    'java.nio.file.StandardCopyOption', 'ATOMIC_MOVE');
                options(2) = javaMethod('valueOf', ...
                    'java.nio.file.StandardCopyOption', 'REPLACE_EXISTING');
                javaMethod('move', 'java.nio.file.Files', ...
                    source, target, options);
            catch javaFailure
                [moved, message, messageId] = movefile( ...
                    sourcePath, targetPath, "f");
                if ~moved
                    storageFailure = MException( ...
                        "optuna:StorageReplace", ...
                        "Unable to replace study storage (%s): %s", ...
                        messageId, message);
                    storageFailure = addCause(storageFailure, javaFailure);
                    throw(storageFailure)
                end
            end
        end

        function removeTemporaryFile(~, path)
            if isfile(path)
                try
                    delete(path);
                catch
                    % Cleanup must not hide the original persistence error.
                end
            end
        end

        function ensureTrialOwnership(obj, trial)
            if ~isequal(trial.Study, obj)
                error("optuna:StudyMismatch", ...
                    "Trial %d belongs to a different study.", trial.Number);
            end
        end

        function recordFixedParameters(obj,number,names,values)
            pairs=strings(numel(names),1);
            for index=1:numel(names)
                pairs(index)=string(jsonencode(names(index)))+":"+ ...
                    string(jsonencode(values{index}));
            end
            encoded="{"+join(pairs(:).',",")+"}";
            if isempty(pairs), encoded="{}"; end
            obj.SystemAttrTable(end+1,:)={number,"fixed_params",encoded};
            obj.SystemAttrIndex.append(number,height(obj.SystemAttrTable));
        end

        function result=containsParameterSet(obj,names,values)
            result=false;
            [targetNames,order]=sort(names(:));
            targetValues=values(order);
            for index=1:numel(obj.TrialNumberData)
                number=obj.TrialNumberData(index);
                if obj.TrialStateData(index)=="WAITING"
                    rows=obj.QueueParamTable.TrialNumber==number;
                    candidateNames=obj.QueueParamTable.Name(rows);
                    candidateValues=obj.QueueParamTable.Value(rows);
                else
                    rows=obj.ParamIndex.lookup(obj.ParamTrialNumberData,number);
                    candidateNames=obj.ParamNameData(rows);
                    keys=optuna.Trial.claimKeys(candidateNames);
                    params=obj.TrialParamsData{index};
                    candidateValues=arrayfun(@(key)params.(key),keys(:), ...
                        UniformOutput=false);
                end
                [candidateNames,order]=sort(candidateNames(:));
                if isequal(candidateNames,targetNames) && ...
                        isequaln(candidateValues(order),targetValues)
                    result=true;
                    return
                end
            end
        end

        function callbacks=normalizeCallbacks(~,value)
            if isempty(value)
                callbacks=cell(1,0);
            elseif isa(value,"function_handle")
                callbacks={value};
            elseif iscell(value) && all(cellfun( ...
                    @(item)isa(item,"function_handle"),value))
                callbacks=reshape(value,1,[]);
            else
                error("optuna:Callbacks", ...
                    "Callbacks must be a function handle or cell array of handles.");
            end
        end

        function finishOptimize(obj)
            obj.InOptimize=false;
            obj.StopRequested=false;
            obj.flushAutoSave();
        end

        function [attrs,names]=attributesForTrial(~,source,trialNumber,index)
            attrs=struct();
            names=struct();
            if nargin<4 || isempty(index)
                rows=find(source.TrialNumber==trialNumber)';
            else
                rows=reshape(index.lookup( ...
                    source.TrialNumber,trialNumber),1,[]);
            end
            keys=optuna.Trial.claimKeys(source.Name(rows));
            names=cell2struct(cellstr(reshape(source.Name(rows),[],1)),cellstr(keys(:)),1);
            for index=1:numel(rows)
                row=rows(index);
                attrs.(keys(index))= ...
                    jsondecode(source.ValueJSON(row));
            end
        end

        function appendImportedParameter(obj,number,name,value,distribution)
            if ~optuna.internal.DistributionCodec.isSpec(distribution)
                error("optuna:AddTrialDistribution", ...
                    "Imported distribution for '%s' is invalid.",name);
            end
            distribution=optuna.internal.DistributionCodec.normalize( ...
                distribution);
            numeric=NaN;
            textValue="";
            if isnumeric(value) && isscalar(value)
                numeric=double(value);
            else
                textValue=string(jsonencode(value));
            end
            row=numel(obj.ParamTrialNumberData)+1;
            obj.ParamTrialNumberData(row,1)=number;
            obj.ParamNameData(row,1)=name;
            if row==1
                obj.ParamSingleName=name;
            elseif name~=obj.ParamSingleName
                obj.ParamHasMultipleNames=true;
            end
            obj.ParamKindData(row,1)=string(distribution.kind);
            obj.ParamValueNumericData(row,1)=numeric;
            obj.ParamValueTextData(row,1)=textValue;
            obj.ParamDistributionData(row,1)= ...
                optuna.internal.DistributionCodec.encode(distribution);
            obj.ParamIndex.append(number,row);
            obj.ParamTableDirty=true;
        end

        function target=appendImportedAttributes( ...
                ~,target,number,attrs,originalNames,source)
            names=string(fieldnames(attrs));
            for name=reshape(names,1,[])
                storedName=name;
                if isfield(originalNames,name)
                    storedName=string(originalNames.(name));
                end
                [~,encoded]=optuna.Study.encodeAttribute(name,attrs.(name),source);
                target(end+1,:)={number,storedName,encoded}; %#ok<AGROW>
            end
        end
    end

    methods (Static, Hidden)
        function registry=studyAttributeNames(attrs,source)
            registry=struct();
            for field=reshape(string(fieldnames(attrs)),1,[])
                registry.(field)=field;
                if isfield(source,field)
                    registry.(field)=source.(field).Name;
                end
            end
        end

        function [key,source]=claimStudyAttribute(attrs,source,name,value)
            registry=optuna.Study.studyAttributeNames(attrs,source);
            key=optuna.Trial.claimKey(registry,name);
            if ~isfield(source,key) && string(key)~=name
                source.(key)=struct("Name",name,"JSON",string(jsonencode(value)));
            end
        end

        function valid=validAttributeSource(source)
            valid=false;
            if ~isstruct(source) || ~isscalar(source) || ...
                    ~isequal(sort(string(fieldnames(source))),["System";"User"])
                return
            end
            for group=["User","System"]
                records=source.(group);
                if ~isstruct(records) || ~isscalar(records)
                    return
                end
                for key=reshape(string(fieldnames(records)),1,[])
                    record=records.(key);
                    if ~isstruct(record) || ~isscalar(record) || ...
                            ~isequal(sort(string(fieldnames(record))),["JSON";"Name"])
                        return
                    end
                    try
                        jsondecode(record.JSON);
                    catch
                        return
                    end
                    if ~(ischar(record.Name) || (isstring(record.Name) && isscalar(record.Name)))
                        return
                    end
                end
            end
            valid=true;
        end

        function [name,encoded]=encodeAttribute(key,value,source)
            name=key;
            if isfield(source,key)
                original=source.(key);
                name=string(original.Name);
                if isequaln(value,jsondecode(original.JSON))
                    encoded=string(original.JSON);
                    return
                end
            end
            try
                encoded=string(jsonencode(value));
            catch exception
                error("optuna:Storage","Cannot encode attribute '%s': %s",name,exception.message);
            end
        end

        function path = canonicalStoragePath(path)
            file = java.io.File(char(path));
            if ~file.isAbsolute()
                file = java.io.File(char(fullfile(pwd,path)));
            end
            path = string(file.getCanonicalPath());
        end

        function requireHdf5Path(path)
            % Study storage is HDF5 only; refuse other extensions loudly.
            path = string(path);
            if strlength(path) > 0 && ~endsWith(lower(path), ".h5")
                error("optuna:StorageFormat", ...
                    "Study storage '%s' must be an HDF5 file ending in .h5.", ...
                    path);
            end
        end

        function writeStorageFile(path, StudyData)
            %WRITESTORAGEFILE Write StudyData as typed HDF5 (no MAT bytes).
            %   Layout: root attributes schema/schema_version/encoding and
            %   one typed tree group /StudyData (field order kept). Group
            %   attributes "index_base:<Table>.<Column>" and
            %   "units:<Table>.<Column>" document conventions: TrialNumber is
            %   zero based (Optuna numbering), ObjectiveIndex and
            %   ConstraintIndex are one based, Duration_s is in seconds.
            fields = string(fieldnames(StudyData)).';
            if ~isequal(fields, optuna.Study.StorageFields)
                error("optuna:StorageFormat", ...
                    "StudyData fields do not match schema version %d.", ...
                    optuna.Study.StorageVersion);
            end
            fid = optuna.internal.TypedHdf5.createFile(path, ...
                optuna.Study.StorageSchema, ...
                optuna.Study.StorageVersion);
            closer = onCleanup(@() H5F.close(fid));
            optuna.internal.TypedHdf5.writeTree(fid, "StudyData", StudyData);
            tables = string(fieldnames(optuna.Study.StorageColumns)).';
            for tableName = tables
                for column = string(StudyData.(tableName).Properties.VariableNames)
                    key = tableName + "." + column;
                    switch column
                        case "TrialNumber"
                            optuna.internal.TypedHdf5.writeAttribute( ...
                                fid, "StudyData", "index_base:" + key, 0);
                        case {'ObjectiveIndex','ConstraintIndex'}
                            optuna.internal.TypedHdf5.writeAttribute( ...
                                fid, "StudyData", "index_base:" + key, 1);
                        case "Duration_s"
                            optuna.internal.TypedHdf5.writeAttribute( ...
                                fid, "StudyData", "units:" + key, "s");
                    end
                end
            end
        end

        function data = readStorageFile(path)
            %READSTORAGEFILE Read and contract-check one HDF5 StudyData.
            path = string(path);
            fid = optuna.internal.TypedHdf5.openFile(path, ...
                optuna.Study.StorageSchema, ...
                optuna.Study.StorageVersion);
            closer = onCleanup(@() H5F.close(fid));
            try
                data = optuna.internal.TypedHdf5.readTree(fid, "StudyData");
            catch exception
                failure = MException("optuna:StorageFormat", ...
                    "Storage '%s' has invalid typed StudyData: %s", ...
                    path, exception.message);
                throw(addCause(failure, exception))
            end
            if ~isstruct(data) || ~isscalar(data) || ~isequal( ...
                    string(fieldnames(data)).', optuna.Study.StorageFields)
                error("optuna:StorageFormat", ...
                    "Storage '%s' StudyData fields do not match the schema.", ...
                    path);
            end
            columns = optuna.Study.StorageColumns;
            for tableName = string(fieldnames(columns)).'
                value = data.(tableName);
                if ~istable(value) || ~isequal( ...
                        string(value.Properties.VariableNames), ...
                        columns.(tableName))
                    error("optuna:StorageFormat", ...
                        "Storage '%s' table %s does not match the schema.", ...
                        path, tableName);
                end
            end
            if ~isstring(data.Schema) || ~isscalar(data.Schema) || ...
                    ~isa(data.Version, "double") || ~isscalar(data.Version) || ...
                    ~isstring(data.Name) || ~isscalar(data.Name) || ...
                    ~isstring(data.Directions) || ~isstring(data.MetricNames) || ...
                    ~isa(data.NextTrialNumber, "double") || ...
                    ~isscalar(data.NextTrialNumber) || ...
                    ~isstruct(data.UserAttrs) || ~isstruct(data.SystemAttrs)
                error("optuna:StorageFormat", ...
                    "Storage '%s' StudyData scalar fields have invalid types.", ...
                    path);
            end
        end
    end
end
