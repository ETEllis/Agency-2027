#!/usr/bin/env python3
"""Collect installed dependency notices from the exact binary metadata."""
import re
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

def go(*args):
    return subprocess.check_output(["go", *args],text=True).strip()
def escape(name):
    return re.sub("[A-Z]",lambda m:"!"+m.group(0).lower(),name)

def build(binaries):
    modules=set()
    for binary in binaries:
        for line in go("version","-m",binary).splitlines():
            fields=line.strip().split("\t")
            if fields[0] in ["dep","=>"] and len(fields)>=3:
                modules.add((fields[1],fields[2]))
    texts=defaultdict(list)
    missing=[]
    root=Path(go("env","GOMODCACHE"))
    for name,version in sorted(modules):
        folder=root/(escape(name)+"@"+escape(version))
        if not folder.is_dir():
            missing.append(name+" "+version)
            continue
        docs=[p for p in sorted(folder.iterdir()) if p.is_file() and re.fullmatch(r"(?i)(license|licence|notice|copying|copyright)([._-][a-z0-9.-]+)?",p.name)]
        if not docs:missing.append(name+" "+version)
        for path in docs:
            texts[path.read_text(encoding="utf-8",errors="replace").strip()].append(name+" "+version+" / "+path.name)
    goroot=Path(go("env","GOROOT"))
    license_file=next(p for p in [goroot/"LICENSE",goroot.parent/"LICENSE"] if p.is_file())
    texts[license_file.read_text().strip()].append("Go standard library / LICENSE")
    fonts=Path(__file__).resolve().parents[1]/"internal/studio/web"
    for path in sorted([*fonts.glob("*-OFL.txt"), *fonts.glob("*-LICENSE.txt")]):
        texts[path.read_text().strip()].append(path.name)
    lines=["Agency / third-party notices", "License and attribution files distributed with linked Go modules, bundled fonts and web components. Identical notices are grouped.", ""]
    for body,names in texts.items():
        lines.extend(["-"*72,*names,"",body,""])
    if missing:
        print("Review modules missing root notices:",*missing,sep="\n",file=sys.stderr)
    print(f"{len(modules)} Go dependencies, {len(texts)} distinct texts, {len(missing)} missing",file=sys.stderr)
    return "\n".join(line.rstrip() for line in "\n".join(lines).splitlines()).strip()+"\n",missing

if __name__=="__main__":
    if len(sys.argv)<2:raise SystemExit("Pass at least one compiled binary.")
    text,missing=build(sys.argv[1:])
    sys.stdout.write(text)
    if missing:raise SystemExit(1)
