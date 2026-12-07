function storage=studyStorage(storage)
%STUDYSTORAGE Resolve the whole-study storage argument.
if isscalar(storage) && ismember(string(class(storage)), ...
        ["optuna.RDBStorage","optuna.JournalStorage"])
    return
end
if ischar(storage) && isrow(storage)
    storage=string(storage);
end
if isstring(storage) && isscalar(storage) && ~ismissing(storage)
    if endsWith(storage,".h5",IgnoreCase=true) && ~contains(storage,"://")
        return
    end
    if startsWith(storage,["sqlite:///","postgresql://","mysql://"])
        storage=optuna.RDBStorage(storage);
        return
    end
end
error("optuna:Storage", ...
    "Use an HDF5 path, an RDB URL, or an RDBStorage or JournalStorage object.");
end
