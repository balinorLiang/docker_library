#!/bin/bash
# pg_ctl argument-normalizing shim for HPEDB.
#
# HPEDB's pg_ctl parses options in strict POSIX mode: every option must come
# BEFORE the subcommand. It therefore rejects the invocation form Patroni
# 4.x uses:
#
#     pg_ctl promote -D <datadir> -W
#     -> pg_ctl: too many command-line arguments (first is "-D")
#
# while the equivalent options-first form works:
#
#     pg_ctl -D <datadir> -W promote   # OK
#
# The upstream/IvorySQL pg_ctl permutes arguments and accepts both forms, so
# only HPEDB needs this shim.
#
# The shim moves the subcommand token to the end of argv (keeping every
# other argument, and its quoting, intact) and execs the real pg_ctl, which
# the Dockerfile installs next to this script as pg_ctl.real.
#
# Limitation: `pg_ctl kill <signame> <pid>` style invocations with extra bare
# arguments after the subcommand are not normalized (the trailing bare
# arguments would be moved before "kill"). Patroni never invokes pg_ctl kill.

set -u

subcommands=(init initdb start stop restart reload status promote logrotate kill)

is_subcommand() {
    local c
    for c in "${subcommands[@]}"; do
        [ "$1" = "$c" ] && return 0
    done
    return 1
}

cmd=''
opts=()
for arg in "$@"; do
    if [ -z "$cmd" ] && is_subcommand "$arg"; then
        cmd="$arg"
    else
        opts+=("$arg")
    fi
done

real="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/pg_ctl.real"
prog="${0##*/}"

if [ -z "$cmd" ]; then
    # No subcommand (e.g. --version/--help): pass argv through untouched.
    exec -a "$prog" "$real" "$@"
fi

exec -a "$prog" "$real" "${opts[@]}" "$cmd"
