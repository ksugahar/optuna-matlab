"""Build the package-owned CPU kernel archive and the plain MEX in one CMake run.

No installation, fallback toolchain or numerical validation; the stored-oracle
checks run in MATLAB against the built MEX.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys

ROOT=Path(__file__).resolve().parents[1]
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def reject_compiler_overrides(env):
    for key in ['CL','_CL_','CFLAGS','CXXFLAGS','LDFLAGS']:
        if env.get(key):raise RuntimeError('Unsupported compiler override: '+key)
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--matlab-root',type=Path,required=True)
    p.add_argument('--host-compiler',type=Path)
    p.add_argument('--build-dir',type=Path,required=True)
    a=p.parse_args()
    matlab=a.matlab_root.resolve()
    if not (matlab/'extern/include/mex.h').is_file():
        raise RuntimeError('Explicit MATLAB root path required')
    status_args=['git','-C',str(ROOT),'status','--porcelain']
    if os.name=='nt':
        if a.host_compiler is None or not a.host_compiler.is_file():
            raise RuntimeError('Explicit Windows MSVC path required')
        compiler=a.host_compiler.resolve()
        if not re.search(r'/VC/Tools/MSVC/14[.]44[.][^/]+/bin/HostX64/x64/cl[.]exe$',compiler.as_posix(),re.I):
            raise RuntimeError('MSVC14.44 x64 host path required')
        mex_suffix, archive, wrapper = 'mexw64', 'optuna_kernels.lib', 'plain-msvc-mex'
    elif sys.platform=='linux' and platform.machine()=='x86_64':
        if a.host_compiler is not None:
            raise RuntimeError('Linux uses the system GCC 11 C++ compiler')
        compiler=Path('/usr/bin/g++-11')
        if not compiler.is_file():
            raise RuntimeError(f'Required GCC 11 compiler missing: {compiler}')
        mex_suffix, archive, wrapper = 'mexa64', 'liboptuna_kernels.a', 'plain-gcc-mex'
        # A previous build leaves this generated binary outside the tracked source.
        status_args.extend(['--', '.', ':(exclude)matlab/optuna_mex.mexa64'])
        if subprocess.check_output(['git','-C',str(ROOT),'ls-files','--','matlab/optuna_mex.mexa64'],text=True).strip():
            raise RuntimeError('The Linux MEX must be generated from source')
    else:
        raise RuntimeError('Unsupported native build platform')
    source_sha=subprocess.check_output(['git','-C',str(ROOT),'rev-parse','HEAD'],text=True).strip()
    if subprocess.check_output(status_args,text=True).strip():
        raise RuntimeError('Native build requires a clean exact source checkout')
    reject_compiler_overrides(os.environ)
    build=a.build_dir.resolve();build.mkdir(parents=True,exist_ok=True)
    native_sources={f.relative_to(ROOT).as_posix():sha(f) for f in sorted((ROOT/'native').glob('*')) if f.is_file()}
    recipes={name:sha(ROOT/name) for name in ['CMakeLists.txt','tools/build_native.py','tools/build_native.ps1']}
    if mex_suffix=='mexa64':
        recipes['buildOptunaMex.m']=sha(ROOT/'buildOptunaMex.m')
    commands=[['cmake','-S',str(ROOT),'-B',str(build),'-G','Ninja','-DCMAKE_BUILD_TYPE=Release',
               '-DCMAKE_CXX_COMPILER='+compiler.as_posix(),'-DMatlab_ROOT_DIR='+matlab.as_posix()],
              ['cmake','--build',str(build),'--parallel','2','--target','optuna_mex']]
    for index,cmd in enumerate(commands):
        log_path=build/f'build-{index}.log'
        try:
            with log_path.open('w',encoding='utf-8') as log:
                subprocess.run(cmd,stdout=log,stderr=subprocess.STDOUT,check=True)
        except subprocess.CalledProcessError:
            print(log_path.read_text(encoding='utf-8',errors='replace'),file=sys.stderr)
            raise
    objects=[build/x.strip() for x in (build/'object-list.txt').read_text().split(';') if x.strip()]
    mex=ROOT/'matlab'/('optuna_mex.'+mex_suffix)
    receipt={'schema':'optuna.native-build.v2','source_sha':source_sha,'recipe_hashes':recipes,
             'source_hashes':native_sources,'compiler':str(compiler),'commands':commands,
             'archive_sha256':sha(build/archive),
             'objects':{str(f):sha(f) for f in objects},'mex_sha256':sha(mex),
             'build_route':'host-cxx-shared-library','wrapper':wrapper,
             'qualification':'build only; stored-oracle checks run in MATLAB'}
    (build/'native-build.json').write_text(json.dumps(receipt,indent=2),encoding='utf-8',newline='\n')
    # Public add-on provenance must not expose private host/checkout paths.
    public={k:receipt[k] for k in ['schema','source_sha','source_hashes','recipe_hashes','archive_sha256',
            'mex_sha256','build_route','wrapper']}
    public['objects']={Path(f).name:h for f,h in receipt['objects'].items()}
    public_name = 'native_build.json' if mex_suffix == 'mexw64' else 'native_build_linux.json'
    (build / public_name).write_text(json.dumps(public, indent=2), encoding='utf-8', newline='\n')
    if mex_suffix == 'mexw64':
        (ROOT / public_name).write_bytes((build / public_name).read_bytes())
if __name__=='__main__':main()
