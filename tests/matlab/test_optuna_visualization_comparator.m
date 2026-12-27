function tests=test_optuna_visualization_comparator
tests=functiontests(localfunctions);
end

function testChecksSpecialValues(testCase)
root=fileparts(fileparts(fileparts(mfilename("fullpath"))));
helpers=fullfile(root,"validation_test");
addpath(helpers);
cleanup=onCleanup(@()rmpath(helpers));
compare=@(actual,expected)check_visualization_coordinates(actual,expected,"fixture");
verifyError(testCase,@()compare(NaN,2),"optuna:VisualizationCoordinates");
verifyError(testCase,@()compare(2,NaN),"optuna:VisualizationCoordinates");
verifyError(testCase,@()compare(-Inf,Inf),"optuna:VisualizationCoordinates");
verifyEqual(testCase,compare([NaN Inf 2 0],[NaN Inf 2 0]),0);
end
