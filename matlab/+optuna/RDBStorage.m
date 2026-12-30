classdef RDBStorage < optuna.BaseStorage
    %RDBSTORAGE the pinned Optuna release relational storage through its Python backend.
    %   SQLAlchemy schema ownership remains with pinned Optuna. The
    %   MATLAB class converts only documented storage values and snapshots;
    %   it never substitutes HDF5 file storage for a relational database.

    properties (SetAccess=immutable)
        url (1,1) string
    end

    properties (Access=protected)
        PythonStorage
        OptunaModule
        StoragesModule
        StudyModule
        TrialModule
        DistributionsModule
        JsonModule
        HeartbeatStaleTrialCallback = []
    end

    methods
        function obj=RDBStorage(url,options)
            arguments
                url (1,1) string
                options.engine_kwargs (1,1) struct = struct()
                options.skip_compatibility_check (1,1) logical = false
                options.heartbeat_interval double = NaN
                options.grace_period double = NaN
                options.heartbeat_stale_trial_callback = []
                options.failed_trial_callback = []
                options.skip_table_creation (1,1) logical = false
                options.InternalPythonStorage = []
            end
            obj.requireUpstream();
            obj.url=url;
            if ~isempty(options.InternalPythonStorage)
                obj.PythonStorage=options.InternalPythonStorage;
                return
            end
            callback=options.heartbeat_stale_trial_callback;
            if isempty(callback) && ~isempty(options.failed_trial_callback)
                warning("optuna:FutureWarning", ...
                    "failed_trial_callback is deprecated; use " + ...
                    "heartbeat_stale_trial_callback instead.");
                callback=options.failed_trial_callback;
            end
            obj.HeartbeatStaleTrialCallback=callback;
            names={"skip_compatibility_check", ...
                "skip_table_creation"};
            values={options.skip_compatibility_check, ...
                options.skip_table_creation};
            if ~isempty(fieldnames(options.engine_kwargs))
                names{end+1}="engine_kwargs";
                values{end+1}=obj.toPythonValue(options.engine_kwargs);
            end
            if ~isnan(options.heartbeat_interval)
                names{end+1}="heartbeat_interval";
                values{end+1}=int64(options.heartbeat_interval);
            end
            if ~isnan(options.grace_period)
                names{end+1}="grace_period";
                values{end+1}=int64(options.grace_period);
            end
            argumentsList=cell(1,2*numel(names));
            argumentsList(1:2:end)=names;
            argumentsList(2:2:end)=values;
            obj.PythonStorage=obj.StoragesModule.RDBStorage( ...
                char(url),pyargs(argumentsList{:}));
        end

        function study_id=create_new_study(obj,directions,study_name)
            if nargin<3 || strlength(string(study_name))==0
                study_name=[];
            end
            pythonDirections=obj.pythonDirections(directions);
            try
                if isempty(study_name)
                    value=obj.PythonStorage.create_new_study(pythonDirections);
                else
                    value=obj.PythonStorage.create_new_study( ...
                        pythonDirections,pyargs("study_name",char(study_name)));
                end
            catch cause
                obj.rethrowMapped(cause);
            end
            study_id=double(value);
        end

        function trial_id=create_new_trial(obj,study_id,template_trial)
            try
                if nargin<3 || isempty(template_trial)
                    value=obj.PythonStorage.create_new_trial(int64(study_id));
                else
                    value=obj.PythonStorage.create_new_trial( ...
                        int64(study_id),obj.pythonTrial(template_trial));
                end
            catch cause
                obj.rethrowMapped(cause);
            end
            trial_id=double(value);
        end

        function delete_study(obj,study_id)
            try
                obj.PythonStorage.delete_study(int64(study_id));
            catch cause
                obj.rethrowMapped(cause);
            end
        end

        function studies=get_all_studies(obj)
            source=cell(obj.PythonStorage.get_all_studies());
            studies=optuna.StudySummary.empty(0,1);
            for index=1:numel(source)
                studies(index,1)=obj.studySummary(source{index}); %#ok<AGROW>
            end
        end

        function [trials,originalNames,source]=get_all_trials(obj,study_id,deepcopy,states)
            if nargin<3, deepcopy=true; end
            if nargin<4 || isempty(states)
                source=obj.PythonStorage.get_all_trials( ...
                    int64(study_id),pyargs("deepcopy",logical(deepcopy)));
            else
                source=obj.PythonStorage.get_all_trials(int64(study_id), ...
                    pyargs("deepcopy",logical(deepcopy), ...
                    "states",obj.pythonTrialStates(states)));
            end
            [trials,originalNames]=obj.frozenTrials(source);
        end

        function trial=get_best_trial(obj,study_id)
            trial=obj.frozenTrial( ...
                obj.PythonStorage.get_best_trial(int64(study_id)));
        end

        function count=get_n_trials(obj,study_id,state)
            if nargin<3 || isempty(state)
                value=obj.PythonStorage.get_n_trials(int64(study_id));
            else
                value=obj.PythonStorage.get_n_trials(int64(study_id), ...
                    pyargs("state",obj.pythonTrialState(state)));
            end
            count=double(value);
        end

        function directions=get_study_directions(obj,study_id)
            source=cell(obj.PythonStorage.get_study_directions(int64(study_id)));
            directions(1,numel(source))=optuna.StudyDirection.MINIMIZE;
            for index=1:numel(source)
                directions(index)=optuna.StudyDirection.from( ...
                    obj.pythonEnumName(source{index}));
            end
        end

        function study_id=get_study_id_from_name(obj,study_name)
            try
                study_id=double(obj.PythonStorage.get_study_id_from_name( ...
                    char(study_name)));
            catch cause
                obj.rethrowMapped(cause);
            end
        end

        function study_name=get_study_name_from_id(obj,study_id)
            try
                study_name=string(obj.PythonStorage.get_study_name_from_id( ...
                    int64(study_id)));
            catch cause
                obj.rethrowMapped(cause);
            end
        end

        function attributes=get_study_system_attrs(obj,study_id)
            attributes=obj.fromPythonJson( ...
                obj.PythonStorage.get_study_system_attrs(int64(study_id)));
        end

        function attributes=get_study_user_attrs(obj,study_id)
            attributes=obj.fromPythonJson( ...
                obj.PythonStorage.get_study_user_attrs(int64(study_id)));
        end

        function trial=get_trial(obj,trial_id)
            try
                trial=obj.frozenTrial( ...
                    obj.PythonStorage.get_trial(int64(trial_id)));
            catch cause
                obj.rethrowMapped(cause);
            end
        end

        function trial_id=get_trial_id_from_study_id_trial_number( ...
                obj,study_id,trial_number)
            trial_id=double( ...
                obj.PythonStorage.get_trial_id_from_study_id_trial_number( ...
                int64(study_id),int64(trial_number)));
        end

        function trial_number=get_trial_number_from_id(obj,trial_id)
            trial_number=double( ...
                obj.PythonStorage.get_trial_number_from_id(int64(trial_id)));
        end

        function value=get_trial_param(obj,trial_id,param_name)
            value=double(obj.PythonStorage.get_trial_param( ...
                int64(trial_id),char(param_name)));
        end

        function params=get_trial_params(obj,trial_id)
            params=obj.fromPythonJson( ...
                obj.PythonStorage.get_trial_params(int64(trial_id)));
        end

        function attributes=get_trial_system_attrs(obj,trial_id)
            attributes=obj.fromPythonJson( ...
                obj.PythonStorage.get_trial_system_attrs(int64(trial_id)));
        end

        function attributes=get_trial_user_attrs(obj,trial_id)
            attributes=obj.fromPythonJson( ...
                obj.PythonStorage.get_trial_user_attrs(int64(trial_id)));
        end

        function remove_session(obj)
            obj.PythonStorage.remove_session();
        end

        function set_study_system_attr(obj,study_id,key,value)
            obj.PythonStorage.set_study_system_attr( ...
                int64(study_id),char(key),obj.toPythonValue(value));
        end

        function set_study_user_attr(obj,study_id,key,value)
            obj.PythonStorage.set_study_user_attr( ...
                int64(study_id),char(key),obj.toPythonValue(value));
        end

        function set_trial_intermediate_value(obj,trial_id,step,value)
            obj.ensureTrialUpdatable(trial_id);
            obj.PythonStorage.set_trial_intermediate_value( ...
                int64(trial_id),int64(step),double(value));
        end

        function set_trial_param( ...
                obj,trial_id,param_name,param_value_internal,distribution)
            obj.ensureTrialUpdatable(trial_id);
            pythonDistribution= ...
                obj.DistributionsModule.json_to_distribution( ...
                char(optuna.distribution_to_json(distribution)));
            obj.PythonStorage.set_trial_param(int64(trial_id), ...
                char(param_name),double(param_value_internal), ...
                pythonDistribution);
        end

        function updated=set_trial_state_values(obj,trial_id,state,values)
            if nargin<4 || isempty(values)
                result=obj.PythonStorage.set_trial_state_values( ...
                    int64(trial_id),obj.pythonTrialState(state));
            else
                result=obj.PythonStorage.set_trial_state_values( ...
                    int64(trial_id),obj.pythonTrialState(state), ...
                    py.list(num2cell(reshape(double(values),1,[]))));
            end
            updated=logical(result);
        end

        function set_trial_system_attr(obj,trial_id,key,value)
            obj.ensureTrialUpdatable(trial_id);
            obj.PythonStorage.set_trial_system_attr( ...
                int64(trial_id),char(key),obj.toPythonValue(value));
        end

        function set_trial_user_attr(obj,trial_id,key,value)
            obj.ensureTrialUpdatable(trial_id);
            obj.PythonStorage.set_trial_user_attr( ...
                int64(trial_id),char(key),obj.toPythonValue(value));
        end

        function check_trial_is_updatable(~,~,trial_state)
            state=optuna.TrialState.toStorage(trial_state);
            if ismember(state,["COMPLETE","PRUNED","FAIL"])
                throw(optuna.UpdateFinishedTrialError( ...
                    "Trial is already finished and cannot be updated."));
            end
        end

        function record_heartbeat(obj,trial_id)
            obj.PythonStorage.record_heartbeat(int64(trial_id));
        end

        function interval=get_heartbeat_interval(obj)
            interval=obj.optionalPythonNumber( ...
                obj.PythonStorage.get_heartbeat_interval());
        end

        function callback=get_heartbeat_stale_trial_callback(obj)
            callback=obj.HeartbeatStaleTrialCallback;
        end

        function callback=get_failed_trial_callback(obj)
            warning("optuna:FutureWarning", ...
                "get_failed_trial_callback has been deprecated in v4.9.0. " + ...
                "Use get_heartbeat_stale_trial_callback instead.");
            callback=obj.get_heartbeat_stale_trial_callback();
        end

        function version=get_current_version(obj)
            version=string(obj.PythonStorage.get_current_version());
        end

        function version=get_head_version(obj)
            version=string(obj.PythonStorage.get_head_version());
        end

        function versions=get_all_versions(obj)
            versions=string(cell(obj.PythonStorage.get_all_versions()));
        end

        function upgrade(obj)
            obj.PythonStorage.upgrade();
        end
    end

    methods (Hidden=true)
        function storage=pythonStorageHandle(obj)
            %PYTHONSTORAGEHANDLE Internal bridge for gRPC server ownership.
            storage=obj.PythonStorage;
        end

        function [userAttrs,systemAttrs,metricNames,attributeSource,rawUser,rawSystem]=transferStudyAttributes(obj,id)
            rawSystem=obj.PythonStorage.get_study_system_attrs(int64(id));
            raw=rawSystem;
            metricNames=string.empty;
            metricKey='study:metric_names';
            if logical(py.operator.contains(raw,metricKey))
                metricNames=string(obj.fromPythonJson(raw{metricKey}));
                raw=py.dict(raw);
                raw.pop(metricKey);
            end
            [systemAttrs,~,systemSource]=obj.importDict(raw);
            rawUser=obj.PythonStorage.get_study_user_attrs(int64(id));
            [userAttrs,~,userSource]=obj.importDict(rawUser);
            attributeSource=struct("User",userSource,"System",systemSource);
        end

        function key=transferIdentity(obj)
            key=obj.url;
            if startsWith(key,"sqlite:///")
                path=extractAfter(key,"sqlite:///");
                if path==":memory:"
                    key=key+"|"+string(py.builtins.id(obj.PythonStorage));
                elseif ~contains(path,"?")
                    key="sqlite:///"+string(java.io.File(char(path)).getCanonicalPath());
                end
            end
        end

        function identity=baselineIdentity(obj)
            identity=string(pyrun("import hashlib; result = hashlib.sha256(identity.encode()).hexdigest()", ...
                "result",identity=char(obj.transferIdentity())));
        end

        function baseline=encodeTransferBaseline(~,trials,user,system)
            baseline=string(pyrun(join([
                "import json"
                "snapshot = [user, system, [[t.user_attrs, t.system_attrs] for t in trials]]"
                "result = json.dumps([snapshot, snapshot])"
                ],newline),"result",trials=trials,user=user,system=system));
        end

        function baseline=writeStudySnapshot(obj,name,directions,userAttrs,systemAttrs,metricNames,trials,records,append,attributeSource,baseline)
            userAttrs=obj.studyAttributeDict(userAttrs,attributeSource.User);
            systemAttrs=obj.studyAttributeDict(systemAttrs,attributeSource.System);
            templates=cell(1,numel(trials));
            for index=1:numel(trials)
                if trials(index).Number~=index-1
                    error("optuna:StorageTrial", "Trial numbers must be consecutive.");
                end
                templates{index}=obj.pythonTrial(trials(index),records{index});
            end
            if ~isempty(metricNames)
                systemAttrs{'study:metric_names'}=py.list(cellstr(metricNames));
            end
            [written,nextBaseline]=obj.writeTransactionalSnapshot( ...
                name,directions,userAttrs,systemAttrs,templates,append,baseline);
            if written
                baseline=nextBaseline;
                return
            end
            if ~append
                try
                    id=obj.create_new_study(directions,name);
                catch cause
                    if contains(cause.message,"DuplicatedStudyError") || ...
                            cause.identifier=="optuna:DuplicatedStudyError"
                        error("optuna:DuplicatedStudyError", ...
                            "Study '%s' already exists. Set Append=true to update it.",name);
                    end
                    rethrow(cause)
                end
                existing={};
            else
                id=obj.get_study_id_from_name(name);
                existing=cell(obj.PythonStorage.get_all_trials(int64(id),pyargs('deepcopy',false)));
                if ~isequal(optuna.StudyDirection.toStorage(obj.get_study_directions(id)),directions) || ...
                        numel(existing)>numel(trials)
                    error("optuna:StorageConflict", "Destination study history differs.");
                end
                obj.checkTransferPrefix(existing,templates,baseline);
            end
            [userAttrs,systemAttrs,templates,baseline]=obj.planJournalAttributes( ...
                id,userAttrs,systemAttrs,existing,templates,append,baseline);
            for key=cell(py.list(userAttrs.keys()))
                obj.PythonStorage.set_study_user_attr(int64(id),key{1},userAttrs{key{1}});
            end
            for key=cell(py.list(systemAttrs.keys()))
                obj.PythonStorage.set_study_system_attr(int64(id),key{1},systemAttrs{key{1}});
            end
            for index=1:numel(trials)
                template=templates{index};
                if index>numel(existing)
                    trialId=obj.PythonStorage.create_new_trial(int64(id),template);
                    if double(obj.PythonStorage.get_trial(trialId).number)~=trials(index).Number
                        error("optuna:StorageConflict", "Destination was changed during transfer.");
                    end
                elseif ismember(obj.pythonEnumName(existing{index}.state),["WAITING","RUNNING"])
                    trialId=obj.get_trial_id_from_study_id_trial_number(id,trials(index).Number);
                    obj.updateTransferredTrial(trialId,template,existing{index});
                end
            end
        end

        function dispose(obj)
            %DISPOSE Release SQLAlchemy connections owned by this adapter.
            if ismethod(obj.PythonStorage,"remove_session")
                obj.PythonStorage.remove_session();
            end
            try
                obj.PythonStorage.engine.dispose();
            catch
                % Non-RDB subclasses such as gRPC proxies have no engine.
            end
        end
    end

    methods (Access=private)
        function [written,nextBaseline] = writeTransactionalSnapshot( ...
                obj,name,directions,userAttrs,systemAttrs,templates,append,baseline)
            nextBaseline="";
            if ~logical(py.builtins.hasattr(obj.PythonStorage,'engine'))
                written = false;
                return
            end
            dialect = string(py.builtins.getattr(obj.PythonStorage.engine.dialect,"name"));
            written = ismember(dialect,["sqlite","postgresql","mysql"]);
            if ~written
                return
            end
            code = [
                obj.transferComparisonCode()
                obj.transferMergeCode()
                "from optuna.storages._rdb import models"
                "from optuna.storages._rdb.storage import _create_scoped_session"
                "from optuna.study import StudyDirection"
                "from sqlalchemy import bindparam, text"
                "def write(session):"
                "    tables = 'studies study_directions study_user_attributes study_system_attributes trials trial_params trial_values trial_user_attributes trial_system_attributes trial_intermediate_values'.split()"
                "    dialect = storage.engine.dialect.name"
                "    if dialect == 'sqlite':"
                "        session.execute(text('BEGIN IMMEDIATE'))"
                "    elif dialect == 'postgresql':"
                "        session.execute(text('LOCK TABLE ' + ', '.join(tables) + ' IN SHARE ROW EXCLUSIVE MODE'))"
                "    else:"
                "        session.connection(execution_options={'isolation_level': 'SERIALIZABLE'})"
                "        sql = 'SELECT ENGINE FROM information_schema.TABLES WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME IN :tables'"
                "        engines = session.execute(text(sql).bindparams(bindparam('tables', expanding=True)), {'tables': tables}).scalars().all()"
                "        if len(engines) != len(tables) or any(e != 'InnoDB' for e in engines):"
                "            return 'unsupported'"
                "    study = models.StudyModel.find_by_name(study_name, session)"
                "    if append and study is None:"
                "        return 'missing'"
                "    if not append:"
                "        if study is not None:"
                "            return 'duplicate'"
                "        entries = [models.StudyDirectionModel(objective=i, direction=StudyDirection[d.upper()]) for i, d in enumerate(directions)]"
                "        study = models.StudyModel(study_name=study_name, directions=entries)"
                "        session.add(study)"
                "        session.flush()"
                "    study_id = study.study_id"
                "    rows = session.query(models.TrialModel).filter_by(study_id=study_id).order_by(models.TrialModel.number).all()"
                "    old = [storage._build_frozen_trial_from_trial_model(row) for row in rows]"
                "    actual_directions = [d.direction.name.lower() for d in sorted(study.directions, key=lambda d: d.objective)]"
                "    conflict = actual_directions != list(directions) or len(old) > len(templates)"
                "    if not conflict:"
                "        conflict = prefix_conflict(old, templates, baseline) >= 0"
                "    if not conflict:"
                "        try:"
                "            remote_user = {a.key: json.loads(a.value_json) for a in study.user_attributes}"
                "            remote_system = {a.key: json.loads(a.value_json) for a in study.system_attributes}"
                "            attrs_user, attrs_system, merged_trials, receipt = merge_snapshot(user_attrs, system_attrs, old, templates, baseline, remote_user, remote_system)"
                "        except MergeConflict as exc:"
                "            return 'attribute:' + str(exc)"
                "        for model, attrs, current in [(models.StudyUserAttributeModel, attrs_user, remote_user), (models.StudySystemAttributeModel, attrs_system, remote_system)]:"
                "            for key, value in attrs.items():"
                "                if key in current and equal(current[key], value):"
                "                    continue"
                "                attribute = model.find_by_study_and_key(study, key, session)"
                "                if attribute is None:"
                "                    attribute = model(study_id=study_id, key=key)"
                "                    session.add(attribute)"
                "                attribute.value_json = json.dumps(value)"
                "        for i, trial in enumerate(merged_trials):"
                "            if i >= len(rows):"
                "                storage._get_prepared_new_trial(study_id, trial, session)"
                "                continue"
                "            row, previous = rows[i], old[i]"
                "            if previous.state.is_finished():"
                "                continue"
                "            for key in trial.params.keys() - previous.params.keys():"
                "                dist = trial.distributions[key]"
                "                storage._set_trial_param_without_commit(session, row.trial_id, key, dist.to_internal_repr(trial.params[key]), dist)"
                "            for step in trial.intermediate_values.keys() - previous.intermediate_values.keys():"
                "                storage._set_trial_intermediate_value_without_commit(session, row.trial_id, step, trial.intermediate_values[step])"
                "            for model, field in [(models.TrialUserAttributeModel, 'user_attrs'), (models.TrialSystemAttributeModel, 'system_attrs')]:"
                "                current, proposed = getattr(previous, field), getattr(trial, field)"
                "                for key in proposed:"
                "                    if key in current and equal(proposed[key], current[key]):"
                "                        continue"
                "                    storage._set_trial_attr_without_commit(session, model, row.trial_id, key, proposed[key])"
                "            if previous.values is None and trial.values is not None:"
                "                for objective, value in enumerate(trial.values):"
                "                    storage._set_trial_value_without_commit(session, row, objective, value)"
                "            if row.state != trial.state:"
                "                row.state = trial.state"
                "                row.datetime_start = trial.datetime_start"
                "                row.datetime_complete = trial.datetime_complete"
                "    return 'conflict' if conflict else 'written:' + receipt"
                "with _create_scoped_session(storage.scoped_session) as session:"
                "    result = write(session)"
                ];
            result = string(pyrun(join(code,newline),"result",storage=obj.PythonStorage, ...
                study_name=char(name),directions=py.list(cellstr(directions)), ...
                user_attrs=userAttrs,system_attrs=systemAttrs, ...
                templates=py.list(templates),append=append,baseline=char(baseline)));
            if startsWith(result,"written:")
                nextBaseline=extractAfter(result,"written:");
            elseif startsWith(result,"attribute:")
                error("optuna:StorageConflict","Attribute '%s' differs from its baseline.", ...
                    extractAfter(result,"attribute:"));
            end
            switch result
                case "unsupported"
                    written = false;
                case "conflict"
                    error("optuna:StorageConflict", "Destination study history differs.");
                case "duplicate"
                    error("optuna:DuplicatedStudyError", ...
                        "Study '%s' already exists. Set Append=true to update it.",name);
                case "missing"
                    obj.get_study_id_from_name(name);
                    error("optuna:StorageConflict", "Destination study changed during transfer.");
            end
        end

        function checkTransferPrefix(obj, existing, templates, baseline)
            if isempty(existing)
                return
            end
            code = [obj.transferComparisonCode();obj.transferMergeCode(); ...
                "result = prefix_conflict(existing, templates, baseline)"];
            conflict = double(pyrun(join(code,newline),"result", ...
                existing=py.list(existing),templates=py.list(templates(1:numel(existing))), ...
                baseline=char(baseline)));
            if conflict>=0
                error("optuna:StorageConflict", ...
                    "Destination trial %d differs from the source.",conflict);
            end
        end

        function code = transferComparisonCode(~)
            code = [
                "import json"
                "from optuna.trial import TrialState"
                "def equal(a, b):"
                "    if type(a) is dict and type(b) is dict:"
                "        return a.keys() == b.keys() and all(equal(a[k], b[k]) for k in a)"
                "    if type(a) is list and type(b) is list:"
                "        return len(a) == len(b) and all(equal(x, y) for x, y in zip(a, b))"
                "    if type(a) in (float, int) and type(b) in (float, int):"
                "        return a == b or (a != a and b != b)"
                "    return type(a) is type(b) and a == b"
                "def compatible(old, trial, number):"
                "    final = old.state.is_finished()"
                "    if old.number != number:"
                "        return False"
                "    if (final and old.state != trial.state) or (old.state == TrialState.RUNNING and trial.state == TrialState.WAITING):"
                "        return False"
                "    if (final or old.values is not None) and not equal(old.values, trial.values):"
                "        return False"
                "    for field in ('params', 'distributions', 'user_attrs', 'system_attrs', 'intermediate_values'):"
                "        if not final and field in ('user_attrs', 'system_attrs'):"
                "            continue"
                "        existing, proposed = getattr(old, field), getattr(trial, field)"
                "        if final and existing.keys() != proposed.keys():"
                "            return False"
                "        for key, value in existing.items():"
                "            if key not in proposed:"
                "                return False"
                "            if not (value == proposed[key] if field == 'distributions' else equal(value, proposed[key])):"
                "                return False"
                "    return True"
                ];
        end

        function [user,system,templates,baseline]=planJournalAttributes( ...
                obj,id,user,system,existing,templates,append,baseline)
            code=[obj.transferComparisonCode();obj.transferMergeCode();[
                "conflict = ''"
                "try:"
                "    remote_user = storage.get_study_user_attrs(study_id) if append else {}"
                "    remote_system = storage.get_study_system_attrs(study_id) if append else {}"
                "    user, system, trials, receipt = merge_snapshot(user, system, old, trials, baseline, remote_user, remote_system)"
                "    user = {k: v for k, v in user.items() if k not in remote_user or not equal(v, remote_user[k])}"
                "    system = {k: v for k, v in system.items() if k not in remote_system or not equal(v, remote_system[k])}"
                "    for i, previous in enumerate(old):"
                "        if previous.state.is_finished():"
                "            continue"
                "        for field in ('user_attrs', 'system_attrs'):"
                "            current = getattr(previous, field)"
                "            changed = {k: v for k, v in getattr(trials[i], field).items() if k not in current or not equal(v, current[k])}"
                "            setattr(trials[i], field, changed)"
                "except MergeConflict as exc:"
                "    conflict = str(exc)"
                "    receipt = ''"
                ]];
            [user,system,templates,baseline,conflict]=pyrun(join(code,newline), ...
                ["user","system","trials","receipt","conflict"],storage=obj.PythonStorage, ...
                study_id=int64(id),user=user,system=system,old=py.list(existing), ...
                trials=py.list(templates),append=append,baseline=char(baseline));
            if strlength(string(conflict))>0
                error("optuna:StorageConflict","Attribute '%s' differs from its baseline.",string(conflict));
            end
            templates=cell(templates);
            baseline=string(baseline);
        end

        function code=transferMergeCode(~)
            code=[
                "from copy import copy"
                "class MergeConflict(Exception): pass"
                "missing = object()"
                "def same(a, b):"
                "    return a is b or (a is not missing and b is not missing and equal(a, b))"
                "def merge(local, remote, base_local, base_remote, known, label):"
                "    merged = dict(remote)"
                "    for key, value in local.items():"
                "        actual = remote.get(key, missing)"
                "        prior_local = base_local.get(key, missing)"
                "        prior_remote = base_remote.get(key, missing)"
                "        if same(actual, value):"
                "            continue"
                "        if known and same(value, prior_local):"
                "            continue"
                "        if (known and same(actual, prior_remote)) or (not known and actual is missing):"
                "            merged[key] = value"
                "        else:"
                "            raise MergeConflict(label + key)"
                "    return merged"
                "def snapshot(user, system, trials):"
                "    return [user, system, [[t.user_attrs, t.system_attrs] for t in trials]]"
                "def read_baseline(baseline):"
                "    empty = [{}, {}, []]"
                "    return json.loads(baseline) if baseline else (empty, empty)"
                "def prefix_conflict(existing, templates, baseline):"
                "    base_local, base_remote = read_baseline(baseline)"
                "    for i, (old, trial) in enumerate(zip(existing, templates)):"
                "        if old.state.is_finished() and i < len(base_local[2]):"
                "            trial = copy(trial)"
                "            for j, field in enumerate(('user_attrs', 'system_attrs')):"
                "                local = getattr(trial, field)"
                "                before_local, before_remote = base_local[2][i][j], base_remote[2][i][j]"
                "                # Account for destination values already preserved in a prior transfer."
                "                effective = dict(local)"
                "                for key in before_local.keys() | before_remote.keys():"
                "                    if same(local.get(key, missing), before_local.get(key, missing)):"
                "                        if key in before_remote:"
                "                            effective[key] = before_remote[key]"
                "                        else:"
                "                            effective.pop(key, None)"
                "                setattr(trial, field, effective)"
                "        if not compatible(old, trial, i):"
                "            return i"
                "    return -1"
                "def merge_snapshot(user, system, old, trials, baseline, remote_user, remote_system):"
                "    local = snapshot(user, system, trials)"
                "    base_local, base_remote = read_baseline(baseline)"
                "    user = merge(user, remote_user, base_local[0], base_remote[0], bool(baseline), 'study user: ')"
                "    system = merge(system, remote_system, base_local[1], base_remote[1], bool(baseline), 'study system: ')"
                "    merged_trials = list(trials)"
                "    for i, previous in enumerate(old):"
                "        if previous.state.is_finished():"
                "            merged_trials[i] = previous"
                "            continue"
                "        trial = copy(trials[i])"
                "        known = i < len(base_remote[2]) and i < len(base_local[2])"
                "        for j, field in enumerate(('user_attrs', 'system_attrs')):"
                "            before_local = base_local[2][i][j] if known else {}"
                "            before_remote = base_remote[2][i][j] if known else {}"
                "            value = merge(getattr(trial, field), getattr(previous, field), before_local, before_remote, known, f'trial {i} {field}: ')"
                "            setattr(trial, field, value)"
                "        merged_trials[i] = trial"
                "    return user, system, merged_trials, json.dumps([local, snapshot(user, system, merged_trials)])"
                ];
        end

        function updateTransferredTrial(obj,id,trial,previous)
            keys=cell(py.list(py.set(trial.params.keys()).difference(previous.params.keys())));
            for index=1:numel(keys)
                key=keys{index};
                dist=trial.distributions{key};
                obj.PythonStorage.set_trial_param(int64(id),key, ...
                    dist.to_internal_repr(trial.params{key}),dist);
            end
            steps=cell(py.list(py.set(trial.intermediate_values.keys()).difference(previous.intermediate_values.keys())));
            for index=1:numel(steps)
                step=steps{index};
                obj.PythonStorage.set_trial_intermediate_value(int64(id),step, ...
                    trial.intermediate_values{step});
            end
            keys=cell(py.list(trial.user_attrs.keys()));
            for index=1:numel(keys)
                key=keys{index};
                obj.PythonStorage.set_trial_user_attr(int64(id),key,trial.user_attrs{key});
            end
            keys=cell(py.list(trial.system_attrs.keys()));
            for index=1:numel(keys)
                key=keys{index};
                obj.PythonStorage.set_trial_system_attr(int64(id),key,trial.system_attrs{key});
            end
            if obj.pythonEnumName(trial.state)~=obj.pythonEnumName(previous.state)
                obj.setTransferredState(int64(id),trial);
            end
        end

        function setTransferredState(obj,id,trial)
            % Retain the snapshot timestamps in the backend's state operation.
            code = [
                "from optuna.storages import JournalStorage"
                "from optuna.storages._rdb import models"
                "from optuna.storages._rdb.storage import _create_scoped_session"
                "from optuna.storages.journal._storage import JournalOperation"
                "from optuna.trial import TrialState"
                "from datetime import timezone"
                "state = trial.state"
                "if isinstance(storage, JournalStorage):"
                "    log = dict(trial_id=trial_id, state=state, values=trial.values)"
                "    if state == TrialState.RUNNING:"
                "        log['datetime_start'] = trial.datetime_start.astimezone(timezone.utc).isoformat()"
                "    else:"
                "        log['datetime_complete'] = trial.datetime_complete.astimezone(timezone.utc).isoformat()"
                "    with storage._thread_lock:"
                "        storage._sync_with_backend()"
                "        old = storage._replay_result.get_trial(trial_id)"
                "        storage.check_trial_is_updatable(trial_id, old.state)"
                "        if old.state == TrialState.WAITING and state.is_finished() and trial.datetime_start:"
                "            storage._write_log(JournalOperation.SET_TRIAL_STATE_VALUES, dict("
                "                trial_id=trial_id, state=TrialState.RUNNING, values=None,"
                "                datetime_start=trial.datetime_start.astimezone(timezone.utc).isoformat()))"
                "        storage._write_log(JournalOperation.SET_TRIAL_STATE_VALUES, log)"
                "        storage._sync_with_backend()"
                "else:"
                "    with _create_scoped_session(storage.scoped_session) as session:"
                "        row = models.TrialModel.find_or_raise_by_id(trial_id, session, for_update=True)"
                "        storage.check_trial_is_updatable(trial_id, row.state)"
                "        for index, value in enumerate(trial.values or []):"
                "            storage._set_trial_value_without_commit(session, row, index, value)"
                "        row.state = state"
                "        row.datetime_start = trial.datetime_start"
                "        row.datetime_complete = trial.datetime_complete"
            ];
            pyrun(join(code,newline),storage=obj.PythonStorage,trial_id=id,trial=trial);
        end

        function ensureTrialUpdatable(obj,trial_id)
            trial=obj.get_trial(trial_id);
            obj.check_trial_is_updatable(trial_id,trial.State);
        end

        function value=pythonTrialState(obj,state)
            name=optuna.TrialState.toStorage(state);
            stateClass=py.builtins.getattr(obj.TrialModule,"TrialState");
            value=py.builtins.getattr( ...
                stateClass,char(name));
        end

        function values=pythonTrialStates(obj,states)
            names=reshape(optuna.TrialState.toStorage(states),1,[]);
            entries=cell(1,numel(names));
            for index=1:numel(names)
                entries{index}=obj.pythonTrialState(names(index));
            end
            values=py.tuple(entries);
        end

        function values=pythonDirections(obj,directions)
            source=reshape(optuna.StudyDirection.from(directions),1,[]);
            directionClass=py.builtins.getattr( ...
                obj.StudyModule,"StudyDirection");
            entries=cell(1,numel(source));
            for index=1:numel(source)
                entries{index}=py.builtins.getattr( ...
                    directionClass, ...
                    char(string(source(index))));
            end
            values=py.list(entries);
        end

        function trial=pythonTrial(obj,source,record)
            if ~isa(source,"optuna.FrozenTrial") || ~isscalar(source)
                error("optuna:StorageTrial", ...
                    "template_trial must be one FrozenTrial.");
            end
            params=obj.toPythonValue(source.Params);
            distributions=py.dict;
            names=string(fieldnames(source.Distributions));
            for index=1:numel(names)
                spec=source.Distributions.(names(index));
                distributions{char(names(index))}= ...
                    obj.DistributionsModule.json_to_distribution( ...
                    char(optuna.distribution_to_json(spec)));
            end
            userAttrs=obj.toPythonValue(source.UserAttrs);
            systemAttrs=obj.toPythonValue(source.SystemAttrs);
            if nargin>2
                params=py.dict;
                distributions=py.dict;
                for item=record.params
                    key=char(item{1}.name);
                    distribution=obj.DistributionsModule.json_to_distribution(item{1}.distribution);
                    distributions{key}=distribution;
                    if isa(distribution,"py.optuna.distributions.CategoricalDistribution") && ...
                            isempty(item{1}.value) && ~ischar(item{1}.value)
                        params{key}=py.None;
                    else
                        params{key}=obj.toPythonValue(item{1}.value);
                    end
                end
                userAttrs=obj.recordAttributes(record.user_attrs);
                systemAttrs=obj.recordAttributes(record.system_attrs);
                if isfield(record,"queued") && ~logical(py.operator.contains(systemAttrs,"fixed_params"))
                    fixed=py.dict;
                    for index=1:height(record.queued)
                        key=char(record.queued.Name(index));
                        fixed{key}=obj.toPythonValue(record.queued.Value{index});
                    end
                    systemAttrs{"fixed_params"}=fixed;
                end
            end
            if source.ConstraintPresent
                key='constraints';
                if logical(py.operator.contains(systemAttrs,key)) && ...
                        ~isequaln(reshape(obj.fromPythonJson(systemAttrs{key}),1,[]),source.Constraints)
                    error("optuna:Storage", "Conflicting constraints on trial %d.",source.Number);
                end
                if ~logical(py.operator.contains(systemAttrs,key))
                    systemAttrs{key}=py.list(num2cell(source.Constraints));
                end
            end
            if nargin>2
                metadata=struct();
                if source.ConstraintPresent && ...
                        ~any(cellfun(@(item)strcmp(item.name,"constraints"),record.system_attrs))
                    metadata.generated_constraints=true;
                end
                timestamps=source.IntermediateValues;
                if ~isempty(timestamps) && any(~isnat(timestamps.Timestamp))
                    metadata.intermediate_timestamps=num2cell(datenum(timestamps.Timestamp).'); %#ok<DATNM>
                    metadata.intermediate_steps=num2cell(timestamps.Step.');
                end
                if strlength(source.ErrorMessage)>0
                    metadata.error_message=source.ErrorMessage;
                end
                if source.ConstraintPresent && ~isequal(source.ConstraintNames,string(0:numel(source.Constraints)-1))
                    metadata.constraint_names=cellstr(source.ConstraintNames);
                end
                if ~isempty(fieldnames(metadata))
                    key='optuna_matlab:trial_metadata';
                    if logical(py.operator.contains(systemAttrs,key))
                        error("optuna:Storage", "Trial system attribute '%s' is reserved for transfer metadata.",key);
                    end
                    systemAttrs{key}=obj.toPythonValue(metadata);
                end
            end
            intermediate=py.dict;
            for index=1:height(source.IntermediateValues)
                intermediate{int64(source.IntermediateValues.Step(index))}= ...
                    double(source.IntermediateValues.Value(index));
            end
            values=py.None;
            if ~all(isnan(source.Values))
                values=py.list(num2cell(source.Values));
            end
            trial=obj.TrialModule.FrozenTrial(int64(source.Number), ...
                obj.pythonTrialState(source.State),py.None, ...
                obj.toPythonDatetime(source.DatetimeStart), ...
                obj.toPythonDatetime(source.DatetimeComplete), ...
                params,distributions,userAttrs,systemAttrs,intermediate, ...
                int64(-1),pyargs("values",values));
        end

        function [trials,originalNames]=frozenTrials(obj,source)
            values=cell(source);
            originalNames=cell(numel(values),1);
            if isempty(values)
                trials=optuna.FrozenTrial.empty(0,1);
                return
            end
            trials(numel(values),1)=obj.frozenTrial(values{end});
            for index=1:numel(values)
                [trials(index,1),originalNames{index}]=obj.frozenTrial(values{index});
            end
        end

        function [trial,originalNames]=frozenTrial(obj,source)
            [params,paramsMap]=obj.importDict(source.params);
            [userAttrs,userMap,userSource]=obj.importDict(source.user_attrs);
            rawSystemAttrs=py.dict(source.system_attrs);
            key='optuna_matlab:trial_metadata';
            metadata=struct();
            if logical(py.operator.contains(rawSystemAttrs,key))
                metadata=obj.fromPythonJson(rawSystemAttrs.pop(key));
            end
            [systemAttrs,systemMap,systemSource]=obj.importDict(rawSystemAttrs);
            originalNames=struct("Params",paramsMap,"User",userMap,"System",systemMap, ...
                "UserSource",userSource,"SystemSource",systemSource);
            state=obj.pythonEnumName(source.state);
            originalNames.FixedNames=strings(0,1);
            originalNames.FixedValues=cell(0,1);
            if state=="WAITING" && logical(py.operator.contains(rawSystemAttrs,"fixed_params"))
                fixed=rawSystemAttrs{"fixed_params"};
                if isa(fixed,"py.dict")
                    names=cell(py.list(fixed.keys()));
                    originalNames.FixedNames=cellfun(@string,names(:));
                    originalNames.FixedValues=cellfun( ...
                        @(name)obj.fromPythonJson(fixed{name}),names(:),UniformOutput=false);
                end
            end
            constraintPresent=isfield(systemAttrs,"constraints");
            constraintValues=[];
            if constraintPresent
                constraintValues=systemAttrs.constraints;
                if isfield(metadata,"generated_constraints")
                    systemAttrs=rmfield(systemAttrs,"constraints");
                    originalNames.System=rmfield(originalNames.System,"constraints");
                end
            end
            distributions=struct();
            keys=reshape(string(fieldnames(paramsMap)),1,[]);
            for key=keys
                name=paramsMap.(key);
                encoded=string( ...
                    obj.DistributionsModule.distribution_to_json( ...
                    source.distributions{char(name)}));
                distribution=optuna.json_to_distribution(encoded);
                distributions.(key)= ...
                    distribution.toStruct();
            end
            intermediate=optuna.Trial.emptyIntermediateTable();
            steps=cell(py.list(source.intermediate_values.keys()));
            for index=1:numel(steps)
                step=steps{index};
                missingTime=datetime(NaT,"TimeZone","local");
                intermediate(end+1,:)={double(step),double(source.intermediate_values{step}),missingTime}; %#ok<AGROW>
            end
            if isfield(metadata,"intermediate_timestamps")
                [present,rows]=ismember(metadata.intermediate_steps(:),intermediate.Step);
                if ~all(present)
                    error("optuna:Storage", "Transferred timestamps refer to unknown steps.");
                end
                intermediate=intermediate(rows,:);
                intermediate.Timestamp=datetime(metadata.intermediate_timestamps(:), ...
                    ConvertFrom="datenum",TimeZone="local");
            elseif ~isempty(intermediate)
                intermediate=sortrows(intermediate,"Step");
            end
            errorMessage="";
            if isfield(metadata,"error_message"), errorMessage=string(metadata.error_message); end
            constraintNames=string.empty;
            if isfield(metadata,"constraint_names"), constraintNames=string(metadata.constraint_names); end
            values=NaN;
            if ~isequal(source.values,py.None)
                values=cellfun(@double,cell(source.values));
            end
            trial=optuna.FrozenTrial( ...
                Number=double(source.number), ...
                State=state, ...
                Values=reshape(double(values),1,[]),Params=params, ...
                Distributions=distributions,IntermediateValues=intermediate, ...
                UserAttrs=userAttrs,SystemAttrs=systemAttrs, ...
                ParameterNames=paramsMap,UserAttributeNames=userMap, ...
                SystemAttributeNames=originalNames.System, ...
                Constraints=constraintValues,ConstraintNames=constraintNames, ...
                ConstraintPresent=constraintPresent,ErrorMessage=errorMessage, ...
                DatetimeStart=obj.pythonDatetime(source.datetime_start), ...
                DatetimeComplete=obj.pythonDatetime(source.datetime_complete));
        end

        function summary=studySummary(obj,source)
            directions=cell(source.directions);
            names=strings(1,numel(directions));
            for index=1:numel(directions)
                names(index)=obj.pythonEnumName(directions{index});
            end
            best=[];
            try
                best=obj.frozenTrial(source.best_trial);
            catch
                % Multi-objective and empty studies have no best trial.
            end
            summary=optuna.StudySummary(string(source.study_name),[], ...
                best,obj.fromPythonJson(source.user_attrs), ...
                0,NaT,double(py.builtins.getattr(source,"_study_id")), ...
                directions=names);
        end

        function result=studyAttributeDict(obj,attrs,records)
            result=py.dict;
            for key=reshape(string(fieldnames(attrs)),1,[])
                [name,encoded]=optuna.Study.encodeAttribute(key,attrs.(key),records);
                result{char(name)}=obj.JsonModule.loads(char(encoded));
            end
        end

        function attrs=recordAttributes(obj,records)
            attrs=py.dict;
            for item=records
                attrs{char(item{1}.name)}=obj.JsonModule.loads(item{1}.value_json);
            end
        end

        function [value,original,records]=importDict(obj,source)
            names=cellfun(@string,cell(py.list(source.keys())));
            keys=optuna.Trial.claimKeys(names);
            value=struct();
            original=struct();
            records=struct();
            for index=1:numel(keys)
                key=keys(index);
                value.(key)=obj.fromPythonJson(source{char(names(index))});
                original.(key)=names(index);
                if nargout>2
                    records.(key)=struct("Name",names(index),"JSON", ...
                        string(obj.JsonModule.dumps(source{char(names(index))})));
                end
            end
        end

        function value=fromPythonJson(obj,source)
            dumps=py.builtins.getattr(obj.JsonModule,"dumps");
            text=string(dumps(source,pyargs("sort_keys",true)));
            if text=="null"
                value=[];
            else
                value=jsondecode(char(text));
            end
        end

        function value=toPythonValue(obj,source)
            loads=py.builtins.getattr(obj.JsonModule,"loads");
            value=loads(char(jsonencode(source)));
        end

        function value=toPythonDatetime(~,source)
            value=py.None;
            if ~isnat(source)
                module=py.importlib.import_module("datetime");
                value=module.datetime.fromisoformat( ...
                    char(string(source,"yyyy-MM-dd HH:mm:ss.SSSSSS")));
            end
        end

        function value=pythonDatetime(~,source)
            if isdatetime(source)
                value=source;
                return
            end
            if isequal(source,py.None)
                value=NaT;
                return
            end
            text=string(source.isoformat(pyargs("sep"," ","timespec","microseconds")));
            value=datetime(text,"InputFormat","yyyy-MM-dd HH:mm:ss.SSSSSS");
        end

        function value=optionalPythonNumber(~,source)
            if isa(source,"py.NoneType")
                value=[];
            else
                value=double(source);
            end
        end

        function name=pythonEnumName(~,source)
            name=string(py.builtins.getattr(source,"name"));
        end

        function rethrowMapped(~,cause)
            message=string(cause.message);
            if contains(message,"DuplicatedStudyError")
                throw(optuna.DuplicatedStudyError(message));
            elseif contains(message,"UpdateFinishedTrialError")
                throw(optuna.UpdateFinishedTrialError(message));
            elseif contains(message,"KeyError") || contains(message,"not found")
                error("optuna:StudyNotFound","%s",message);
            end
            rethrow(cause)
        end

        function requireUpstream(obj)
            environment=pyenv;
            if environment.Status=="NotLoaded"
                environment=pyenv(ExecutionMode="InProcess");
            end
            if environment.ExecutionMode~="InProcess"
                error("optuna:RDBStoragePython", ...
                    "RDBStorage requires in-process Python. Configure pyenv first.");
            end
            try
                obj.OptunaModule=py.importlib.import_module("optuna");
                obj.StoragesModule=py.importlib.import_module( ...
                    "optuna.storages");
                obj.StudyModule=py.importlib.import_module("optuna.study");
                obj.TrialModule=py.importlib.import_module("optuna.trial");
                obj.DistributionsModule=py.importlib.import_module( ...
                    "optuna.distributions");
                obj.JsonModule=py.importlib.import_module("json");
                version=string(py.builtins.getattr( ...
                    obj.OptunaModule,"__version__"));
            catch cause
                error("optuna:RDBStoragePython", ...
                    "Install the pinned upstream Optuna stack (pyproject.toml upstream list): %s",cause.message);
            end
            if version~=optuna.version()
                error("optuna:RDBStorageVersion", ...
                    "RDBStorage requires optuna==%s, found %s.",optuna.version(),version);
            end
        end
    end
end
