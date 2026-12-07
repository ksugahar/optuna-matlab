function copy_study(options)
%COPY_STUDY Copy one study between HDF5 and upstream storage backends.
arguments
    options.from_study_name (1,1) string
    options.from_storage
    options.to_storage
    options.to_study_name (1,1) string = string(missing)
end
target=optuna.internal.studyStorage(options.to_storage);
source=optuna.load_study(study_name=options.from_study_name, ...
    storage=options.from_storage);
name=options.to_study_name;
if ismissing(name), name=source.Name; end
if isa(target,"optuna.RDBStorage")
    if ~isa(options.to_storage,"optuna.RDBStorage")
        connection=onCleanup(@() target.dispose());
    end
    source.saveDatabase(target,name,false);
    return
end
if isfile(target) || isfile(target+".bak")
    error("optuna:DuplicatedStudy", "Destination storage '%s' already exists.",target);
end
source.saveHdf5(target,name);
end
