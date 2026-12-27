classdef GPSampler < optuna.BaseSampler
    %GPSAMPLER Matérn-5/2 ARD Bayesian optimization for CAE objectives.
    %   Supports mixed stable search spaces, single-objective expected
    %   improvement, multi-objective expected hypervolume improvement,
    %   soft constraints c<=0, and pending-trial conditional acquisition. The hot loop is
    %   MATLAB-native and does not require Statistics or Optimization Toolbox.

    properties (SetAccess=private)
        Seed (1,1) double = 0
        NStartupTrials (1,1) double = 10
        DeterministicObjective (1,1) logical = false
        Backend (1,1) string = "matlab-native"
        CandidateCount (1,1) double = 2048
        LocalSearchCount (1,1) double = 10
        MonteCarloSamples (1,1) double = 128
        ConstraintsFcn = []
        Stream
    end

    properties (Access=private)
        IndependentSampler
        AttachedStudy = []
        Restored (1,1) logical = false
        ObjectiveTheta cell = cell(0,1)
        ConstraintTheta cell = cell(0,1)
    end

    properties (Transient, Access=private)
        PythonOptuna = []
        PythonStudy = []
        PythonTrial = []
        PythonTrialNumber (1,1) double = NaN
    end

    properties (Constant, Access=private)
        StateSchema = "optuna.gp-sampler-state.v2"
        SamplerName = "gp"
    end

    methods
        function obj=GPSampler(options)
            arguments
                options.Seed double = double.empty(1,0)
                options.NStartupTrials (1,1) double ...
                    {mustBeInteger,mustBeNonnegative} = 10
                options.DeterministicObjective (1,1) logical = false
                options.Backend (1,1) string = "matlab-native"
                options.CandidateCount (1,1) double ...
                    {mustBeInteger,mustBePositive} = 2048
                options.LocalSearchCount (1,1) double ...
                    {mustBeInteger,mustBeNonnegative} = 10
                options.MonteCarloSamples (1,1) double ...
                    {mustBeInteger,mustBePositive} = 128
                options.ConstraintsFcn = []
            end
            if options.CandidateCount<16
                error("optuna:GPCandidates", ...
                    "CandidateCount must be at least 16.");
            end
            if ~isempty(options.ConstraintsFcn) && ...
                    ~isa(options.ConstraintsFcn,"function_handle")
                error("optuna:GPConstraints", ...
                    "ConstraintsFcn must be a function handle.");
            end
            if ~isempty(options.ConstraintsFcn)
                warning("optuna:FutureWarning", ...
                    "ConstraintsFcn is deprecated in Optuna 5.0 and will " + ...
                    "be removed in 7.0. Use Trial.set_constraint instead.");
            end
            if ~ismember(options.Backend,["upstream-python","matlab-native"])
                error("optuna:GPBackend", ...
                    "Backend must be 'upstream-python' or 'matlab-native'.");
            end
            obj.Seed=optuna.internal.resolveSeed(options.Seed);
            obj.NStartupTrials=double(options.NStartupTrials);
            obj.DeterministicObjective=options.DeterministicObjective;
            obj.Backend=options.Backend;
            obj.CandidateCount=double(options.CandidateCount);
            obj.LocalSearchCount=double(options.LocalSearchCount);
            obj.MonteCarloSamples=double(options.MonteCarloSamples);
            obj.ConstraintsFcn=options.ConstraintsFcn;
            obj.Stream=optuna.internal.NumpyRandomState(obj.Seed);
            obj.IndependentSampler=optuna.RandomSampler(obj.Seed);
        end

        function reseed_rng(obj)
            freshSeed=optuna.internal.resolveSeed([]);
            obj.Stream=optuna.internal.NumpyRandomState(freshSeed);
            obj.IndependentSampler.reseed_rng();
            if ~isempty(obj.PythonStudy)
                obj.PythonStudy.sampler.reseed_rng();
            end
        end

        function searchSpace=inferRelativeSearchSpace(~,study,trial) %#ok<INUSD>
            searchSpace=optuna.internal.IntersectionSearchSpace. ...
                calculate(study,IncludePruned=false);
        end

        function searchSpace=infer_relative_search_space(obj,study,trial)
            if nargin<3, trial=[]; end
            searchSpace=obj.inferRelativeSearchSpace(study,trial);
        end

        function before_trial(obj,study,trial)
            % Upstream's public hook delegates only to its independent
            % sampler. Python-study mirroring belongs to MATLAB's internal
            % ask lifecycle in beforeTrial, not to this public hook.
            obj.IndependentSampler.before_trial(study,trial);
        end

        function after_trial(obj,study,trial,state,values)
            if ~isempty(obj.ConstraintsFcn) && ...
                    state==optuna.TrialState.COMPLETE
                study.recordConstraints(trial,obj.ConstraintsFcn(trial));
            end
            obj.IndependentSampler.after_trial( ...
                study,trial,state,values);
        end

        function beforeTrial(obj,study,trial)
            obj.attach(study);
            if obj.Backend=="upstream-python"
                obj.preparePythonTrial(study,trial);
                trial.setInternalAttribute("gp_sampling_mode","upstream_optuna_5_0_0");
                trial.setInternalAttribute("gp_backend","upstream-python");
                return
            end
            obj.IndependentSampler.beforeTrial(study,trial);
            completed=sum(study.TrialTable.State=="COMPLETE");
            if completed<obj.NStartupTrials
                trial.setInternalAttribute("gp_sampling_mode","startup_random");
                obj.recordState(study,trial.Number);
                return
            end
            searchSpace=obj.inferRelativeSearchSpace(study,trial);
            if isempty(searchSpace)
                trial.setInternalAttribute("gp_sampling_mode", ...
                    "independent_dynamic_space");
                obj.recordState(study,trial.Number);
                return
            end
            [observations,objectives,numbers,pending]=obj.observations(study,searchSpace,trial.Number);
            finished=~pending;
            if sum(finished)<obj.NStartupTrials || ...
                    size(objectives,1)<obj.NStartupTrials
                trial.setInternalAttribute("gp_sampling_mode","startup_random");
                obj.recordState(study,trial.Number);
                return
            end
            values=obj.sampleRelative(study,searchSpace,observations, ...
                objectives,numbers,pending);
            trial.setRelativeParameters(searchSpace,values,"gp");
            study.recordPendingRelativeProposal(trial.Number,[searchSpace.name],values);
            if isscalar(study.Directions)
                acquisition="expected_improvement";
            else
                acquisition="expected_hypervolume_improvement";
            end
            trial.setInternalAttribute("gp_sampling_mode","matern52");
            trial.setInternalAttribute("gp_acquisition",acquisition);
            trial.setInternalAttribute("gp_pending_count",sum(pending));
            obj.recordState(study,trial.Number);
        end

        function value=sampleFloat(obj,study,trial,name,low,high,options)
            if obj.Backend=="upstream-python" && ...
                    ~isempty(obj.PythonTrial) && ...
                    obj.PythonTrialNumber==trial.Number
                obj.ensurePythonTrial(trial);
                arguments={"log",logical(options.Log)};
                if isfinite(options.Step)
                    arguments=[arguments,{"step",double(options.Step)}];
                end
                value=double(obj.PythonTrial.suggest_float( ...
                    char(name),double(low),double(high),pyargs(arguments{:})));
                return
            end
            value=obj.IndependentSampler.sampleFloat( ...
                study,trial,name,low,high,options);
        end

        function value=sampleInteger(obj,study,trial,name,low,high)
            if obj.Backend=="upstream-python"
                value=obj.sampleIntegerDetailed( ...
                    study,trial,name,low,high,1,false);
                return
            end
            value=obj.IndependentSampler.sampleInteger( ...
                study,trial,name,low,high);
        end

        function value=sampleIntegerDetailed(obj,study,trial,name,low,high,step,logScale)
            if obj.Backend~="upstream-python" || isempty(obj.PythonTrial) || ...
                    obj.PythonTrialNumber~=trial.Number
                if ~logScale && step==1
                    value=obj.IndependentSampler.sampleInteger( ...
                        study,trial,name,low,high);
                else
                    value=obj.IndependentSampler.sampleFloat( ...
                        study,trial,name,low,high, ...
                        struct("Log",logical(logScale),"Step",double(step)));
                    value=low+round((value-low)/step)*step;
                end
                return
            end
            obj.ensurePythonTrial(trial);
            value=double(obj.PythonTrial.suggest_int( ...
                char(name),int64(low),int64(high), ...
                pyargs("step",int64(step),"log",logical(logScale))));
        end

        function value=sampleCategorical(obj,study,trial,name,choices)
            if obj.Backend=="upstream-python" && ...
                    ~isempty(obj.PythonTrial) && ...
                    obj.PythonTrialNumber==trial.Number
                obj.ensurePythonTrial(trial);
                raw=obj.PythonTrial.suggest_categorical( ...
                    char(name),obj.pythonChoices(choices));
                value=obj.matlabChoice(raw);
                return
            end
            value=obj.IndependentSampler.sampleCategorical( ...
                study,trial,name,choices);
        end

        function values=sampleJoint(obj,study,trial,names,lows,highs,options)
            values=zeros(1,numel(names));
            for index=1:numel(names)
                if obj.Backend=="upstream-python"
                    values(index)=obj.sampleFloat( ...
                        study,trial,names(index),lows(index),highs(index), ...
                        struct("Log",options.Log(index),"Step",NaN));
                else
                    values(index)=obj.IndependentSampler.sampleFloat( ...
                        study,trial,names(index),lows(index),highs(index), ...
                        struct("Log",options.Log(index),"Step",NaN));
                end
            end
        end

        function afterTrial(obj,study,trial)
            if obj.Backend=="upstream-python"
                constraintPresent=false;
                constraints=zeros(1,0);
                if trial.State=="COMPLETE" && ~isempty(obj.ConstraintsFcn)
                    [constraintPresent,constraints]= ...
                        study.constraintRecord(trial.Number);
                    if ~constraintPresent
                        constraints=reshape(double(obj.ConstraintsFcn(trial)),1,[]);
                        study.recordConstraints(trial,constraints);
                        constraintPresent=true;
                    end
                end
                obj.finishPythonTrial(trial,constraintPresent,constraints);
                return
            end
            obj.IndependentSampler.afterTrial(study,trial);
            if trial.State=="COMPLETE" && ~isempty(obj.ConstraintsFcn)
                study.recordConstraints(trial,obj.ConstraintsFcn(trial));
            end
            obj.recordState(study,trial.Number);
        end
    end

    methods (Access=private)
        function preparePythonTrial(obj,study,trial)
            if isempty(obj.PythonStudy)
                obj.initializePythonStudy(study);
                obj.replayPythonHistory(study,trial.Number);
            end
            if ~isempty(obj.PythonTrial)
                error("optuna:GPPythonTrial", ...
                    "The previous upstream Python GP trial is still running.");
            end
            obj.PythonTrial=obj.PythonStudy.ask();
            obj.PythonTrialNumber=trial.Number;
        end

        function initializePythonStudy(obj,study)
            environment=pyenv;
            if environment.Status=="NotLoaded"
                try
                    environment=pyenv(ExecutionMode="InProcess");
                catch exception
                    cause=MException("optuna:GPPython", ...
                        "GPSampler Backend='upstream-python' requires the " + ...
                         "configured in-process Python 3.12 environment.");
                    throw(addCause(cause,exception));
                end
            end
            if environment.ExecutionMode~="InProcess" || ...
                    ~startsWith(string(environment.Version),"3.12")
                error("optuna:GPPython", ...
                    "GPSampler Backend='upstream-python' requires " + ...
                     "in-process Python 3.12; pyenv reports %s (%s).", ...
                    string(environment.Version),string(environment.ExecutionMode));
            end
            try
                obj.PythonOptuna=py.importlib.import_module("optuna");
                version=string(py.builtins.getattr( ...
                    obj.PythonOptuna,"__version__"));
                if version~=optuna.version()
                    error("optuna:GPPythonVersion", ...
                        "Expected optuna==%s, found %s.",optuna.version(),version);
                end
                samplerArguments=obj.pythonSamplerArguments();
                sampler=obj.PythonOptuna.samplers.GPSampler( ...
                    pyargs(samplerArguments{:}));
                if isscalar(study.Directions)
                    obj.PythonStudy=obj.PythonOptuna.create_study(pyargs( ...
                        "direction",char(study.Directions),"sampler",sampler));
                else
                    directions=py.list(cellstr(study.Directions));
                    obj.PythonStudy=obj.PythonOptuna.create_study(pyargs( ...
                        "directions",directions,"sampler",sampler));
                end
            catch exception
                if exception.identifier=="optuna:GPPythonVersion"
                    rethrow(exception)
                end
                cause=MException("optuna:GPPython", ...
                    "Could not initialize the pinned Optuna GP " + ...
                     "backend with its NumPy, SciPy, and PyTorch runtime.");
                throw(addCause(cause,exception));
            end
        end

        function ensurePythonTrial(obj,trial)
            if isempty(obj.PythonTrial) || obj.PythonTrialNumber~=trial.Number
                error("optuna:GPPythonTrial", ...
                    "No upstream Python GP trial is active for trial %d.", ...
                    trial.Number);
            end
        end

        function finishPythonTrial(obj,trial,constraintPresent,constraints)
            obj.ensurePythonTrial(trial);
            if nargin<3, constraintPresent=false; end
            if nargin<4, constraints=zeros(1,0); end
            if trial.State=="COMPLETE" && constraintPresent
                obj.setPythonConstraints(obj.PythonTrial,constraints);
            end
            switch trial.State
                case "COMPLETE"
                    values=reshape(double(trial.Values),1,[]);
                    if isscalar(values)
                        obj.PythonStudy.tell(obj.PythonTrial,values);
                    else
                        obj.PythonStudy.tell(obj.PythonTrial, ...
                            py.list(num2cell(values)));
                    end
                case "PRUNED"
                    obj.PythonStudy.tell(obj.PythonTrial,pyargs( ...
                        "state",obj.PythonOptuna.trial.TrialState.PRUNED));
                case "FAIL"
                    obj.PythonStudy.tell(obj.PythonTrial,pyargs( ...
                        "state",obj.PythonOptuna.trial.TrialState.FAIL));
                otherwise
                    error("optuna:GPPythonTrial", ...
                        "Unsupported upstream GP trial state '%s'.",trial.State);
            end
            obj.PythonTrial=[];
            obj.PythonTrialNumber=NaN;
        end

        function pairs=pythonSamplerArguments(obj)
            pairs={ ...
                "seed",int64(obj.Seed), ...
                "n_startup_trials",int64(obj.NStartupTrials), ...
                "deterministic_objective",obj.DeterministicObjective};
            if ~isempty(obj.ConstraintsFcn)
                code=join([ ...
                    "def optuna_matlab_constraints(trial):"; ...
                    "    return trial.user_attrs['__optuna_matlab_constraints']"; ...
                    "result = optuna_matlab_constraints"],newline);
                namespace=py.dict;
                py.builtins.exec(char(code),namespace);
                callback=namespace{char("result")};
                pairs=[pairs,{"constraints_func",callback}];
            end
        end

        function replayPythonHistory(obj,study,beforeTrialNumber)
            try
                obj.replayPythonHistoryExactly(study,beforeTrialNumber);
            catch exception
                if exception.identifier~="optuna:GPPythonReplayMismatch"
                    rethrow(exception)
                end
                % A study created by another sampler has valid observations
                % but cannot reproduce this GP sampler's random draws. Start
                % from a fresh upstream sampler and import those exact frozen
                % trials instead of rejecting a public Optuna study history.
                obj.initializePythonStudy(study);
                obj.importPythonHistory(study,beforeTrialNumber);
            end
        end

        function replayPythonHistoryExactly(obj,study,beforeTrialNumber)
            rows=study.TrialTable.TrialNumber<beforeTrialNumber;
            prior=sortrows(study.TrialTable(rows,:),"TrialNumber");
            for index=1:height(prior)
                number=prior.TrialNumber(index);
                state=prior.State(index);
                if ~ismember(state,["COMPLETE","PRUNED","FAIL"])
                    error("optuna:GPPythonReplay", ...
                        "Cannot replay prior trial %d in state %s.",number,state);
                end
                pythonTrial=obj.PythonStudy.ask();
                if double(pythonTrial.number)~=number
                    error("optuna:GPPythonReplay", ...
                        "Python replay trial number %d does not match MATLAB trial %d.", ...
                        double(pythonTrial.number),number);
                end
                parameterRows=find(study.ParamTable.TrialNumber==number)';
                for row=parameterRows
                    distribution= ...
                        optuna.internal.DistributionCodec.decode( ...
                        study.ParamTable.Kind(row), ...
                        study.ParamTable.Distribution(row));
                    proposed=obj.pythonSuggest( ...
                        pythonTrial,study.ParamTable.Name(row),distribution);
                    recorded=obj.parameterValue(study.ParamTable(row,:));
                    if ~obj.sameParameterValue(proposed,recorded)
                        error("optuna:GPPythonReplayMismatch", ...
                            "Replayed parameter '%s' in trial %d differs from the stored value.", ...
                            study.ParamTable.Name(row),number);
                    end
                end
                intermediate=sortrows(study.IntermediateTable( ...
                    study.IntermediateTable.TrialNumber==number,:),"Step");
                for reportIndex=1:height(intermediate)
                    pythonTrial.report(intermediate.Value(reportIndex), ...
                        int64(intermediate.Step(reportIndex)));
                end
                [constraintPresent,constraints]=study.constraintRecord(number);
                if state=="COMPLETE" && constraintPresent && ...
                        ~isempty(obj.ConstraintsFcn)
                    obj.setPythonConstraints(pythonTrial,constraints);
                end
                obj.tellPythonReplay(study,pythonTrial,number,state);
            end
        end

        function importPythonHistory(obj,study,beforeTrialNumber)
            rows=study.TrialTable.TrialNumber<beforeTrialNumber;
            prior=sortrows(study.TrialTable(rows,:),"TrialNumber");
            for index=1:height(prior)
                number=prior.TrialNumber(index);
                state=prior.State(index);
                if ~ismember(state,["COMPLETE","PRUNED","FAIL"])
                    error("optuna:GPPythonReplay", ...
                        "Cannot replay prior trial %d in state %s.",number,state);
                end
                params=py.dict;
                distributions=py.dict;
                parameterRows=find(study.ParamTable.TrialNumber==number)';
                for row=parameterRows
                    name=char(study.ParamTable.Name(row));
                    distribution= ...
                        optuna.internal.DistributionCodec.decode( ...
                        study.ParamTable.Kind(row), ...
                        study.ParamTable.Distribution(row));
                    recorded=obj.parameterValue(study.ParamTable(row,:));
                    params{name}=obj.pythonValue(recorded);
                    distributions{name}=obj.pythonDistribution(distribution);
                end
                intermediate=sortrows(study.IntermediateTable( ...
                    study.IntermediateTable.TrialNumber==number,:),"Step");
                intermediateValues=py.dict;
                for reportIndex=1:height(intermediate)
                    intermediateValues{int64(intermediate.Step(reportIndex))}= ...
                        intermediate.Value(reportIndex);
                end
                userAttrs=obj.pythonAttributes( ...
                    study.UserAttrTable,number);
                systemAttrs=obj.pythonAttributes( ...
                    study.SystemAttrTable,number);
                [constraintPresent,constraints]=study.constraintRecord(number);
                if state=="COMPLETE" && constraintPresent && ...
                        ~isempty(obj.ConstraintsFcn)
                    userAttrs{char("__optuna_matlab_constraints")}= ...
                        py.list(num2cell(reshape(double(constraints),1,[])));
                end
                pairs={"state",obj.pythonTrialState(state), ...
                    "params",params,"distributions",distributions, ...
                    "user_attrs",userAttrs,"system_attrs",systemAttrs, ...
                    "intermediate_values",intermediateValues};
                objectiveRows=sortrows(study.ObjectiveTable( ...
                    study.ObjectiveTable.TrialNumber==number,:), ...
                    "ObjectiveIndex");
                if ~isempty(objectiveRows)
                    values=reshape(double(objectiveRows.Value),1,[]);
                    if isscalar(values)
                        pairs=[pairs,{"value",values}];
                    else
                        pairs=[pairs,{"values",py.list(num2cell(values))}];
                    end
                end
                frozen=obj.PythonOptuna.trial.create_trial( ...
                    pyargs(pairs{:}));
                obj.PythonStudy.add_trial(frozen);
                imported=obj.PythonStudy.trials{int64(number+1)};
                if double(imported.number)~=number
                    error("optuna:GPPythonReplay", ...
                        "Imported Python trial number %d does not match MATLAB trial %d.", ...
                        double(imported.number),number);
                end
            end
        end

        function result=pythonDistribution(obj,distribution)
            switch distribution.kind
                case "float"
                    pairs={"log",logical(distribution.log)};
                    if isfinite(distribution.step)
                        pairs=[pairs,{"step",distribution.step}];
                    end
                    result=obj.PythonOptuna.distributions.FloatDistribution( ...
                        distribution.low,distribution.high,pyargs(pairs{:}));
                case "integer"
                    result=obj.PythonOptuna.distributions.IntDistribution( ...
                        int64(distribution.low),int64(distribution.high), ...
                        pyargs("log",logical(distribution.log), ...
                        "step",int64(distribution.step)));
                case "categorical"
                    result=obj.PythonOptuna.distributions. ...
                        CategoricalDistribution( ...
                        obj.pythonChoices(distribution.choices));
                otherwise
                    error("optuna:GPPythonReplay", ...
                        "Unsupported stored distribution kind '%s'.", ...
                        distribution.kind);
            end
        end

        function result=pythonAttributes(~,source,number)
            result=py.dict;
            json=py.importlib.import_module("json");
            rows=find(source.TrialNumber==number)';
            for row=rows
                result{char(source.Name(row))}= ...
                    json.loads(char(source.ValueJSON(row)));
            end
        end

        function result=pythonTrialState(obj,state)
            switch state
                case "COMPLETE"
                    result=obj.PythonOptuna.trial.TrialState.COMPLETE;
                case "PRUNED"
                    result=obj.PythonOptuna.trial.TrialState.PRUNED;
                case "FAIL"
                    result=obj.PythonOptuna.trial.TrialState.FAIL;
                otherwise
                    error("optuna:GPPythonReplay", ...
                        "Cannot import trial state '%s'.",state);
            end
        end

        function result=pythonValue(~,value)
            if isstring(value) || ischar(value)
                result=py.builtins.str(char(string(value)));
            elseif islogical(value) && isscalar(value)
                result=py.builtins.bool(value);
            elseif isnumeric(value) && isscalar(value)
                result=py.builtins.float(double(value));
            else
                error("optuna:GPPythonReplay", ...
                    "Only scalar string, logical, and numeric parameters are supported.");
            end
        end

        function value=pythonSuggest(obj,pythonTrial,name,distribution)
            switch distribution.kind
                case "float"
                    args={"log",logical(distribution.log)};
                    if isfinite(distribution.step)
                        args=[args,{"step",double(distribution.step)}];
                    end
                    value=double(pythonTrial.suggest_float( ...
                        char(name),distribution.low,distribution.high, ...
                        pyargs(args{:})));
                case "integer"
                    value=double(pythonTrial.suggest_int( ...
                        char(name),int64(distribution.low), ...
                        int64(distribution.high),pyargs( ...
                        "step",int64(distribution.step), ...
                        "log",logical(distribution.log))));
                case "categorical"
                    value=obj.matlabChoice(pythonTrial.suggest_categorical( ...
                        char(name),obj.pythonChoices(distribution.choices)));
                otherwise
                    error("optuna:GPPythonReplay", ...
                        "Unsupported stored distribution kind '%s'.", ...
                        distribution.kind);
            end
        end

        function value=parameterValue(~,row)
            if ~isnan(row.ValueNumeric)
                value=row.ValueNumeric;
            else
                value=jsondecode(row.ValueText);
            end
        end

        function result=sameParameterValue(~,left,right)
            if isnumeric(left) && isnumeric(right) && ...
                    isscalar(left) && isscalar(right)
                result=isequaln(double(left),double(right));
            else
                result=optuna.internal.DistributionCodec. ...
                    choiceToken(left)== ...
                    optuna.internal.DistributionCodec.choiceToken(right);
            end
        end

        function setPythonConstraints(~,pythonTrial,constraints)
            pythonTrial.set_user_attr(char("__optuna_matlab_constraints"), ...
                py.list(num2cell(reshape(double(constraints),1,[]))));
        end

        function tellPythonReplay(obj,study,pythonTrial,number,state)
            switch state
                case "COMPLETE"
                    rows=study.ObjectiveTable.TrialNumber==number;
                    values=sortrows(study.ObjectiveTable(rows,:), ...
                        "ObjectiveIndex").Value;
                    values=reshape(double(values),1,[]);
                    if isscalar(values)
                        obj.PythonStudy.tell(pythonTrial,values);
                    else
                        obj.PythonStudy.tell(pythonTrial,py.list(num2cell(values)));
                    end
                case "PRUNED"
                    obj.PythonStudy.tell(pythonTrial,pyargs( ...
                        "state",obj.PythonOptuna.trial.TrialState.PRUNED));
                case "FAIL"
                    obj.PythonStudy.tell(pythonTrial,pyargs( ...
                        "state",obj.PythonOptuna.trial.TrialState.FAIL));
            end
        end

        function result=pythonChoices(~,choices)
            count=numel(choices);
            items=cell(1,count);
            for index=1:count
                if iscell(choices)
                    item=choices{index};
                else
                    item=choices(index);
                end
                if isstring(item) || ischar(item)
                    items{index}=py.str(char(string(item)));
                elseif islogical(item)
                    items{index}=py.bool(logical(item));
                elseif isnumeric(item) && isscalar(item)
                    items{index}=py.float(double(item));
                else
                    error("optuna:GPChoices", ...
                        "The upstream GP backend supports scalar string, logical, and numeric choices.");
                end
            end
            result=py.list(items);
        end

        function value=matlabChoice(~,raw)
            if isa(raw,"py.str")
                value=string(raw);
            elseif isa(raw,"py.bool")
                value=logical(raw);
            elseif isa(raw,"py.int") || isa(raw,"py.float")
                value=double(raw);
            else
                error("optuna:GPChoices", ...
                    "Optuna returned an unsupported categorical choice type '%s'.", ...
                    string(class(raw)));
            end
        end

        function values=sampleRelative(obj,study,searchSpace,observations, ...
                objectives,trialNumbers,pending)
            finished=~pending;
            x=observations(finished,:);
            signs=ones(1,size(objectives,2));
            signs(string(study.Directions)=="minimize")=-1;
            y=objectives(finished,:).*signs;
            categorical=obj.categoricalMask(searchSpace);
            objectiveModels=cell(1,size(y,2));
            if numel(obj.ObjectiveTheta)~=size(y,2)
                obj.ObjectiveTheta=cell(size(y,2),1);
            end
            for objective=1:size(y,2)
                [objectiveModels{objective},obj.ObjectiveTheta{objective}]= ...
                    optuna.internal.GaussianProcess.fit(x,y(:,objective),categorical, ...
                    obj.DeterministicObjective,obj.ObjectiveTheta{objective});
            end
            [constraintModels,feasible]=obj.fitConstraints(study,trialNumbers(finished),x,categorical);
            standardized=optuna.internal.GaussianProcess.standardize(y);
            running=observations(pending,:);
            warmStarts=obj.warmStarts(x,standardized,feasible);
            threshold=-inf;
            lower=[];
            upper=[];
            draws=[];
            if any(feasible)
                if size(y,2)==1
                    threshold=max(standardized(feasible,1));
                elseif isempty(running)
                    [lower,upper]=optuna.internal.GPAcquisition.boxes(standardized(feasible,:));
                    qmcSeed=randi(obj.Stream,2^30)-1;
                    uniforms=optuna.internal.gpSobol(size(y,2),obj.MonteCarloSamples,qmcSeed);
                    draws=sqrt(2)*erfinv(2*min(max(uniforms,eps),1-eps)-1);
                end
            end
            if isempty(running)
                acquisition=@(points)obj.nativeAcquisition(points,objectiveModels,threshold, ...
                    constraintModels,lower,upper,draws);
            else
                base=cell(1,numel(objectiveModels)+numel(constraintModels));
                seed=randi(obj.Stream,2^30)-1;
                for index=1:numel(base)
                    uniform=optuna.internal.gpSobol(size(running,1)+1,obj.MonteCarloSamples,seed+index-1);
                    base{index}=sqrt(2)*erfinv(2*min(max(uniform,eps),1-eps)-1);
                end
                acquisition=optuna.internal.GPAcquisition.pendingUtility(objectiveModels, ...
                    constraintModels,standardized(feasible,:),threshold,running,base);
            end
            inverseScales=zeros(numel(objectiveModels),size(x,2));
            for objective=1:numel(objectiveModels)
                inverseScales(objective,:)=objectiveModels{objective}.theta(1:size(x,2))';
            end
            lengthScales=mean(1./sqrt(exp(inverseScales)),1);
            candidates=obj.candidatePool(searchSpace);
            analyticGradient=isempty(running) && numel(objectiveModels)==1;
            values=obj.decodePoint(obj.optimizeNativeAcquisition( ...
                acquisition,candidates,warmStarts,searchSpace,lengthScales,analyticGradient),searchSpace);
        end

        function [score,gradient]=nativeAcquisition(obj,points,models,threshold, ...
                constraintModels,lower,upper,draws)
            gp= @optuna.internal.GaussianProcess.posterior;
            score=zeros(size(points,1),1);
            if numel(models)==1
                [mu,variance]=gp(models{1},points);
                score=optuna.internal.GPAcquisition.logEI(mu,variance,threshold);
                if nargout>1
                    [dMean,dVariance]=optuna.internal.GaussianProcess.posteriorGradient(models{1},points);
                    gradient=optuna.internal.GPAcquisition.logEIGradient( ...
                        mu,variance,threshold,dMean,dVariance);
                end
            elseif ~isempty(draws)
                means=zeros(size(points,1),numel(models));
                deviations=zeros(size(means));
                for objective=1:numel(models)
                    [means(:,objective),variance]=gp(models{objective},points);
                    deviations(:,objective)=sqrt(variance+1e-12);
                end
                for row=1:size(points,1)
                    samples=means(row,:)+deviations(row,:).*draws;
                    score(row)=optuna.internal.GPAcquisition.logEHVI(samples,lower,upper);
                end
            end
            for constraint=1:numel(constraintModels)
                model=constraintModels{constraint};
                [mu,variance]=gp(model,points);
                threshold=-model.center/max(model.scale,1e-10);
                score=score+optuna.internal.GPAcquisition.logPI(mu,variance,threshold);
                if nargout>1
                    [dMean,dVariance]=optuna.internal.GaussianProcess.posteriorGradient(model,points);
                    gradient=gradient+optuna.internal.GPAcquisition.logPIGradient( ...
                        mu,variance,threshold,dMean,dVariance);
                end
            end
        end

        function candidates=candidatePool(obj,searchSpace)
            count=obj.CandidateCount;
            qmcSeed=randi(obj.Stream,double(intmax("int32")))-1;
            candidates=optuna.internal.gpSobol(numel(searchSpace),count,qmcSeed,true);
            for axis=1:numel(searchSpace)
                distribution=searchSpace(axis).distribution;
                if distribution.kind=="categorical"
                    candidates(:,axis)=floor(candidates(:,axis)*numel(distribution.choices));
                elseif isfinite(distribution.step)
                    raw=obj.decodeNumeric(candidates(:,axis),distribution);
                    candidates(:,axis)=obj.encodeNumeric(raw,distribution);
                end
            end
        end

        function starts=warmStarts(obj,x,y,feasible)
            x=x(feasible,:);
            y=y(feasible,:);
            starts=zeros(0,size(x,2));
            if isempty(x) || obj.LocalSearchCount<2, return, end
            if size(y,2)==1
                [~,best]=max(y);
                starts=x(best,:);
            else
                pareto=true(size(y,1),1);
                for index=1:size(y,1)
                    pareto(index)=~any(all(y>=y(index,:),2) & any(y>y(index,:),2));
                end
                indices=find(pareto);
                order=randperm(obj.Stream,numel(indices));
                count=min(numel(indices),floor(obj.LocalSearchCount/2));
                starts=x(indices(order(1:count)),:);
            end
        end

        function point=optimizeNativeAcquisition(obj,acquisition,candidates,warmStarts,searchSpace,lengthScales,analyticGradient)
            scores=acquisition(candidates);
            [best,first]=max(scores);
            point=candidates(first,:);
            weights=exp(scores-best);
            weights(first)=0;
            additional=min(max(0,obj.LocalSearchCount-size(warmStarts,1)-1),nnz(weights>0));
            selected=zeros(1,0);
            if isfinite(sum(weights))
                while numel(selected)<additional
                    weights(selected)=0;
                    cumulative=cumsum(weights);
                    cumulative=cumulative/cumulative(end);
                    draws=rand(obj.Stream,1,additional-numel(selected));
                    chosen=zeros(size(draws));
                    for index=1:numel(draws)
                        chosen(index)=find(cumulative>draws(index),1);
                    end
                    selected=[selected,unique(chosen,"stable")];
                end
            end
            starts=[first,selected];
            starts=[candidates(starts,:);warmStarts];
            grids=cell(1,numel(searchSpace));
            continuous=true(size(grids));
            wide=zeros(size(grids));
            for axis=1:numel(grids)
                distribution=searchSpace(axis).distribution;
                if distribution.kind=="categorical"
                    grids{axis}=0:numel(distribution.choices)-1;
                elseif isfinite(distribution.step)
                    count=round((distribution.high-distribution.low)/distribution.step)+1;
                    if count>16
                        wide(axis)=count;
                    else
                        raw=distribution.low+(0:count-1)*distribution.step;
                        grids{axis}=obj.encodeNumeric(raw,distribution);
                    end
                end
                continuous(axis)=isempty(grids{axis}) && wide(axis)==0;
            end
            if obj.LocalSearchCount==0, return, end
            scales=lengthScales(continuous)';
            for start=1:size(starts,1)
                anchor=starts(start,:);
                score=acquisition(anchor);
                lastChanged=0;
                for sweep=1:100
                    if any(continuous)
                        loss=@(u)obj.acquisitionLoss(u,scales,anchor,continuous,acquisition,analyticGradient);
                        u=anchor(continuous)'./scales;
                        u=optuna.internal.gpQuasiNewton(loss,u,zeros(size(u)),1./scales,1e-2,200);
                        proposal=anchor;
                        proposal(continuous)=(u.*scales)';
                        value=acquisition(proposal);
                        if value>score
                            anchor=proposal;
                            score=value;
                            lastChanged=0;
                        end
                    end
                    converged=false;
                    for axis=find(~continuous)
                        if lastChanged==axis
                            converged=true;
                            break
                        end
                        if wide(axis)>0
                            d=searchSpace(axis).distribution;
                            encode=@(i)obj.encodeNumeric(d.low+(i-1)*d.step,d);
                            evaluate=@(coordinate)obj.scoreGridCoordinate(acquisition,anchor,axis,coordinate);
                            [coordinate,value]=optuna.internal.gpDiscreteLineSearch( ...
                                evaluate,encode,wide(axis),anchor(axis),score);
                        else
                            grid=grids{axis};
                            grid=grid(grid~=anchor(axis));
                            coordinate=anchor(axis);
                            value=score;
                            for first=1:64:numel(grid)
                                chunk=grid(first:min(first+63,numel(grid)));
                                proposals=repmat(anchor,numel(chunk),1);
                                proposals(:,axis)=chunk';
                                [candidate,row]=max(acquisition(proposals));
                                if candidate>value
                                    coordinate=chunk(row);
                                    value=candidate;
                                end
                            end
                        end
                        if value>score
                            anchor(axis)=coordinate;
                            score=value;
                            lastChanged=axis;
                        end
                    end
                    if lastChanged==0 || converged, break, end
                end
                if score>best, point=anchor; best=score; end
            end
        end

        function score=scoreGridCoordinate(~,acquisition,anchor,axis,coordinate)
            anchor(axis)=coordinate;
            score=acquisition(anchor);
        end

        function [value,gradient]=acquisitionLoss(~,u,scales,anchor,continuous,acquisition,analyticGradient)
            u=u.*scales;
            anchor(continuous)=u';
            if analyticGradient
                [value,gradient]=acquisition(anchor);
                value=-value;
                gradient=-reshape(gradient(continuous),[],1).*scales;
                return
            end
            dims=numel(u);
            points=repmat(anchor,1+2*dims,1);
            lower=max(u-1e-5,0);
            upper=min(u+1e-5,1);
            axes=find(continuous);
            for axis=1:dims
                points(axis+1,axes(axis))=lower(axis);
                points(axis+dims+1,axes(axis))=upper(axis);
            end
            scores=-acquisition(points);
            value=scores(1);
            gradient=(scores(dims+2:end)-scores(2:dims+1))./(upper-lower).*scales;
        end

        function [models,feasible]=fitConstraints(obj,study,trialNumbers,x,categorical)
            feasible=true(numel(trialNumbers),1);
            models=cell(0,1);
            if ~study.hasConstraintRecords(), return, end
            [~,~,names]=study.constraintRecord(trialNumbers(1));
            names=sort(names);
            values=zeros(numel(trialNumbers),numel(names));
            for row=1:numel(trialNumbers)
                [~,raw,keys]=study.constraintRecord(trialNumbers(row));
                [keys,order]=sort(keys);
                if ~isequal(names,keys)
                    error("optuna:ConstraintShape", ...
                        "GP requires the same constraint names on all completed trials.");
                end
                values(row,:)=raw(order);
            end
            feasible=all(values<=0,2);
            models=cell(numel(names),1);
            if numel(obj.ConstraintTheta)~=numel(names)
                obj.ConstraintTheta=cell(numel(names),1);
            end
            for col=1:numel(names)
                [models{col},obj.ConstraintTheta{col}]=optuna.internal.GaussianProcess.fit( ...
                    x,-values(:,col),categorical,obj.DeterministicObjective, ...
                    obj.ConstraintTheta{col});
            end
        end

        function [x,y,numbers,pending]=observations(obj,study,searchSpace,excludedNumber)
            states=study.TrialTable.State;
            rows=find(states=="COMPLETE" | states=="RUNNING");
            rows=rows(study.TrialTable.TrialNumber(rows)~=excludedNumber);
            numbers=study.TrialTable.TrialNumber(rows);
            pending=states(rows)=="RUNNING";
            x=zeros(numel(rows),numel(searchSpace));
            y=NaN(numel(rows),numel(study.Directions));
            for row=1:numel(rows)
                x(row,:)=obj.encodeTrial(study,numbers(row),searchSpace,pending(row));
                if ~pending(row)
                    for objective=1:numel(study.Directions)
                        mask=study.ObjectiveTable.TrialNumber==numbers(row) & ...
                            study.ObjectiveTable.ObjectiveIndex==objective;
                        if sum(mask)==1
                            y(row,objective)=study.ObjectiveTable.Value(mask);
                        end
                    end
                end
            end
            keep=(pending & all(~isnan(x),2)) | (~pending & all(~isnan(y),2));
            x=x(keep,:); y=y(keep,:); numbers=numbers(keep);
            pending=pending(keep);
        end

        function encoded=encodeTrial(obj,study,trialNumber,searchSpace,pending)
            encoded=zeros(1,numel(searchSpace));
            if pending
                proposal=study.pendingRelativeProposal(trialNumber);
            end
            for dimension=1:numel(searchSpace)
                row=study.ParamTable.TrialNumber==trialNumber & ...
                    study.ParamTable.Name==searchSpace(dimension).name;
                if ~any(row) && pending
                    index=find(proposal.names==searchSpace(dimension).name,1);
                    if isempty(index)
                        encoded(:)=NaN;
                        return
                    end
                    value=proposal.values{index};
                elseif sum(row)~=1
                    error("optuna:GPObservations", ...
                        "A GP intersection parameter is missing from a trial.");
                elseif isfinite(study.ParamTable.ValueNumeric(row))
                    value=study.ParamTable.ValueNumeric(row);
                else
                    value=jsondecode(study.ParamTable.ValueText(row));
                end
                encoded(dimension)=obj.encodeValue( ...
                    value,searchSpace(dimension).distribution);
            end
        end

        function encoded=encodeValue(obj,value,distribution)
            if distribution.kind=="categorical"
                tokens=optuna.internal.DistributionCodec.choiceTokens(distribution.choices);
                token=optuna.internal.DistributionCodec.choiceToken(value);
                index=find(tokens==token,1);
                if isempty(index)
                    error("optuna:GPObservations", ...
                        "Observed categorical value is outside its distribution.");
                end
                encoded=index-1;
            else
                encoded=obj.encodeNumeric(double(value),distribution);
            end
        end

        function encoded=encodeNumeric(obj,raw,distribution)
            [low,high]=obj.normalizedBounds(distribution);
            if distribution.log, raw=log(raw); end
            if high==low
                encoded=0.5*ones(size(raw));
            else
                encoded=min(max((raw-low)/(high-low),0),1);
            end
        end

        function raw=decodeNumeric(obj,unit,distribution)
            [low,high]=obj.normalizedBounds(distribution);
            raw=low+unit*(high-low);
            if distribution.log, raw=exp(raw); end
            if isfinite(distribution.step)
                raw=distribution.low+floor((raw-distribution.low)/distribution.step+0.5)*distribution.step;
            end
            raw=min(max(raw,distribution.low),distribution.high);
        end

        function [low,high]=normalizedBounds(~,distribution)
            low=distribution.low;
            high=distribution.high;
            if isfinite(distribution.step)
                low=low-0.5*distribution.step;
                high=high+0.5*distribution.step;
            end
            if distribution.log, low=log(low); high=log(high); end
        end

        function values=decodePoint(obj,point,searchSpace)
            values=cell(1,numel(searchSpace));
            for dimension=1:numel(searchSpace)
                distribution=searchSpace(dimension).distribution;
                if distribution.kind=="categorical"
                    values{dimension}=optuna.internal.DistributionCodec.choiceAt( ...
                        distribution.choices,round(point(dimension))+1);
                else
                    value=obj.decodeNumeric(point(dimension),distribution);
                    if distribution.kind=="integer", value=round(value); end
                    values{dimension}=value;
                end
            end
        end

        function mask=categoricalMask(~,searchSpace)
            mask=false(1,numel(searchSpace));
            for index=1:numel(searchSpace)
                mask(index)=searchSpace(index).distribution.kind=="categorical";
            end
        end

        function value=randomValue(obj,distribution)
            if distribution.kind=="categorical"
                index=randi(obj.Stream,numel(distribution.choices));
                value=optuna.internal.DistributionCodec. ...
                    choiceAt(distribution.choices,index);
                return
            end
            unit=rand(obj.Stream);
            if distribution.log
                value=exp(log(distribution.low)+unit* ...
                    (log(distribution.high)-log(distribution.low)));
            else
                value=distribution.low+unit* ...
                    (distribution.high-distribution.low);
            end
            if isfinite(distribution.step)
                value=distribution.low+round( ...
                    (value-distribution.low)/distribution.step)*distribution.step;
            end
            value=min(max(value,distribution.low),distribution.high);
            if distribution.kind=="integer", value=round(value); end
        end

        function attach(obj,study)
            changed=isempty(obj.AttachedStudy) || ~isequal(obj.AttachedStudy,study);
            if changed
                obj.AttachedStudy=study;
                obj.Stream=optuna.internal.NumpyRandomState(obj.Seed);
                obj.ObjectiveTheta=cell(0,1);
                obj.ConstraintTheta=cell(0,1);
                obj.PythonOptuna=[];
                obj.PythonStudy=[];
                obj.PythonTrial=[];
                obj.PythonTrialNumber=NaN;
                obj.Restored=false;
            end
            if obj.Backend=="upstream-python"
                obj.Restored=true;
                return
            end
            if obj.Restored, return, end
            state=study.samplerState(obj.SamplerName,obj.StateSchema);
            if isempty(state) && ~isempty(study.samplerState(obj.SamplerName,"optuna.gp-sampler-state.v1"))
                error("optuna:GPState","This study contains an incompatible GP sampler state.");
            end
            if ~isempty(state), obj.restoreState(state); end
            obj.Restored=true;
        end

        function restoreState(obj,state)
            required=["schema","seed","random_state", ...
                "objective_theta","constraint_theta","kernel_id"];
            if ~isstruct(state) || ~isscalar(state) || ...
                    any(~isfield(state,required)) || ...
                    string(state.schema)~=obj.StateSchema || ...
                    double(state.seed)~=obj.Seed || string(state.kernel_id)~="matern52"
                error("optuna:GPState", ...
                    "Stored GP sampler state is invalid or incompatible.");
            end
            try
                obj.Stream.State=state.random_state;
            catch exception
                error("optuna:GPState", ...
                    "Stored GP random state is invalid: %s",exception.message);
            end
            obj.ObjectiveTheta=state.objective_theta;
            obj.ConstraintTheta=state.constraint_theta;
        end

        function recordState(obj,study,trialNumber)
            state=struct("schema",obj.StateSchema,"seed",obj.Seed, ...
                "random_state",obj.Stream.State,"kernel_id","matern52", ...
                "objective_theta",{obj.ObjectiveTheta}, ...
                "constraint_theta",{obj.ConstraintTheta});
            generation=sum(study.TrialTable.State=="COMPLETE");
            study.recordSamplerState(obj.SamplerName,obj.StateSchema, ...
                trialNumber,generation,state);
        end
    end
end
