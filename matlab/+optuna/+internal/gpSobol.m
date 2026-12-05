function points=gpSobol(dimensions,count,seed,scipy)
%GPSOBOL Scrambled Sobol points for native GP acquisition.
% SciPy stats/_qmc.py uses NumPy PCG64; PyTorch quasirandom.py uses MT19937.
% Both apply a 30-bit binary lower-triangular matrix and digital shift.
if nargin<4, scipy=false; end
width=30;
numBits=dimensions*width*(width+1);
if scipy
    random=optuna.internal.gpPcg64Bits(seed,numBits);
else
    stream=optuna.internal.NumpyRandomState(seed);
    random=randi(stream,2,1,numBits)==2;
end
split=dimensions*width;
shifts=reshape(random(1:split),width,dimensions);
matrices=reshape(random(split+1:end),width,width,dimensions);
sobol=optuna.QMCSampler(QMCType="sobol",Scramble=false,Seed=seed);
raw=uint32(sobol.unitPoints(dimensions,count)*2^width);
points=zeros(count,dimensions);
for dim=1:dimensions
    result=zeros(count,1,"uint32");
    shift=flipud(shifts(:,dim));
    matrix=matrices(:,:,dim)';
    for bit=1:width
        value=xor(logical(bitget(raw(:,dim),width+1-bit)),shift(bit));
        for column=find(matrix(bit,1:bit-1))
            value=xor(value,logical(bitget(raw(:,dim),width+1-column)));
        end
        result=bitor(result,bitshift(uint32(value),width-bit));
    end
    words=double(result);
    if ~scipy && count>0 && words(1)>0
        % Torch rounds its cached first point to 24 significant bits.
        % Reproduce that rounding in double precision, with ties to even.
        quantum=max(1,2^(floor(log2(words(1)))-23));
        lower=floor(words(1)/quantum);
        remainder=words(1)-lower*quantum;
        words(1)=quantum*(lower+(remainder>quantum/2 || ...
            (remainder==quantum/2 && mod(lower,2)~=0)));
    end
    points(:,dim)=words/2^width;
end
end
