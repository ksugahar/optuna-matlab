function points=gpSobol(dimensions,count,seed,scipy)
%GPSOBOL Scrambled Sobol points for native GP acquisition.
% SciPy optuna/_gp/search_space.py uses a 30-bit LMS and digital shift. Its
% binary shifts and matrices are drawn in row-major order from NumPy PCG64.
if nargin<4, scipy=false; end
sobol=optuna.QMCSampler(QMCType="sobol",Scramble=false,Seed=seed);
if scipy
    width=30;
    random=optuna.internal.gpPcg64Bits(seed,dimensions*width*(width+1));
    split=dimensions*width;
    shifts=reshape(random(1:split),width,dimensions);
    matrices=reshape(random(split+1:end),width,width,dimensions);
else
    width=32;
    stream=RandStream("mt19937ar",Seed=seed);
end
raw=uint32(sobol.unitPoints(dimensions,count)*2^width);
points=zeros(count,dimensions);
for dim=1:dimensions
    result=zeros(count,1,"uint32");
    if scipy
        shift=flipud(shifts(:,dim));
        matrix=matrices(:,:,dim)';
    else
        shift=rand(stream,1,width)>=0.5;
    end
    for bit=1:width
        value=xor(logical(bitget(raw(:,dim),width+1-bit)),shift(bit));
        if scipy
            columns=find(matrix(bit,1:bit-1));
        else
            columns=find(rand(stream,1,bit-1)>=0.5);
        end
        for column=columns
            value=xor(value,logical(bitget(raw(:,dim),width+1-column)));
        end
        result=bitor(result,bitshift(uint32(value),width-bit));
    end
    points(:,dim)=double(result)/2^width;
end
end
