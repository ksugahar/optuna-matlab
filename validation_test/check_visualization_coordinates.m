function worst=check_visualization_coordinates(actual,expected,quantity)
%CHECK_VISUALIZATION_COORDINATES Compare special values and finite coordinates.
assert(numel(actual)==numel(expected),"optuna:VisualizationCoordinates", ...
    "%s coordinate count differs.",quantity);
actual=double(actual(:));
expected=double(expected(:));
infinite=isinf(expected);
assert(isequal(isnan(actual),isnan(expected)) && isequal(isinf(actual),infinite) ...
    && isequal(actual(infinite),expected(infinite)), ...
    "optuna:VisualizationCoordinates","%s NaN positions or signed infinities differ.",quantity);

finite=isfinite(expected);
actual=actual(finite);
expected=expected(finite);
atZero=(expected==0);
errors=abs(actual-expected);
errors(~atZero)=errors(~atZero)./abs(expected(~atZero));
errors(atZero & actual~=0)=Inf;
worst=max([0;errors]);
assert(worst<=1e-12,"optuna:VisualizationCoordinates", ...
    "%s relative error %.17g exceeds 1e-12.",quantity,worst);
end
