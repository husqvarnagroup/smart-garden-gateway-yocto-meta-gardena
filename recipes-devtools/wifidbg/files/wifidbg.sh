#!/bin/sh
# Samples memory reclaim counters and the state of wpa_supplicant once per
# second, to see why Wi-Fi drops or why a rekey is answered too late. The
# samples are only written to stdout when something interesting happens.
# Otherwise they are discarded. In the service, stdout goes to the journal:
#
#     journalctl -u wifidbg
#
# The last 2-4 minutes of samples are kept in a.csv and b.csv in the runtime
# directory of the service, /run/wifidbg. Outside the service, /tmp/wifidbg is
# used.
# wpa_supplicant normally sleeps and handles a rekey with about 1 tick of CPU
# time. An episode of activity starts when it uses CPU time, takes a major
# page fault or is running or in D state. It ends after 2 samples without any
# of these. An event fires when wpa_supplicant takes WIFIDBG_MAJFLT major page
# faults or WIFIDBG_TICKS ticks of CPU time within one episode, or stays
# active for WIFIDBG_DURATION seconds. An event also fires when wlan0 loses
# its carrier, and when a sample is more than WIFIDBG_STALL seconds late.
#
# After an event, 15 more samples are taken. Another event within that time
# extends the window, up to 60 s after the start of the episode. Then the
# samples from 20 s before the start of the
# episode up to the end of the window are logged. They are preceded by a
# summary of the 60 s before the episode, to show earlier reclaim and
# eviction. The resident set of wpa_supplicant per mapped file is logged as
# well.
#
# To show which processes ran, the CPU time, major page faults and RSS of all
# processes are recorded every 10 s, and when an event fires. The processes
# that were busy in the 10-20 s up to the first and up to the last event of a
# window are logged. The same is logged for the time from the last event to
# the end of the window.
#
# At most WIFIDBG_MAX_EVENTS events are logged per hour.
#
# The first line of an event gives the uptime of the first trigger and the
# uptime when the event is logged (logged=). The journal time of the line is
# the time of logging, so the samples can be mapped to wall time with it.
#
# Block I/O delay accounting is enabled at start with kernel.task_delayacct,
# so that wpa_blkio is counted. The start line shows whether that worked
# (delayacct=).
#
# Counter columns are deltas to the previous sample. Gaps in the uptime column
# mean the sampler itself did not get to run, which is part of the result.
#
# Columns:
#   uptime_s           seconds since boot, from /proc/uptime
#   load1, runnable    1 min load average and runnable tasks, from /proc/loadavg
#   mem_free_kb        MemFree
#   mem_avail_kb       MemAvailable
#   allocstall         direct reclaim entries (allocstall_normal + _movable)
#   pgscan_direct      pages scanned in direct reclaim
#   pgsteal_direct     pages reclaimed in direct reclaim
#   pgscan_kswapd      pages scanned by kswapd
#   direct_throttle    pgscan_direct_throttle
#   refault_file       workingset_refault_file, evicted pages read back
#   pgmajfault         major page faults, all processes
#   wpa_state          R, S or D for wpa_supplicant, - if it is not running
#   wpa_majflt         major page faults of wpa_supplicant
#   wpa_utime          user time of wpa_supplicant in ticks of 10 ms
#   wpa_stime          system time of wpa_supplicant, including page faults
#   wpa_syscall        system call wpa_supplicant is in, from /proc/<pid>/syscall
#                      (MIPS o32 numbers, 4413 is pselect6_time64), "running"
#                      if it is in user space, -1 if it is blocked outside a
#                      system call, e.g. in a page fault. In D state it often
#                      shows a stale number with a pointer as first argument,
#                      most likely during a page fault.
#   wpa_arg0           first argument of that system call, usually the fd
#   ca_mem_kb          memory.current of cloudadapter.service, 0 if it is not
#                      running
#   carrier            1 if wlan0 has carrier, otherwise 0
#   healthcheck        1 while healthcheck.service is running
#   oom_kill           processes killed by the OOM killer
#   wpa_rss_kb         resident set of wpa_supplicant, from /proc/<pid>/statm
#   wpa_file_kb        resident shared pages of wpa_supplicant, mostly its
#                      binary and libraries
#   wpa_runwait_ms     time wpa_supplicant was runnable but waited for the CPU,
#                      from /proc/<pid>/schedstat
#   wpa_blkio          time wpa_supplicant waited for block I/O in ticks of
#                      10 ms, e.g. when a major page fault reads from flash

