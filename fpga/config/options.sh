#!/bin/bash
# options.sh NAME [OPTION=value ..]: the options in fpga/config/NAME.cfg, one OPTION=value per line.  Those on the command
# line replace or add some.  An option that no RTL file knows is an error.
cd "$(dirname "$0")/../.." || exit 2
f=fpga/config/$1.cfg
shift
[ -f "$f" ] || { echo "there is no $f" >&2; exit 1; }
[ -f Tessara-RV64/rtl/files.f ] && [ -f Tessara-VG/rtl/files.f ] || { echo "submodules are missing, run: git submodule update --init" >&2; exit 1; }
{ cat Tessara-RV64/rtl/*.sv Tessara-VG/rtl/*.sv rtl/*.sv | sed -n 's/^ *`ifndef  *\([A-Z][A-Z]_[A-Z0-9_]*\).*/known \1/p'
  sed 's/#.*//; s/[[:space:]]//g; /^$/d' "$f"
  [ $# = 0 ] || printf '%s\n' "$@"
} | awk -v f="$f" '
  /^known / { known[$2] = 1; next }
  !/^[A-Z0-9_]+=[0-9]+$/ { print f ": not OPTION=number: " $0 > "/dev/stderr"; bad = 1; next }
  { split($0, a, "="); if (!(a[1] in known)) { print f ": unknown option " a[1] > "/dev/stderr"; bad = 1 }
    if (!(a[1] in v)) name[n++] = a[1]; v[a[1]] = a[2] }
  END { for (i = 0; i < n; i++) print name[i] "=" v[name[i]]; exit bad }'
