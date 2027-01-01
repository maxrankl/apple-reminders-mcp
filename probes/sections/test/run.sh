#!/bin/bash
# Runs the probe's logic against the stand-ins in Mock.m (Linux, GNUstep, clang).
set -e
cd "$(dirname "$0")/.."; rm -rf build/mock; mkdir -p build/mock/home
# The GNU runtime needs instance variables in the @interface, so move them there.
python3 - <<'P'
import re
m=open('test/Mock.m').read(); h=open('src/EventKitDecl.h').read()
for c,iv in re.findall(r'@implementation (EK\w+) (\{.*?\})\n',m):
    m=m.replace('@implementation %s %s'%(c,iv),'@implementation '+c)
    h=h.replace('@interface %s : NSObject'%c,'@interface %s : NSObject %s'%(c,iv.replace('{','{ @public',1)))
h=h.replace('#pragma once','#pragma once\n@class EKCalendar, EKSource;')
open('build/mock/Mock.m','w').write(m); open('build/mock/EventKitDecl.h','w').write(h)
import shutil; shutil.copy('src/ProbeCore.h','build/mock'); shutil.copy('src/ProbeCore.m','build/mock')
P
G=$(dirname "$(find /usr/lib/gcc -name 'libobjc.so' | head -1)")
clang $(gnustep-config --objc-flags | sed 's/-MMD -MP//') -fobjc-runtime=gcc -I"$G/include" -DPROBE_MOCK '-DREMINDERKIT=(const char*)0' -w \
  build/mock/ProbeCore.m build/mock/Mock.m -o build/mock/probe -L"$G" $(gnustep-config --base-libs)
run() {
  local home=$PWD/build/mock/home/$1; mkdir -p "$home"
  echo "== $1"; PROBE_REPORT=$home/Sections-Probe-Report.txt MODE=$1 timeout 100 build/mock/probe || echo "exit $?"
  if [ $1 = ok ]; then cat "$home"/Sections-Probe-Report.txt; else sed -n '/end of runtime/,$p' "$home"/Sections-Probe-Report.txt | grep -vE '^Created'; fi
}
for m in ok error throw replace title gap lost earlier; do run $m > build/mock/$m.txt & done; wait
cd build/mock; cat ok.txt error.txt throw.txt replace.txt title.txt gap.txt lost.txt earlier.txt
