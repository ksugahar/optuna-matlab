function points=gpSobol(dimensions,count,seed)
%GPSOBOL Scrambled Sobol points for GP candidate and normal draws.
% Apply a random lower-triangular binary transform and digital shift to the
% native Joe-Kuo sequence, without entering the Python QMC backend.
sobol=optuna.QMCSampler(QMCType="sobol",Scramble=false,Seed=seed);
raw=uint32(sobol.unitPoints(dimensions,count)*2^32);
stream=RandStream("mt19937ar",Seed=seed);
points=zeros(count,dimensions);
for dim=1:dimensions
    result=zeros(count,1,"uint32");
    shift=rand(stream,1,32)>=0.5;
    for bit=1:32
        value=xor(logical(bitget(raw(:,dim),33-bit)),shift(bit));
        columns=find(rand(stream,1,bit-1)>=0.5);
        for column=columns
            value=xor(value,logical(bitget(raw(:,dim),33-column)));
        end
        result=bitor(result,bitshift(uint32(value),32-bit));
    end
    points(:,dim)=double(result)/2^32;
end
end