set -u

: "${WIFIDBG_MAJFLT:=5}"
: "${WIFIDBG_TICKS:=50}"
: "${WIFIDBG_DURATION:=3}"
: "${WIFIDBG_STALL:=3}"
: "${WIFIDBG_MAX_EVENTS:=12}"

RUN_DIR=${RUNTIME_DIRECTORY:-/tmp/wifidbg}
RING_LINES=120
PRE_SECONDS=20
SUMMARY_SECONDS=60
POST_SAMPLES=15
# The ring keeps at least RING_LINES samples, and the summary needs the
# SUMMARY_SECONDS before the start of the episode. A longer window would lose
# them before the event is logged.
WINDOW_SECONDS=$((RING_LINES - SUMMARY_SECONDS))
IDLE_SAMPLES=2
SNAP_SECONDS=10
PROCS_LINES=15
HC_CGROUP=/sys/fs/cgroup/system.slice/healthcheck.service
CA_CGROUP=/sys/fs/cgroup/system.slice/cloudadapter.service

HEADER="uptime_s,load1,runnable,mem_free_kb,mem_avail_kb,allocstall,pgscan_direct,pgsteal_direct,pgscan_kswapd,direct_throttle,refault_file,pgmajfault,wpa_state,wpa_majflt,wpa_utime,wpa_stime,wpa_syscall,wpa_arg0,ca_mem_kb,carrier,healthcheck,oom_kill,wpa_rss_kb,wpa_file_kb,wpa_runwait_ms,wpa_blkio"


