#!/system/bin/sh
# Launch the Magisk live installer detached, so an adb hiccup cannot kill it
# halfway through (that is what left zygote stopped last time).
rm -f /data/local/tmp/magisk-up.log
setsid sh /data/local/tmp/magisk-adb/setup.sh up \
	> /data/local/tmp/magisk-up.log 2>&1 < /dev/null &
echo "launched pid=$!"
sleep 3
tail -5 /data/local/tmp/magisk-up.log 2>/dev/null
