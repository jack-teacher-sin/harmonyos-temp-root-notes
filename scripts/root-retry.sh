#!/system/bin/sh
# root-retry.sh - try the root flow several times in the same boot.
#
#   sh /data/local/tmp/root-retry.sh [rounds]
#
# Why: the exploit is a UAF race.  A single failure is often transient, and
# root-once.sh exits after one failed round.  This wrapper repeats the round
# (each round already does the exploit's own internal retries) before giving
# up, without rebooting in between.
#
# Note: if root-once.sh decides the boot is poisoned it reboots the phone
# itself; that is intentional and this script will simply not continue.

TMP=/data/local/tmp
ROUNDS=${1:-4}
LOG=$TMP/root-retry.log

log() { echo "[root-retry $(date +%H:%M:%S)] $*" >> "$LOG"; }

rooted() { /dev/.hagisk_dev/hu -c id 2>/dev/null | grep -q 'uid=0'; }

# Already rooted? nothing to do.
if rooted; then
	log "root channel already up"
	exit 0
fi

# Make sure a stale poison flag from an earlier crash cannot confuse us.
[ -f "$TMP/.cve_miscfops_poison" ] && rm -f "$TMP/.cve_miscfops_poison"

# Fresh exploit binary from the known-good copy.
[ -f "$TMP/cve.so.keep" ] && cp -f "$TMP/cve.so.keep" "$TMP/cve.so"

i=1
while [ "$i" -le "$ROUNDS" ]; do
	log "round $i/$ROUNDS"
	rm -f "$TMP/exp.log"
	sh "$TMP/root-once.sh" >> "$LOG" 2>&1

	if rooted; then
		log "ROOT OK on round $i"
		echo "ROOT OK on round $i"
		exit 0
	fi

	log "round $i failed"
	# If the boot is poisoned root-once.sh already rebooted; otherwise wait a
	# little so the kernel can settle (freed pages, lingering workers).
	[ -f "$TMP/.cve_miscfops_poison" ] && { log "poison flag set; rebooting"; rm -f "$TMP/.cve_miscfops_poison"; sync; reboot; exit 1; }
	sleep 5
	i=$((i + 1))
done

log "gave up after $ROUNDS rounds"
echo "ROOT FAILED after $ROUNDS rounds (see $LOG and $TMP/exp.log)"
exit 1