# wpa_supplicant can be restarted, so its PID is looked up again whenever the
# old one is gone.
wpa_pid=
find_wpa() {
    wpa_pid=
    for p in /proc/[0-9]*; do
        read -r comm <"$p/comm" 2>/dev/null || continue
        if [ "$comm" = wpa_supplicant ]; then
            wpa_pid=${p#/proc/}
            break
        fi
    done
}

# Reads the PID of wpa_supplicant, 0 if it is not running, from stdin and
# prints one sample per PID. The comm field of wpa_supplicant has no spaces,
# so plain field splitting works for its stat file. Pages are 4 kB. The exec
# makes the PID of the background job the PID of awk.
sampler() {
    exec awk -v hc="$HC_CGROUP/cgroup.procs" -v ca="$CA_CGROUP/memory.current" '
        function line(f,   l) {
            l = ""
            if ((getline l <f) <= 0) l = ""
            close(f)
            return l
        }
        {
            pid = $1
            split(line("/proc/uptime"), f, " ")
            uptime = f[1]
            split(line("/proc/loadavg"), f, " ")
            load1 = f[1]
            runnable = f[4]; sub("/.*", "", runnable)

            mem_free = 0; mem_avail = 0
            while ((getline <"/proc/meminfo") > 0) {
                if ($1 == "MemFree:") mem_free = $2
                if ($1 == "MemAvailable:") { mem_avail = $2; break }
            }
            close("/proc/meminfo")

            # oom_kill comes last of the counters that are used.
            allocstall = 0
            while ((getline <"/proc/vmstat") > 0) {
                if ($1 in v) {
                    v[$1] = $2
                    if ($1 == "oom_kill") break
                } else if (index($1, "allocstall_") == 1) {
                    allocstall += $2
                }
            }
            close("/proc/vmstat")

            state = "-"; majflt = 0; utime = 0; stime = 0
            syscall = "-"; arg0 = "-"; rss = 0; file = 0; runwait = 0; blkio = 0
            if (pid > 0 && split(line("/proc/" pid "/stat"), f, " ") >= 15) {
                state = f[3]; majflt = f[12]; utime = f[14]; stime = f[15]
                blkio = f[42] + 0
                split(line("/proc/" pid "/schedstat"), f, " ")
                runwait = f[2] + 0
                split(line("/proc/" pid "/syscall"), f, " ")
                syscall = f[1]
                if (syscall != "running") arg0 = f[2]
                split(line("/proc/" pid "/statm"), f, " ")
                rss = f[2] * 4; file = f[3] * 4
            }

            carrier = line("/sys/class/net/wlan0/carrier") + 0
            ca_mem = int(line(ca) / 1024)
            healthcheck = ((getline l <hc) >= 0) ? 1 : 0
            close(hc)

            if (n++ == 0) {
                for (k in v) p[k] = v[k]
                p_allocstall = allocstall
                p_majflt = majflt; p_utime = utime; p_stime = stime
                p_runwait = runwait; p_blkio = blkio
            }
            # A restarted wpa_supplicant starts its counters at zero again.
            if (majflt < p_majflt || runwait < p_runwait) {
                p_majflt = 0; p_utime = 0; p_stime = 0; p_runwait = 0; p_blkio = 0
            }

            printf "%s,%s,%s,%d,%d,%d,", uptime, load1, runnable, mem_free, mem_avail, allocstall - p_allocstall
            printf "%d,%d,", v["pgscan_direct"] - p["pgscan_direct"], v["pgsteal_direct"] - p["pgsteal_direct"]
            printf "%d,%d,", v["pgscan_kswapd"] - p["pgscan_kswapd"], v["pgscan_direct_throttle"] - p["pgscan_direct_throttle"]
            printf "%d,%d,", v["workingset_refault_file"] - p["workingset_refault_file"], v["pgmajfault"] - p["pgmajfault"]
            printf "%s,%d,%d,%d,%s,%s,", state, majflt - p_majflt, utime - p_utime, stime - p_stime, syscall, arg0
            printf "%d,%d,%d,%d,%d,%d,", ca_mem, carrier, healthcheck, v["oom_kill"] - p["oom_kill"], rss, file
            printf "%d,%d\n", (runwait - p_runwait) / 1000000, blkio - p_blkio
            fflush()

            for (k in v) p[k] = v[k]
            p_allocstall = allocstall
            p_majflt = majflt; p_utime = utime; p_stime = stime
            p_runwait = runwait; p_blkio = blkio
        }
        BEGIN {
            split("pgscan_direct pgsteal_direct pgscan_kswapd pgscan_direct_throttle workingset_refault_file pgmajfault oom_kill", keys, " ")
            for (i in keys) v[keys[i]] = 0
        }
    '
}

# Prints the resident kB of each file mapped by wpa_supplicant.
print_wpa_smaps() {
    [ -n "$wpa_pid" ] || return 0
    awk '
        /^[0-9a-f]+-[0-9a-f]+ / { f = (NF >= 6) ? $6 : "[anon]"; sub(".*/", "", f) }
        /^Rss:/ { rss[f] += $2 }
        END { for (f in rss) if (rss[f] > 0) printf "%s=%d\n", f, rss[f] }
    ' "/proc/$wpa_pid/smaps" 2>/dev/null
}

# Writes one line per process to the file $1, with the PID, comm, state,
# utime + stime in ticks, major page faults and RSS in kB. The comm field can
# contain spaces and parentheses, so the fields are taken from after the last
# ")". Pages are 4 kB. A single awk process for all of them keeps this cheap.
snap_procs() {
    cat /proc/[0-9]*/stat 2>/dev/null | awk '{
        o = index($0, "("); c = length($0)
        while (c > o && substr($0, c, 1) != ")") c--
        comm = substr($0, o + 1, c - o - 1); gsub(/ /, "_", comm)
        split(substr($0, c + 2), f, " ")
        print $1, comm, f[1], f[12] + f[13], f[10], f[22] * 4
    }' >"$1"
}

# Prints the processes that used CPU time, took major page faults, grew by
# 256 kB or more, or were running or in D state between the snapshots $1 and
# $2. At most PROCS_LINES of them are printed, those with most CPU time first.
# The unit is the last part of the cgroup path, - for kernel threads.
print_procs() {
    echo "--- processes uptime=$3..$4"
    echo "ticks,majflt,rss_delta_kb,rss_kb,state,pid,comm,unit"
    awk '
        NR == FNR { t[$1] = $4; m[$1] = $5; s[$1] = $6; next }
        {
            dt = $4 - t[$1]; dm = $5 - m[$1]; ds = $6 - s[$1]
            if (dt > 0 || dm > 0 || ds >= 256 || $3 == "R" || $3 == "D")
                printf "%d,%d,%d,%d,%s,%d,%s\n", dt, dm, ds, $6, $3, $1, $2
        }
    ' "$1" "$2" | sort -t, -k1,1nr -k2,2nr | head -n "$PROCS_LINES" | awk -F, '{
        unit = "-"; f = "/proc/" $6 "/cgroup"
        if ((getline l < f) > 0) { sub(".*/", "", l); if (l != "") unit = l }
        close(f)
        print $0 "," unit
    }'
}

# Prints the reasons separated by commas.
join_reasons() {
    (
        # shellcheck disable=SC2086
        set -- $reasons
        IFS=,
        echo "$*"
    )
}

