function tests = test_gp_live_upstream
tests = functiontests(localfunctions);
end

function setupOnce(testCase)
root=fileparts(fileparts(fileparts(mfilename("fullpath"))));
script=fullfile(root,"validation_test","gp_reference.py");
executable=string(getenv("OPTUNA_CI_PYTHON"));
assumeNotEmpty(testCase,char(executable),"The pinned oracle interpreter is required.");
output=string(tempname)+".json";
cleanup=onCleanup(@()deleteIfPresent(output));
[status,message]=system(sprintf('"%s" "%s" "%s"',executable,script,output));
assertEqual(testCase,status,0,message);
testCase.TestData.reference=jsondecode(fileread(output));
clear cleanup
end

function testComponents(testCase)
ref=testCase.TestData.reference;
categorical=[false true];
x=ref.input.x;
theta=ref.input.theta;
query=ref.input.query;
gp=@optuna.internal.GaussianProcess.loss;
[z,center,scale]=optuna.internal.GaussianProcess.standardize([0.4;-0.2;0.1;0.7]);
compare(testCase,z,ref.standardized);
compare(testCase,center,ref.center);
compare(testCase,scale,ref.scale);
compare(testCase,optuna.internal.GaussianProcess.covariance(x,x,theta(1:end-1),categorical),ref.kernel);
[value,gradient,factor,alpha]=gp(theta,x,z,categorical,false);
compare(testCase,-value,ref.penalized_lml);
compare(testCase,-gradient,ref.gradient);
model=struct("theta",theta,"x",x,"categorical",categorical,"factor",factor,"alpha",alpha);
[mu,variance]=optuna.internal.GaussianProcess.posterior(model,query);
compare(testCase,mu,ref.posterior_mean);
compare(testCase,variance,ref.posterior_variance);
ei=optuna.internal.GPAcquisition.logEI(mu,variance,0.1);
pi=optuna.internal.GPAcquisition.logPI(mu,variance,0.1);
compare(testCase,ei,ref.log_ei);
compare(testCase,pi,ref.log_pi);
compare(testCase,ei+pi,ref.log_ei+ref.log_pi);
for row=1:size(query,1)
    [dMean,dVariance]=optuna.internal.GaussianProcess.posteriorGradient(model,query(row,:));
    dEI=optuna.internal.GPAcquisition.logEIGradient(mu(row),variance(row),0.1,dMean,dVariance);
    dPI=optuna.internal.GPAcquisition.logPIGradient(mu(row),variance(row),0.1,dMean,dVariance);
    compare(testCase,dEI,ref.acquisition_gradient.log_ei(row,:)');
    compare(testCase,dPI,ref.acquisition_gradient.log_pi(row,:)');
end
samples=[0.2 0.3;0.8 0.1;1.5 0.9];
lower=[0 0.5;0.75 0];
interval=[0.75 1;1 1.5];
compare(testCase,optuna.internal.GPAcquisition.logEHVI(samples,lower,lower+interval),ref.log_ehvi);
pending=ref.pending;
conditional=optuna.internal.GPAcquisition.condition(model,pending.running,pending.base);
compare(testCase,conditional.fantasy,pending.fantasy);
for row=1:size(query,1)
    draws=optuna.internal.GPAcquisition.conditionalDraws(conditional,query(row,:));
    compare(testCase,draws,pending.query(row,:)');
end
qEI=optuna.internal.GPAcquisition.pendingUtility({model},{},[],0.1,pending.running,{pending.base});
compare(testCase,qEI(query),pending.q_log_ei);
end

function testPreliminarySobol(testCase)
points=optuna.internal.gpSobol(3,8,173,true);
verifyEqual(testCase,points,testCase.TestData.reference.sobol,AbsTol=0);
draws=optuna.internal.gpSobol(3,8,173);
verifyEqual(testCase,draws,testCase.TestData.reference.torch_sobol,AbsTol=0);
end

function testFitQuality(testCase)
cases=testCase.TestData.reference.fits;
margins=zeros(numel(cases),1);
for index=1:numel(cases)
    trial=cases(index);
    x=reshape(trial.x,[],numel(trial.categorical));
    [~,theta]=optuna.internal.GaussianProcess.fit(x,trial.y,trial.categorical,trial.deterministic);
    z=optuna.internal.GaussianProcess.standardize(trial.y);
    native=-optuna.internal.GaussianProcess.loss(theta,x,z,trial.categorical,trial.deterministic);
    margins(index)=native-trial.upstream+1e-6*max(1,abs(trial.upstream));
end
verifyGreaterThanOrEqual(testCase,margins,zeros(size(margins)));
fprintf("C2 minimum allowed margin: %.17g\n",min(margins));
end

function compare(testCase,actual,expected)
error=abs(double(actual)-double(expected));
limit=max(1e-12,1e-10*abs(expected));
verifyLessThanOrEqual(testCase,error,limit);
fprintf("C1 max absolute error %.17g, max tolerance fraction %.17g\n", ...
    max(error,[],"all"),max(error./limit,[],"all"));
end

function deleteIfPresent(path)
if isfile(path), delete(path); end
end
function testMixedTrace(testCase)
% Diagnose the full mixed-space proposal trace without imposing an exact-sequence gate.
sampler=optuna.GPSampler(Seed=0,NStartupTrials=10);
study=optuna.Study(Sampler=sampler,AutoSave=false);
trace=zeros(50,4);
fits=cell(50,1);
choices=["a","b","c"];
for row=1:50
    trial=study.ask();
    x=trial.suggest_float("x1",0,1);
    mesh=trial.suggest_int("x2",0,4);
    mode=trial.suggest_categorical("x3",choices);
    state=sampler.Stream.State;
    trace(row,:)=[x,mesh,find(choices==mode)-1,state.index];
    saved=study.samplerState("gp","optuna.gp-sampler-state.v2");
    fits{row}=saved.objective_theta;
    study.tell(trial,(x-.3)^2+.15*(mesh-2)^2+.2*(mode~="b"));
end
compare(testCase,trace(1:10,:),testCase.TestData.reference.mixed_trace.points(1:10,:));
fprintf("Mixed trace MATLAB %s\n",jsonencode(struct("points",trace,"fits",{fits})));
fprintf("Mixed trace upstream %s\n",jsonencode(testCase.TestData.reference.mixed_trace));
end
