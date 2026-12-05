function tests = test_gp_kernel_components
tests = functiontests(localfunctions);
end

function testCovarianceGradient(testCase)
x = [0.1 0;0.4 1;0.8 0;0.6 2];
theta = [0.2;-0.2;0.3];
kernel = @(t)optuna.internal.GaussianProcess.covariance(x,x,t,[false true]);
[~,actual] = kernel(theta);
for parameter = 1:numel(theta)
    delta = zeros(size(theta));
    delta(parameter) = 1e-5;
    expected = (kernel(theta+delta)-kernel(theta-delta))/(2*delta(parameter));
    verifyEqual(testCase,actual(:,:,parameter),expected,AbsTol=1e-9);
end
end

function testPenalizedLikelihoodGradient(testCase)
x = [0.1 0;0.4 1;0.8 0;0.6 2];
y = [-1;0.5;0.1;0.4];
theta = [0.2;-0.2;0.3;-2];
loss = @(t)optuna.internal.GaussianProcess.loss(t,x,y,[false true],false);
[~,actual] = loss(theta);
for parameter = 1:numel(theta)
    delta = zeros(size(theta));
    delta(parameter) = 1e-5;
    expected = (loss(theta+delta)-loss(theta-delta))/(2*delta(parameter));
    verifyEqual(testCase,actual(parameter),expected,AbsTol=1e-8);
end
end