# Prints one line with the sums of the reclaim counters, the lowest
# MemAvailable and the change of wpa_file_kb in the SUMMARY_SECONDS before the
# start of the episode.
print_summary() {
    awk -F, -v from=$((event_start - SUMMARY_SECONDS)) -v to="$event_start" \
        -v secs="$SUMMARY_SECONDS" '
        $1 >= from && $1 < to {
            if (n++ == 0) { first_file = $24; min_avail = $5 }
            allocstall += $6; refault += $11; majflt += $12; wpa_majflt += $14
            if ($5 < min_avail) min_avail = $5
            last_file = $24
        }
        END {
            printf "--- %d s before: samples=%d allocstall=%d refault_file=%d", secs, n, allocstall, refault
            printf " pgmajfault=%d wpa_majflt=%d min_mem_avail_kb=%d", majflt, wpa_majflt, min_avail
            printf " wpa_file_kb=%d->%d\n", first_file, last_file
        }
    ' "$prev" "$cur"
}

save_event() {
    echo "=== uptime=$event_up logged=$up reason=$(join_reasons)"
    print_summary
    echo "$HEADER"
    awk -F, -v from="$event_from" '$1 >= from' "$prev" "$cur"
    cat "$RUN_DIR/procs" "$RUN_DIR/procs_last"
    if [ "$up" -gt "$trig_up" ]; then
        snap_procs "$RUN_DIR/end"
        print_procs "$RUN_DIR/trig" "$RUN_DIR/end" "$trig_up" "$up"
    fi
    : >"$RUN_DIR/procs"
    : >"$RUN_DIR/procs_last"
    echo "--- wpa_supplicant resident kB per file"
    print_wpa_smaps
}

# Busybox sh reads files one byte at a time, so the files are read by one awk
# process that runs as long as the script. The FIFOs are opened for reading
# and writing, so that opening them does not block. They are removed once
# open, so that nothing else can read from them and take a request or a
# sample. The script waits by reading the tick FIFO with a timeout, which
# avoids a sleep process per sample.
mkdir -p "$RUN_DIR"
mkfifo "$RUN_DIR/tick" "$RUN_DIR/req" "$RUN_DIR/resp"
exec 3<>"$RUN_DIR/tick" 4<>"$RUN_DIR/req" 5<>"$RUN_DIR/resp"
sampler <&4 >&5 &
sampler_pid=$!
rm "$RUN_DIR/tick" "$RUN_DIR/req" "$RUN_DIR/resp"
trap 'kill "$sampler_pid"; rm -rf "$RUN_DIR"' EXIT
trap 'exit 0' INT TERM
OLD_IFS=$IFS
cur=$RUN_DIR/a.csv
prev=$RUN_DIR/b.csv
: >"$cur"
: >"$prev"
lines=0

read -r uptime _ </proc/uptime
read -r hostname </proc/sys/kernel/hostname
# The subshell keeps the variables of os-release out of the script.
# shellcheck source=/dev/null
distro=$(. /etc/os-release && echo "$VERSION_ID")
# Kernels before 5.14 have no such sysctl. They count block I/O delay by
# default.
echo 1 2>/dev/null >/proc/sys/kernel/task_delayacct
delayacct=-
[ -r /proc/sys/kernel/task_delayacct ] &&
    read -r delayacct </proc/sys/kernel/task_delayacct
echo "=== uptime=${uptime%.*} start hostname=$hostname distro=$distro kernel=$(uname -r)" \
    "majflt=$WIFIDBG_MAJFLT ticks=$WIFIDBG_TICKS" \
    "duration=$WIFIDBG_DURATION stall=$WIFIDBG_STALL delayacct=$delayacct"

find_wpa
p_carrier=0
p_up_cs=
: >"$RUN_DIR/procs"
: >"$RUN_DIR/procs_last"
snap_procs "$RUN_DIR/base_old"
cp "$RUN_DIR/base_old" "$RUN_DIR/base_new"
base_up=${uptime%.*} base_old_up=$base_up trig_up=0

episode=0 ep_start=0 ep_majflt=0 ep_ticks=0 ep_idle=0 ep_fired=0
post=-1 reasons='' event_start=0 event_from=0 event_up=0
hour_start=0 hour_events=0

