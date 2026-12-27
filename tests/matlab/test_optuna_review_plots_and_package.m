function tests = test_optuna_review_plots_and_package
tests = functiontests(localfunctions);
end

function testHistoryErrorBarsUseFeasibleTrialNumbers(testCase)
first=optuna.Study(AutoSave=false);
second=optuna.Study(AutoSave=false);
first.tell(first.ask(),State="FAIL");
second.tell(second.ask(),3);
first.tell(first.ask(),State="FAIL");
second.tell(second.ask(),State="FAIL");
fig=figure(Visible="off");
cleanup=onCleanup(@() delete(fig));
ax=axes(fig);
optuna.plot_optimization_history([first,second],error_bar=true,ax=ax);
best=findobj(ax,DisplayName="Best Value");
objective=findobj(ax,DisplayName="Objective Value");
verifyEqual(testCase,best.XData,0);
verifyEqual(testCase,best.YData,3);
verifyEqual(testCase,objective.XData,0);
verifyEqual(testCase,objective.YData,3);
end

function testSliceUsesOriginalParameterName(testCase)
study=optuna.Study(AutoSave=false);
trial=study.ask();
x=trial.suggest_float("learning-rate",0,1);
study.tell(trial,x);
fig=figure(Visible="off");
cleanup=onCleanup(@() delete(fig));
ax=axes(fig);
optuna.plot_slice(study,params="learning-rate",ax=ax);
verifyEqual(testCase,string(ax.XLabel.String),"learning-rate");
end

function testPackageRejectsModifiedSourceAndStaleReceipts(testCase)
fixture=string(tempname);
mkdir(fixture);
cleanupFixture=onCleanup(@() rmdir(fixture,"s"));
repo=fileparts(fileparts(fileparts(string(mfilename("fullpath")))));
tools=fullfile(repo,"tools");
addpath(tools);
cleanupPath=onCleanup(@() rmpath(tools));
mkdir(fullfile(fixture,"matlab"));
source=fullfile(fixture,"matlab","example.m");
writeFile(source,"disp(1)");
writeFile(fullfile(fixture,"pyproject.toml"),'version = "1.0.0"');
runGit(fixture,"init -q");
runGit(fixture,"add .");
runGit(fixture,'-c user.name=Test -c user.email=test@example.org commit -qm fixture');
sha=strip(runGit(fixture,"rev-parse HEAD"));
bytes="fixture binary";
digest=java.security.MessageDigest.getInstance("SHA-256");
digest.update(uint8(char(bytes)));
hash=lower(string(reshape(dec2hex(typecast(digest.digest(),"uint8"),2).',1,[])));
receipt=struct(source_sha=sha,mex_sha256=hash, ...
    build_route="host-cxx-shared-library",wrapper="plain-msvc-mex");
writeFile(fullfile(fixture,"matlab","optuna_mex.mexw64"),bytes);
writeFile(fullfile(fixture,"matlab","optuna_mex.mexa64"),bytes);
writeFile(fullfile(fixture,"native_build.json"),jsonencode(receipt));
receipt.wrapper="plain-gcc-mex";
linuxReceipt=fullfile(fixture,"native_build_linux.json");
writeFile(linuxReceipt,jsonencode(receipt));
output=fullfile(fixture,"test.mltbx");
writeFile(source,"disp(2)");
verifyError(testCase,@() package_mltbx(fixture,output,sha),"optuna:PackageSource");
writeFile(source,"disp(1)");
extra=fullfile(fixture,"matlab","extra.m");
writeFile(extra,"disp(3)");
verifyError(testCase,@() package_mltbx(fixture,output,sha),"optuna:PackageSource");
delete(extra);
receipt.source_sha=string(repmat('0',1,40));
writeFile(linuxReceipt,jsonencode(receipt));
verifyError(testCase,@() package_mltbx(fixture,output,sha),"optuna:PackageReceipt");
verifyFalse(testCase,isfile(output));
end

function output=runGit(root,args)
[status,output]=system("git -C "+char(34)+root+char(34)+" "+args);
assert(status==0,"%s",output);
output=string(output);
end

function writeFile(path,value)
id=fopen(path,"wb");
assert(id>=0);
cleanup=onCleanup(@() fclose(id));
fwrite(id,unicode2native(char(value),"UTF-8"),"uint8");
end
