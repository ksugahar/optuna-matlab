function tests = test_optuna_scrambled_qmc
tests = functiontests(localfunctions);
end

function testSobolMatchesPinnedSciPy(testCase)
comparePoints(testCase,"sobol");
end

function testHaltonMatchesPinnedSciPy(testCase)
comparePoints(testCase,"halton");
end

function testBounds(testCase)
sobol = optuna.QMCSampler(QMCType="sobol",Scramble=true,Seed=0);
halton = optuna.QMCSampler(QMCType="halton",Scramble=true,Seed=0);
verifyError(testCase,@()sobol.unitPoints(21202,1),"optuna:QMCDimension");
verifyError(testCase,@()sobol.unitPoints(1,1,StartIndex=2^30),"optuna:QMCIndex");
verifyError(testCase,@()halton.unitPoints(1,1,StartIndex=2^31),"optuna:QMCIndex");
verifySize(testCase,sobol.unitPoints(3,0),[0 3]);
verifySize(testCase,halton.unitPoints(3,0),[0 3]);
end

function comparePoints(testCase,type)
root = fileparts(fileparts(fileparts(mfilename("fullpath"))));
pins = jsondecode(fileread(fullfile(root,"upstream.json")));
pins = pins.generation.upstream_oracle;
numpy = py.importlib.import_module("numpy");
scipy = py.importlib.import_module("scipy");
assertEqual(testCase,string(py.builtins.getattr(numpy,"__version__")),string(pins.numpy));
assertEqual(testCase,string(py.builtins.getattr(scipy,"__version__")),string(pins.scipy));
qmc = py.importlib.import_module("scipy.stats.qmc");

for seed = [0 1 47 2^31-1 2^32-1]
    sampler = optuna.QMCSampler(QMCType=type,Scramble=true,Seed=seed);
    for dimension = [1 2 3 10 40 200]
        args = pyargs("d",int32(dimension),"scramble",true,"seed",int64(seed));
        if type == "sobol"
            engine = qmc.Sobol(args);
            upstream = double(engine.random_base2(int32(10)));
        else
            engine = qmc.Halton(args);
            upstream = double(engine.random(int32(1000)));
        end
        % Prefixes of random_base2 are invariant under using a larger block.
        for count = [1 2 7 64 1000]
            compareBlock(testCase,sampler,upstream,dimension,0,count);
        end
        compareBlock(testCase,sampler,upstream,dimension,19,7);
    end
end

end

function compareBlock(testCase,sampler,upstream,dimension,startIndex,count)
actual = sampler.unitPoints(dimension,count,StartIndex=startIndex);
expected = upstream(startIndex+(1:count),:);
label = sprintf("%s seed=%g dimension=%d start=%d count=%d", ...
    sampler.QMCType,sampler.Seed,dimension,startIndex,count);
verifyEqual(testCase,typecast(actual(:),"uint64"), ...
    typecast(expected(:),"uint64"),label);
end
