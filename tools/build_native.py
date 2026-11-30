"""Build the package-owned CPU kernel archive and the plain MSVC MEX in one CMake run.

No installation, fallback toolchain or numerical validation; the stored-oracle
checks run in MATLAB against the built MEX.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

ROOT=Path(__file__).resolve().parents[1]
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def reject_compiler_overrides(env):
    for key in ['CL','_CL_','CFLAGS','CXXFLAGS','LDFLAGS']:
        if env.get(key):raise RuntimeError('Unsupported compiler override: '+key)
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--matlab-root',type=Path,required=True)
    p.add_argument('--host-compiler',type=Path,required=True)
    p.add_argument('--build-dir',type=Path,required=True)
    a=p.parse_args();matlab=a.matlab_root.resolve();cl=a.host_compiler.resolve()
    source_sha=subprocess.check_output(['git','-C',str(ROOT),'rev-parse','HEAD'],text=True).strip()
    if subprocess.check_output(['git','-C',str(ROOT),'status','--porcelain'],text=True).strip():
        raise RuntimeError('Native build requires a clean exact source checkout')
    if os.name!='nt' or not cl.is_file() or not (matlab/'extern/include/mex.h').is_file():
        raise RuntimeError('Explicit Windows MSVC and MATLAB root paths required')
    if not re.search(r'/VC/Tools/MSVC/14[.]44[.][^/]+/bin/HostX64/x64/cl[.]exe$',cl.as_posix(),re.I):
        raise RuntimeError('MSVC14.44 x64 host path required')
    reject_compiler_overrides(os.environ)
    build=a.build_dir.resolve();build.mkdir(parents=True,exist_ok=True)
    native_sources={f.relative_to(ROOT).as_posix():sha(f) for f in sorted((ROOT/'native').glob('*')) if f.is_file()}
    recipes={name:sha(ROOT/name) for name in ['CMakeLists.txt','tools/build_native.py','tools/build_native.ps1']}
    commands=[['cmake','-S',str(ROOT),'-B',str(build),'-G','Ninja','-DCMAKE_BUILD_TYPE=Release',
               '-DCMAKE_CXX_COMPILER='+cl.as_posix(),'-DMatlab_ROOT_DIR='+matlab.as_posix()],
              ['cmake','--build',str(build),'--parallel','2','--target','optuna_mex']]
    for index,cmd in enumerate(commands):
        with (build/f'build-{index}.log').open('w',encoding='utf-8') as log:
            subprocess.run(cmd,stdout=log,stderr=subprocess.STDOUT,check=True)
    objects=[build/x.strip() for x in (build/'object-list.txt').read_text().split(';') if x.strip()]
    mex=ROOT/'matlab/optuna_mex.mexw64'
    receipt={'schema':'radia.optuna.native-build.v2','source_sha':source_sha,'recipe_hashes':recipes,
             'source_hashes':native_sources,'compiler':str(cl),'commands':commands,
             'archive_sha256':sha(build/'optuna_kernels.lib'),
             'objects':{str(f):sha(f) for f in objects},'mex_sha256':sha(mex),
             'build_route':'host-cxx-shared-library','wrapper':'plain-msvc-mex',
             'qualification':'build only; stored-oracle checks run in MATLAB'}
    (build/'native-build.json').write_text(json.dumps(receipt,indent=2),encoding='utf-8',newline='\n')
    # Public add-on provenance must not expose private host/checkout paths.
    public={k:receipt[k] for k in ['schema','source_sha','source_hashes','recipe_hashes','archive_sha256',
            'mex_sha256','build_route','wrapper']}
    public['objects']={Path(f).name:h for f,h in receipt['objects'].items()}
    (ROOT/'native_build.json').write_text(json.dumps(public,indent=2),encoding='utf-8',newline='\n')
if __name__=='__main__':main()
