#!/system/bin/sh
# setup-all.sh - root + Magisk live + Vector (Xposed) in one go.
#
# PREREQUISITES (this repository does NOT ship them):
#   /data/local/tmp/root-retry.sh             (provided in scripts/)
#   /data/local/tmp/start-magisk-detached.sh  (provided in scripts/)
#   /data/local/tmp/magisk-adb/               (Magisk payload, obtain from upstream)
#   /data/local/tmp/vector.zip                (Vector module, obtain from upstream)
#   an already-working exploit + root channel (see README)
#
# Research use only, on a device you own. Everything is per-boot.
# setup-all.sh - root + Magisk live + Vector 2.2 (Xposed) in one go.
#
# Run it as the shell user (uid 2000), e.g.
#   adb shell sh /data/local/tmp/setup-all.sh
#
# Everything is per-boot: after a real reboot, run it again.
#
# Safety: the Magisk install is launched detached and waited on, so an adb
# hiccup cannot kill it halfway (that is what left zygote stopped before).

TMP=/data/local/tmp
MAGISK=/debug_ramdisk/magisk
VZIP=$TMP/vector.zip
VD=/data/adb/modules/zygisk_vector
LOG=$TMP/setup-all.log

log() { echo "[setup-all $(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
rooted() { /dev/.hagisk_dev/hu -c id 2>/dev/null | grep -q 'uid=0'; }
zygote_up() { [ "$(getprop init.svc.zygote)" = "running" ]; }

# ---------------------------------------------------------------- root
if rooted; then
	log "root already up"
else
	log "acquiring root ..."
	sh "$TMP/root-retry.sh" 3 2>&1 | tail -4
fi
if ! rooted; then
	log "FAILED: no root"
	log "if the phone rebooted (poisoned boot), just run this script again"
	exit 1
fi
log "root OK: $(/dev/.hagisk_dev/hu -c id 2>/dev/null | head -1)"

# ---------------------------------------------------------------- magisk
if [ -x "$MAGISK" ] && pidof magiskd >/dev/null 2>&1; then
	log "Magisk already running: $("$MAGISK" -v 2>&1)"
else
	log "installing Magisk (live) ..."
	sh "$TMP/start-magisk-detached.sh" >/dev/null 2>&1
	i=0
	while [ $i -lt 90 ]; do
		[ -x "$MAGISK" ] && pidof magiskd >/dev/null 2>&1 && break
		sleep 2
		i=$((i + 1))
	done
	if ! zygote_up; then
		log "zygote stopped after the install; starting it"
		start
		sleep 8
	fi
	log "Magisk: $("$MAGISK" -v 2>&1)"
fi

if ! zygote_up; then
	log "WARNING: zygote is not running; starting it"
	start
	sleep 8
fi

# ---------------------------------------------------------------- vector
if [ -f "$VD/module.prop" ]; then
	log "Vector module already installed"
else
	if [ ! -s "$VZIP" ]; then
		log "vector.zip missing in $TMP; skipping Xposed framework"
	else
		log "installing Vector module ..."
		# --install-module needs root: go through the hu channel.
		echo "$MAGISK --install-module $VZIP" | /dev/.hagisk_dev/hu 2>&1 | tail -3
		# A fresh magiskd boot stage moves modules_update -> modules and
		# starts the daemon.
		log "activating Vector (restarting the daemon) ..."
		sh "$TMP/start-magisk-detached.sh" >/dev/null 2>&1
		i=0
		while [ $i -lt 90 ]; do
			[ -f "$VD/module.prop" ] && break
			sleep 2
			i=$((i + 1))
		done
		if ! zygote_up; then start; sleep 8; fi
	fi
fi

if [ -f "$VD/module.prop" ]; then
	pm install -r "$VD/manager.apk" >/dev/null 2>&1
	log "Vector status:"
	echo "$VD/cli status" | /dev/.hagisk_dev/hu 2>&1 | sed 's/^/  /'
fi

# ---------------------------------------------------------------- summary
log "done"
[ -x "$MAGISK" ] && log "  magisk : $("$MAGISK" -v 2>&1)"
log "  zygote : $(getprop init.svc.zygote)"
log "  vectord: $(pidof vectord)"
