function tests = test_optuna_gp_kernel_components
tests = functiontests(localfunctions);
end

function testCovarianceGradient(testCase)
x = [0.1 0; 0.4 1; 0.8 0; 0.6 2];
kernels = {optuna.gp.Matern52Kernel(),optuna.gp.Matern32Kernel(), ...
    optuna.gp.SquaredExponentialKernel(),GPLaplaceExampleKernel()};
theta = [0.2; -0.2; 0.3];
for index = 1:numel(kernels)
    kernel = kernels{index}.configure([false true]);
    actual = kernel.gradient(x,x,theta);
    for parameter = 1:numel(theta)
        delta = zeros(size(theta));
        delta(parameter) = 1e-5;
        expected = (kernel.evaluate(x,x,theta+delta)- ...
            kernel.evaluate(x,x,theta-delta))/(2*delta(parameter));
        verifyEqual(testCase,actual(:,:,parameter),expected,AbsTol=1e-9);
    end
end
end

function testPenalizedLikelihoodGradient(testCase)
x = [0.1 0; 0.4 1; 0.8 0; 0.6 2];
y = [-1; 0.5; 0.1; 0.4];
kernel = optuna.gp.Matern52Kernel();
kernel = kernel.configure([false true]);
theta = [0.2; -0.2; 0.3; -2];
loss = @(t)optuna.internal.GaussianProcess.loss(t,x,y,kernel,false);
[~,actual] = loss(theta);
for parameter = 1:numel(theta)
    delta = zeros(size(theta));
    delta(parameter) = 1e-5;
    expected = (loss(theta+delta)-loss(theta-delta))/(2*delta(parameter));
    verifyEqual(testCase,actual(parameter),expected,AbsTol=1e-8);
end
end

function testKernelOptimization(testCase)
kernels = {optuna.gp.Matern52Kernel(),optuna.gp.Matern32Kernel(), ...
    optuna.gp.SquaredExponentialKernel(),GPLaplaceExampleKernel()};
for index=1:numel(kernels)
    sampler=optuna.GPSampler(Seed=42,NStartupTrials=3,CandidateCount=32, ...
        LocalSearchCount=2,Kernel=kernels{index});
    study=optuna.Study(Sampler=sampler,AutoSave=false);
    trials=study.optimize(@(trial)(trial.suggest_float("x",0,1)-0.2)^2,6);
    verifyEqual(testCase,height(trials),6);
    verifyTrue(testCase,isfinite(study.bestValue()));
end
verifyError(testCase,@()optuna.GPSampler(Backend="upstream-python", ...
    Kernel=optuna.gp.Matern32Kernel()),"optuna:GPKernelBackend");
end
