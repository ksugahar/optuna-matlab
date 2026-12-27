function run_gp_benchmark(upstreamPath,outputPath)
%RUN_GP_BENCHMARK Compare matched seed suites against the live oracle.
oracle=jsondecode(fileread(upstreamPath));
names=string(fieldnames(oracle));
result=struct();
for name=reshape(names,1,[])
    baseline=oracle.(name);
    seeds=[baseline.runs.seed];
    assert(isequal(sort(seeds(:)).',0:19),"optuna:GPBenchmarkSeeds", ...
        "%s requires exactly one upstream outcome per seed from 0 through 19.",name);
    records=repmat(struct("seed",0,"best",0,"seconds",0),20,1);
    for seed=0:19
        records(seed+1)=runCase(name,seed);
        fprintf("%s seed=%d best=%.17g seconds=%.3f\n",name,seed, ...
            records(seed+1).best,records(seed+1).seconds);
    end
    direction=1;
    if name=="two_objective", direction=-1; end
    [~,pairedRows]=ismember([records.seed],seeds);
    pairedError=[records.best]-[baseline.runs(pairedRows).best];
    upstreamMedian=median([baseline.runs.best]);
    nativeMedian=median([records.best]);
    allowanceFloor=1e-6;
    allowance=max(0.05*max(0,direction*(upstreamMedian-baseline.optimum)),allowanceFloor);
    margin=allowance-direction*(nativeMedian-upstreamMedian);
    result.(name)=struct("native",records,"upstream",baseline.runs, ...
        "paired_seeds",[records.seed],"paired_native_minus_upstream",pairedError, ...
        "paired_max_absolute_error",max(abs(pairedError)), ...
        "optimum",baseline.optimum,"native_median",nativeMedian, ...
        "upstream_median",upstreamMedian,"allowance",allowance,"allowance_floor",allowanceFloor,"margin",margin, ...
        "passed",margin>=0);
end
fid=fopen(outputPath,"w","n","UTF-8");
assert(fid>=0,"optuna:GPBenchmarkOutput","Cannot write benchmark evidence.");
cleanup=onCleanup(@()fclose(fid));
fprintf(fid,"%s\n",jsonencode(result,PrettyPrint=true));
clear cleanup
for name=reshape(names,1,[])
    assert(result.(name).passed,"optuna:GPBenchmarkMargin", ...
        "%s margin %.17g failed.",name,result.(name).margin);
end
end

function record=runCase(name,seed)
multi=name=="two_objective";
sampler=optuna.GPSampler(Seed=seed,NStartupTrials=10,Backend="matlab-native");
study=optuna.Study(Sampler=sampler,Directions=repmat("minimize",1,1+multi),AutoSave=false);
values=nan(50,1+multi);
valid=true(50,1);
started=tic;
for index=1:50
    trial=study.ask();
    switch name
        case "branin"
            x=trial.suggest_float("x1",-5,10);
            y=trial.suggest_float("x2",0,15);
            values(index)=(y-5.1*x^2/(4*pi^2)+5*x/pi-6)^2+10*(1-1/(8*pi))*cos(x)+10;
        case "hartmann6"
            x=continuous(trial,6,0,1);
            a=[10 3 17 3.5 1.7 8; .05 10 17 .1 8 14; 3 3.5 1.7 10 17 8; 17 8 .05 10 .1 14];
            p=1e-4*[1312 1696 5569 124 8283 5886; 2329 4135 8307 3736 1004 9991; ...
                2348 1451 3522 2883 3047 6650; 4047 8828 8732 5743 1091 381];
            values(index)=-[1 1.2 3 3.2]*exp(-sum(a.*(x-p).^2,2));
        case "rosenbrock5"
            x=continuous(trial,5,-2,2);
            values(index)=sum(100*(x(2:end)-x(1:end-1).^2).^2+(1-x(1:end-1)).^2);
        case "mixed"
            x=trial.suggest_float("x1",0,1);
            mesh=trial.suggest_int("x2",0,4);
            mode=trial.suggest_categorical("x3",["a","b","c"]);
            values(index)=(x-.3)^2+.15*(mesh-2)^2+.2*(mode~="b");
        case "constrained"
            x=continuous(trial,2,0,1);
            trial.set_constraint("budget",sum(x)-1.2);
            valid(index)=sum(x)<=1.2;
            values(index)=(x(1)-.25)^2+(x(2)-.75)^2;
        case "two_objective"
            x=continuous(trial,2,0,1);
            values(index,:)=[x(1),1-x(1)]+x(2)^2;
    end
    study.tell(trial,values(index,:));
end
if multi
    best=0;
    bottom=2;
    front=sortrows(values);
    for index=1:size(front,1)
        if front(index,2)<bottom
            best=best+(2-front(index,1))*(bottom-front(index,2));
            bottom=front(index,2);
        end
    end
else
    best=min(values(valid));
end
record=struct("seed",seed,"best",best,"seconds",toc(started));
end

function x=continuous(trial,dims,lo,hi)
x=zeros(1,dims);
for dim=1:dims
    x(dim)=trial.suggest_float("x"+dim,lo,hi);
end
end
