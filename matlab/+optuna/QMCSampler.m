classdef QMCSampler < optuna.BaseSampler
    %QMCSAMPLER Optuna 5 Sobol or Halton fixed-space sampler.
    %   Numerical and categorical distributions consume QMC coordinates.

    properties (SetAccess=private)
        QMCType (1,1) string = "sobol"
        Scramble (1,1) logical = false
        Seed (1,1) double = 0
        IndependentSampler
        WarnAsynchronousSeeding (1,1) logical = true
        WarnIndependentSampling (1,1) logical = true
    end

    properties (Access=private)
        AttachedStudy = []
        Restored (1,1) logical = false
        NextSampleId (1,1) double = 0
        UsesDefaultIndependentSampler (1,1) logical = true
    end

    properties (Constant, Access=private)
        StateSchema = "optuna.qmc-sampler-state.v2"
        SamplerName = "qmc"
        MaxSobolDimension = 21201
    end

    methods
        function obj=QMCSampler(options)
            arguments
                options.QMCType (1,1) string = "sobol"
                options.Scramble (1,1) logical = false
                options.Seed double = double.empty(1,0)
                options.IndependentSampler = []
                options.WarnAsynchronousSeeding (1,1) logical = true
                options.WarnIndependentSampling (1,1) logical = true
            end
            qmcType=lower(options.QMCType);
            if ~ismember(qmcType,["sobol","halton"])
                error("optuna:QMCType", ...
                    "QMCType must be 'sobol' or 'halton'.");
            end
            obj.QMCType=qmcType;
            obj.Scramble=options.Scramble;
            unseeded=isempty(options.Seed);
            obj.Seed=optuna.internal.resolveSeed(options.Seed);
            obj.WarnAsynchronousSeeding=options.WarnAsynchronousSeeding;
            obj.WarnIndependentSampling=options.WarnIndependentSampling;
            if unseeded && obj.Scramble && obj.WarnAsynchronousSeeding
                warning("optuna:QMCAsynchronousSeeding", ...
                    "Scrambled QMC with seed=None may use a different sequence in each parallel worker.");
            end
            if isempty(options.IndependentSampler)
                obj.IndependentSampler=optuna.RandomSampler(obj.Seed);
            else
                if ~isa(options.IndependentSampler,"optuna.BaseSampler")
                    error("optuna:QMCIndependentSampler", ...
                        "IndependentSampler must derive from optuna.BaseSampler.");
                end
                obj.IndependentSampler=options.IndependentSampler;
                obj.UsesDefaultIndependentSampler=false;
            end
        end

        function reseed_rng(obj)
            obj.IndependentSampler.reseed_rng();
        end

        function beforeTrial(obj,study,trial)
            obj.attach(study);
            if ismethod(obj.IndependentSampler,"beforeTrial")
                obj.IndependentSampler.beforeTrial(study,trial);
            end
            searchSpace=obj.inferRelativeSearchSpace(study,trial);
            if isempty(searchSpace)
                return
            end
            point=obj.generatePoint(numel(searchSpace),obj.NextSampleId);
            values=cell(1,numel(searchSpace));
            for index=1:numel(searchSpace)
                values{index}=obj.untransform( ...
                    point(index),searchSpace(index).distribution);
            end
            trial.setRelativeParameters(searchSpace,values,"qmc");
            obj.NextSampleId=obj.NextSampleId+1;
            obj.recordState(study,trial.Number);
        end

        function searchSpace=inferRelativeSearchSpace(obj,study,~)
            suggested=ismember(study.TrialTable.State,["COMPLETE","PRUNED"]);
            if any(suggested)
                % Once a suggested trial exists, Optuna 5 freezes the QMC
                % space to the earliest such trial, including an empty one.
                first=min(study.TrialTable.TrialNumber(suggested));
                searchSpace=obj.searchSpaceForTrial(study,first);
                return
            end

            % Parallel workers can all be RUNNING before any result exists.
            % Optuna 5 uses the union of their declared distributions so the
            % second QMC point does not lose coordinates merely because one
            % worker declared them first.
            pending=study.TrialTable.TrialNumber( ...
                study.TrialTable.State=="RUNNING");
            searchSpace=struct("name",{},"distribution",{});
            intersection=strings(1,0);
            initialized=false;
            for trialNumber=reshape(pending,1,[])
                current=obj.searchSpaceForTrial(study,trialNumber);
                names=reshape(string({current.name}),1,[]);
                for index=1:numel(current)
                    existing=find(string({searchSpace.name})==names(index),1);
                    if isempty(existing)
                        searchSpace(end+1)=current(index); %#ok<AGROW>
                    else
                        % dict.update keeps the key position and replaces
                        % the distribution with the latest pending value.
                        searchSpace(existing)=current(index);
                    end
                end
                if ~initialized
                    intersection=names;
                    initialized=true;
                elseif ~isempty(names)
                    intersection=intersect(intersection,names,"stable");
                end
            end
            if initialized && ...
                    ~isequal(sort(intersection),sort(string({searchSpace.name})))
                warning("optuna:QMCConditionalSearchSpace", ...
                    "QMCSampler assumes a non-conditional search space; " + ...
                    "pending trials declared different parameter sets.");
            end
        end

        function value=sampleFloat(obj,study,trial,name,low,high,options)
            obj.warnIndependent(study,trial,name);
            value=obj.IndependentSampler.sampleFloat( ...
                study,trial,name,low,high,options);
        end

        function value=sampleInteger(obj,study,trial,name,low,high)
            obj.warnIndependent(study,trial,name);
            value=obj.IndependentSampler.sampleInteger( ...
                study,trial,name,low,high);
        end

        function value=sampleCategorical(obj,study,trial,name,choices)
            obj.warnIndependent(study,trial,name);
            value=obj.IndependentSampler.sampleCategorical( ...
                study,trial,name,choices);
        end

        function values=sampleJoint(obj,study,trial,names,lows,highs,options)
            values=zeros(1,numel(names));
            for index=1:numel(names)
                obj.warnIndependent(study,trial,names(index));
                values(index)=obj.IndependentSampler.sampleFloat( ...
                    study,trial,names(index),lows(index),highs(index), ...
                    struct("Log",options.Log(index),"Step",NaN));
            end
        end

        function afterTrial(obj,study,trial)
            if ismethod(obj.IndependentSampler,"afterTrial")
                obj.IndependentSampler.afterTrial(study,trial);
            end
            obj.recordState(study,trial.Number);
        end

        function points=unitPoints(obj,dimension,count,options)
            %UNITPOINTS Generate a contiguous QMC block without a Study.
            arguments
                obj
                dimension (1,1) double {mustBeInteger,mustBePositive}
                count (1,1) double {mustBeInteger,mustBeNonnegative}
                options.StartIndex (1,1) double ...
                    {mustBeInteger,mustBeNonnegative} = 0
            end
            sampleIds=options.StartIndex+(0:count-1);
            points=obj.generatePoints(dimension,sampleIds);
        end
    end

    methods (Access=private)
        function searchSpace=searchSpaceForTrial(~,study,trialNumber)
            rows=find(study.ParamTable.TrialNumber==trialNumber)';
            searchSpace=struct("name",{},"distribution",{});
            if isempty(rows)
                return
            end
            firstDistribution= ...
                optuna.internal.DistributionCodec.decode( ...
                study.ParamTable.Kind(rows(1)), ...
                study.ParamTable.Distribution(rows(1)));
            searchSpace=repmat(struct("name","", ...
                "distribution",firstDistribution),1,numel(rows));
            for index=1:numel(rows)
                row=rows(index);
                searchSpace(index)=struct( ...
                    "name",study.ParamTable.Name(row), ...
                    "distribution", ...
                    optuna.internal.DistributionCodec.decode( ...
                    study.ParamTable.Kind(row), ...
                    study.ParamTable.Distribution(row)));
            end
        end

        function warnIndependent(obj,study,trial,name)
            if ~obj.WarnIndependentSampling
                return
            end
            prior=study.TrialTable.TrialNumber<trial.Number & ...
                ismember(study.TrialTable.State, ...
                ["RUNNING","WAITING","COMPLETE","PRUNED"]);
            if any(prior)
                warning("optuna:QMCIndependentSampling", ...
                    "Parameter '%s' in trial %d is sampled independently by %s.", ...
                    name,trial.Number,class(obj.IndependentSampler));
            end
        end

        function attach(obj,study)
            changed=isempty(obj.AttachedStudy) || ...
                ~isequal(obj.AttachedStudy,study);
            if changed
                obj.AttachedStudy=study;
                obj.NextSampleId=0;
                obj.Restored=false;
            end
            if obj.Restored
                return
            end
            state=study.samplerState(obj.SamplerName,obj.StateSchema);
            if ~isempty(state)
                valid=isstruct(state) && isscalar(state) && ...
                    isfield(state,"schema") && isfield(state,"qmc_type") && ...
                    isfield(state,"scramble") && isfield(state,"seed") && ...
                    isfield(state,"next_sample_id") && ...
                    string(state.schema)==obj.StateSchema && ...
                    string(state.qmc_type)==obj.QMCType && ...
                    logical(state.scramble)==obj.Scramble && ...
                    (~obj.Scramble || double(state.seed)==obj.Seed);
                if ~valid
                    error("optuna:QMCState", ...
                        "Stored QMC sampler state is invalid or incompatible.");
                end
                obj.NextSampleId=double(state.next_sample_id);
            end
            if obj.UsesDefaultIndependentSampler && ~obj.Scramble
                independentState=study.samplerState("random","optuna.random-sampler-state.v1");
                seed=obj.Seed;
                if ~isempty(independentState) && isstruct(independentState) && ...
                        isscalar(independentState) && isfield(independentState,"seed")
                    seed=independentState.seed;
                end
                if obj.IndependentSampler.Seed~=seed
                    obj.IndependentSampler=optuna.RandomSampler(seed);
                end
            end
            obj.Restored=true;
        end

        function recordState(obj,study,trialNumber)
            obj.attach(study);
            state=struct("schema",obj.StateSchema,"qmc_type",obj.QMCType, ...
                "scramble",obj.Scramble,"seed",obj.Seed, ...
                "next_sample_id",obj.NextSampleId);
            study.recordSamplerState(obj.SamplerName,obj.StateSchema, ...
                trialNumber,0,state);
        end

        function point=generatePoint(obj,dimension,sampleId)
            point=obj.generatePoints(dimension,sampleId);
        end

        function points=generatePoints(obj,dimension,sampleIds)
            sampleIds=reshape(double(sampleIds),[],1);
            if obj.QMCType=="sobol" && dimension>obj.MaxSobolDimension
                error("optuna:QMCDimension", ...
                    "The MATLAB-native Sobol implementation supports at most %d dimensions.", ...
                    obj.MaxSobolDimension);
            end
            if isempty(sampleIds)
                points=zeros(0,dimension);
                return
            end
            if obj.Scramble
                limit=2^31;
                if obj.QMCType=="sobol"
                    limit=2^30;
                end
                if any(~isfinite(sampleIds) | sampleIds<0 | ...
                        sampleIds~=floor(sampleIds) | sampleIds>=limit)
                    error("optuna:QMCIndex", ...
                        "Scrambled %s sample IDs must be integers in [0,%g).", ...
                        obj.QMCType,limit);
                end
                if obj.QMCType=="sobol"
                    data=obj.sobolDirections(dimension);
                else
                    data=uint32(optuna.QMCSampler.firstPrimes(dimension).');
                end
                points=optuna.internal.NativeKernels.call( ...
                    "optuna.sobol.points",data,uint32(sampleIds),uint32(obj.Seed));
            elseif obj.QMCType=="halton"
                bases=optuna.QMCSampler.firstPrimes(dimension);
                points=zeros(numel(sampleIds),dimension);
                for row=1:numel(sampleIds)
                    points(row,:)=obj.haltonPoint(bases,sampleIds(row));
                end
            else
                if any(~isfinite(sampleIds) | sampleIds<0 | ...
                        sampleIds~=floor(sampleIds) | sampleIds>=2^32)
                    error("optuna:QMCIndex", ...
                        "Unscrambled Sobol sample IDs must be integers in [0,2^32).");
                end
                points=optuna.internal.NativeKernels.call( ...
                    "optuna.sobol.points",obj.sobolDirections(dimension),uint32(sampleIds));
            end
        end

        function directions=sobolDirections(~,dimension)
            % Direction construction is independent of seed and sample ID.
            % Cache the longest prefix requested so repeated Study batches
            % pay only the MEX point-generation cost.
            persistent cached
            if isempty(cached)
                cached=zeros(1,32,"uint32");
                for bit=1:32
                    cached(1,bit)=bitshift(uint32(1),32-bit);
                end
            end
            first=max(2,size(cached,1)+1);
            if size(cached,1)<dimension
                [polynomials,initialValues]= ...
                    optuna.QMCSampler.sobolParameters(dimension);
                cached(dimension,32)=uint32(0);
            end
            for dim=first:dimension
                polynomial=uint32(polynomials(dim));
                degree=floor(log2(double(polynomial)));
                initial=uint32(initialValues(dim,1:degree));
                for bit=1:degree
                    cached(dim,bit)=bitshift(initial(bit),32-bit);
                end
                coefficients=bitand(bitshift(polynomial,-1), ...
                    uint32(2^(degree-1)-1));
                for bit=(degree+1):32
                    value=bitxor(cached(dim,bit-degree), ...
                        bitshift(cached(dim,bit-degree),-degree));
                    for offset=1:(degree-1)
                        mask=bitshift(uint32(1),degree-1-offset);
                        if bitand(coefficients,mask)~=0
                            value=bitxor(value,cached(dim,bit-offset));
                        end
                    end
                    cached(dim,bit)=value;
                end
            end
            directions=cached(1:dimension,:);
        end

        function point=haltonPoint(~,bases,sampleId)
            point=zeros(1,numel(bases));
            for dim=1:numel(bases)
                index=sampleId;
                factor=1/bases(dim);
                while index>0
                    point(dim)=point(dim)+factor*mod(index,bases(dim));
                    index=floor(index/bases(dim));
                    factor=factor/bases(dim);
                end
            end
        end

        function value=untransform(obj,fraction,distribution)
            if distribution.kind=="categorical"
                count=numel(distribution.choices);
                index=min(floor(fraction*count)+1,count);
                value=optuna.internal.DistributionCodec.choiceAt( ...
                    distribution.choices,index);
                return
            end
            low=distribution.low;
            high=distribution.high;
            step=distribution.step;
            if distribution.log
                if distribution.kind=="integer"
                    lower=log(low-0.5*step);
                    upper=log(high+0.5*step);
                else
                    lower=log(low);
                    upper=log(high);
                end
                raw=exp(lower+fraction*(upper-lower));
            else
                halfStep=0;
                if isfinite(step), halfStep=0.5*step; end
                raw=(low-halfStep)+fraction*((high+halfStep)-(low-halfStep));
            end
            if distribution.kind=="integer" && distribution.log
                value=obj.roundTiesToEven(raw);
                value=min(max(value,low),high);
            elseif isfinite(step)
                value=low+obj.roundTiesToEven((raw-low)/step)*step;
                value=min(max(value,low),high);
            else
                value=min(raw,obj.nextDown(high));
            end
        end

        function value=roundTiesToEven(~,value)
            value=optuna.internal.UpstreamNumerics.roundTiesToEven( ...
                value);
        end

        function value=nextDown(~,value)
            value=optuna.internal.UpstreamNumerics.nextDown(value);
        end
    end

    methods (Static, Access=private)
        function [polynomials,initialValues]=sobolParameters(dimension)
            % Joe--Kuo criterion-6 direction numbers used by SciPy/Optuna.
            persistent allPolynomials allInitialValues
            if isempty(allPolynomials)
                root=fileparts(which("optuna.QMCSampler"));
                path=fullfile(root,"+internal", ...
                    "sobol_direction_numbers.bin");
                [file,message]=fopen(path,"r","ieee-le");
                if file<0
                    error("optuna:QMCDirectionNumbers", ...
                        "Cannot open the native Sobol direction table: %s", ...
                        message);
                end
                cleanup=onCleanup(@()fclose(file));
                magic=char(fread(file,16,"*uint8").');
                magic=erase(string(magic),char(0));
                schema=double(fread(file,1,"*uint32"));
                maximum=double(fread(file,1,"*uint32"));
                degree=double(fread(file,1,"*uint32"));
                if magic~="OPTUN_SOBOL_JK6" || schema~=1 || ...
                        maximum~=21201 || degree~=18
                    error("optuna:QMCDirectionNumbers", ...
                        "The native Sobol direction table header is invalid.");
                end
                allPolynomials=fread(file,maximum,"*uint32").';
                raw=fread(file,[degree,maximum],"*uint32");
                trailing=fread(file,1,"*uint8");
                if numel(allPolynomials)~=maximum || ...
                        ~isequal(size(raw),[degree,maximum]) || ...
                        ~isempty(trailing)
                    error("optuna:QMCDirectionNumbers", ...
                        "The native Sobol direction table payload is incomplete.");
                end
                allInitialValues=raw.';
                clear cleanup
            end
            if dimension>numel(allPolynomials)
                error("optuna:QMCDimension", ...
                    "The MATLAB-native Sobol implementation supports at most %d dimensions.", ...
                    numel(allPolynomials));
            end
            polynomials=allPolynomials(1:dimension);
            initialValues=allInitialValues(1:dimension,:);
        end

        function primes=firstPrimes(count)
            primes=zeros(1,count);
            candidate=2;
            found=0;
            while found<count
                prime=true;
                for divisor=2:floor(sqrt(candidate))
                    if mod(candidate,divisor)==0
                        prime=false;
                        break
                    end
                end
                if prime
                    found=found+1;
                    primes(found)=candidate;
                end
                candidate=candidate+1;
            end
        end
    end
end
