function bits=gpPcg64Bits(seed,count)
%GPPCG64BITS NumPy SeedSequence and PCG64 uint32 draws for SciPy Sobol LMS.
% Sources: numpy/random/bit_generator.pyx and src/pcg64/pcg64.h (BSD).
mask=uint64(4294967295);
pool=zeros(1,4,"uint32");
entropy=[uint32(seed),zeros(1,3,"uint32")];
hash=uint32(hex2dec("43b0d7e5"));
for index=1:4
    [pool(index),hash]=hashMix(entropy(index),hash,mask);
end
left=uint64(hex2dec("ca01f9dd"));
right=uint64(hex2dec("4973f715"));
for source=1:4
    for target=1:4
        if source~=target
            [mixed,hash]=hashMix(pool(source),hash,mask);
            a=double(bitand(left*uint64(pool(target)),mask));
            b=double(bitand(right*uint64(mixed),mask));
            value=uint32(mod(a-b,2^32));
            pool(target)=bitxor(value,bitshift(value,-16));
        end
    end
end
words=zeros(1,8,"uint32");
hash=uint32(hex2dec("8b51f9dd"));
for index=1:8
    value=bitxor(pool(mod(index-1,4)+1),hash);
    hash=uint32(bitand(uint64(hash)*uint64(hex2dec("58f38ded")),mask));
    value=uint32(bitand(uint64(value)*uint64(hash),mask));
    words(index)=bitxor(value,bitshift(value,-16));
end
state=toLimbs(words([3 4 1 2]));
increment=toLimbs(words([7 8 5 6]));
increment=withCarry(2*increment+[1,zeros(1,7)]);
multiplier=reshape(hex2dec(["f645","9fcc","df64","4385","5da4","1fc6","ed05","2360"]),1,[]);
state=withCarry(state+increment);
state=advance(state,increment,multiplier);
bits=false(1,count);
for index=1:2:count
    state=advance(state,increment,multiplier);
    low=pack(state(1:4));
    high=pack(state(5:8));
    word=bitxor(low,high);
    rotation=double(bitshift(high,-58));
    word=bitor(bitshift(word,-rotation),bitshift(word,64-rotation));
    % NumPy's bounded 32-bit generator scales each half into [0,2).
    bits(index)=bitget(word,32);
    if index<count
        bits(index+1)=bitget(word,64);
    end
end
end

function [value,hash]=hashMix(value,hash,mask)
value=bitxor(value,hash);
hash=uint32(bitand(uint64(hash)*uint64(hex2dec("931e8875")),mask));
value=uint32(bitand(uint64(value)*uint64(hash),mask));
value=bitxor(value,bitshift(value,-16));
end

function limbs=toLimbs(words)
limbs=reshape([double(bitand(words,65535));double(bitshift(words,-16))],1,[]);
end

function state=advance(state,increment,multiplier)
products=conv(state,multiplier);
state=withCarry(products(1:8)+increment);
end

function result=withCarry(limbs)
for i=1:7
    limbs(i+1)=limbs(i+1)+floor(limbs(i)/65536);
end
result=mod(limbs,65536);
end

function word=pack(limbs)
word=uint64(0);
for i=4:-1:1
    word=bitor(bitshift(word,16),uint64(limbs(i)));
end
end