while :; do
    if [ -z "$wpa_pid" ] || [ ! -r "/proc/$wpa_pid/stat" ]; then
        find_wpa
    fi
    echo "${wpa_pid:-0}" >&4
    IFS= read -r sample <&5
    echo "$sample" >>"$cur"
    IFS=,
    # shellcheck disable=SC2086
    set -- $sample
    IFS=$OLD_IFS
    uptime=$1 wpa_state=${13} d_majflt=${14} d_utime=${15} d_stime=${16}
    carrier=${20}

    up=${uptime%.*}
    up_cs=$up${uptime#*.}
    trigger=

    if [ -n "$p_up_cs" ] &&
        [ $((up_cs - p_up_cs)) -gt $(((WIFIDBG_STALL + 1) * 100)) ]; then
        trigger="$trigger stall"
    fi
    p_up_cs=$up_cs

    if [ "$p_carrier" = 1 ] && [ "$carrier" = 0 ]; then
        trigger="$trigger carrier"
    fi
    p_carrier=$carrier

    case $wpa_state in
        R | D) active=1 ;;
        *) active=0 ;;
    esac
    [ "$d_majflt" -gt 0 ] && active=1
    [ $((d_utime + d_stime)) -gt 0 ] && active=1

    if [ "$active" = 1 ]; then
        if [ "$episode" = 0 ]; then
            episode=1 ep_start=$up ep_majflt=0 ep_ticks=0 ep_fired=0
        fi
        ep_majflt=$((ep_majflt + d_majflt))
        ep_ticks=$((ep_ticks + d_utime + d_stime))
        ep_idle=0
        if [ "$ep_fired" = 0 ]; then
            reason=
            [ "$ep_majflt" -ge "$WIFIDBG_MAJFLT" ] && reason="$reason majflt"
            [ "$ep_ticks" -ge "$WIFIDBG_TICKS" ] && reason="$reason ticks"
            [ $((up - ep_start)) -ge "$WIFIDBG_DURATION" ] &&
                reason="$reason duration"
            if [ -n "$reason" ]; then
                trigger="$trigger$reason"
                ep_fired=1
            fi
        fi
    elif [ "$episode" = 1 ]; then
        ep_idle=$((ep_idle + 1))
        [ "$ep_idle" -ge "$IDLE_SAMPLES" ] && episode=0
    fi

    accepted=0
    if [ -n "$trigger" ]; then
        if [ "$post" -ge 0 ]; then
            for r in $trigger; do
                case " $reasons " in
                    *" $r "*) ;;
                    *) reasons="$reasons $r" ;;
                esac
            done
            post=$POST_SAMPLES accepted=1
        else
            if [ $((up - hour_start)) -ge 3600 ]; then
                hour_start=$up hour_events=0
            fi
            reasons=$trigger
            if [ "$hour_events" -ge "$WIFIDBG_MAX_EVENTS" ]; then
                echo "=== uptime=$up suppressed reason=$(join_reasons)"
            else
                hour_events=$((hour_events + 1))
                event_up=$up
                event_start=$up
                [ "$episode" = 1 ] && event_start=$ep_start
                event_from=$((event_start - PRE_SECONDS))
                post=$POST_SAMPLES accepted=1
            fi
        fi
    fi

    # The snapshot is compared with the older one of the two periodic
    # snapshots. Only the tables for the first and the last event are kept.
    if [ "$accepted" = 1 ]; then
        limit=$((event_start + WINDOW_SECONDS - up))
        [ "$post" -gt "$limit" ] && post=$limit
        [ "$post" -lt 0 ] && post=0
        snap_procs "$RUN_DIR/trig"
        procs=$RUN_DIR/procs_last
        [ -s "$RUN_DIR/procs" ] || procs=$RUN_DIR/procs
        print_procs "$RUN_DIR/base_old" "$RUN_DIR/trig" "$base_old_up" "$up" \
            >"$procs"
        trig_up=$up
    fi

    if [ "$post" -eq 0 ]; then
        save_event
    fi
    [ "$post" -ge 0 ] && post=$((post - 1))

    if [ $((up - base_up)) -ge "$SNAP_SECONDS" ]; then
        mv "$RUN_DIR/base_new" "$RUN_DIR/base_old"
        base_old_up=$base_up
        snap_procs "$RUN_DIR/base_new"
        base_up=$up
    fi

    lines=$((lines + 1))
    if [ "$lines" -ge "$RING_LINES" ]; then
        mv "$cur" "$prev"
        : >"$cur"
        lines=0
    fi

    # Busybox sh supports read -t.
    # shellcheck disable=SC3045
    read -r -t 1 _ <&3
done
