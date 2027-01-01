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
for m in ok error throw replace title; do
  echo "== $m"; HOME=$PWD/build/mock/home MODE=$m timeout 200 build/mock/probe || echo "exit $?"
  f=$(find build/mock/home ~ -maxdepth 2 -name Sections-Probe-Report.txt | head -1)
  if [ $m = ok ]; then cat "$f"; else sed -n '/end of runtime/,$p' "$f" | grep -vE '^Created'; fi
done
