function encoded=distribution_to_json(distribution)
%DISTRIBUTION_TO_JSON Serialize a distribution using Optuna 5 JSON.
arguments
    distribution
end
if ~optuna.internal.DistributionCodec.isSpec(distribution)
    error("optuna:Distribution", ...
        "A distribution requires kind and name fields.");
end
distribution=optuna.internal.DistributionCodec.normalize(distribution);
name=string(distribution.name);
switch name
    case "FloatDistribution"
        attributes=struct("step",distribution.step,"low",distribution.low, ...
            "high",distribution.high,"log",distribution.log);
    case "IntDistribution"
        attributes=struct("log",distribution.log,"step",distribution.step, ...
            "low",distribution.low,"high",distribution.high);
    case "CategoricalDistribution"
        choices=distribution.choices;
        tokens=strings(1,numel(choices));
        for index=1:numel(choices)
            choice=optuna.internal.DistributionCodec.choiceAt(choices,index);
            if isempty(choice) && ~ischar(choice)
                tokens(index)="null";
            else
                tokens(index)=string(jsonencode(choice));
            end
        end
        encoded=string('{"name":"CategoricalDistribution","attributes":{"choices":[') + ...
            strjoin(tokens,",") + "]}}";
        return
    case {"UniformDistribution","LogUniformDistribution"}
        attributes=struct("low",distribution.low,"high",distribution.high);
    case "DiscreteUniformDistribution"
        attributes=struct("low",distribution.low,"high",distribution.high, ...
            "q",distribution.step);
    case {"IntUniformDistribution","IntLogUniformDistribution"}
        attributes=struct("step",distribution.step,"low",distribution.low, ...
            "high",distribution.high);
    otherwise
        error("optuna:DistributionKind", ...
            "Unsupported distribution '%s'.",name);
end
encoded=string(jsonencode(struct("name",name,"attributes",attributes)));
end
