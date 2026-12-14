#!/usr/bin/env bash
# T92: the primary's loss, in shadow. The lanes' cross-host shape on spare ports, one relay per lane
# per host, each on its lane's build: on each host an import per lane from that host's group,
# publishing to its lane's relay on both hosts; on the secondary, per lane, an export reading both
# relays under `--cluster-standby` (the primary's preferred by cost) and a control reading the
# primary's relay alone. Each export's output goes to t91-meter.py; t92-events.sh takes the primary
# away.
#
#   primary    relays pt :4711, ma :4713; imports pt (`--passthrough`) and ma (`--program 1`)
#   secondary  relays pt :4712, ma :4714; the same imports; exports pt2, ma2 (both relays) and pt1,
#              ma1 (the primary's alone), with lane 3's and lane 2's options; meters into
#              OUT/<name>.jsonl
#
# Usage: PRIV_P=<primary private address> PRIV_S=<secondary's> BIN_PT=<lane 3's bin dir> \
#        BIN_MA=<lane 2's> t92-hostloss.sh primary|secondary|down
# Env: OUT (~/t92), GROUP (239.255.0.1:5000), DELAY (2s), IDLE (2s, every relay and client),
#      COST (100, the secondary's relay for the two-relay exports), RESTART_S (2).
# Launch under `setsid`, the primary first; `down` ends the launch's session.
set -euo pipefail

ROLE=${1:?primary|secondary|down}
OUT=${OUT:-$HOME/t92}
GROUP=${GROUP:-239.255.0.1:5000}
DELAY=${DELAY:-2s}
IDLE=${IDLE:-2s}
COST=${COST:-100}
RESTART_S=${RESTART_S:-2}
HERE=$(cd "$(dirname "$0")" && pwd)

if [ "$ROLE" = down ]; then
	touch "$OUT/stop"
	sid=$(cat "$OUT/sid")
	pkill -TERM -s "$sid" || true
	sleep 2
	pkill -KILL -s "$sid" || true
	exit 0
fi

mkdir -p "$OUT"
rm -f "$OUT/stop"
ps -o sid= $$ | tr -d ' ' >"$OUT/sid"
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }

# supervise NAME CMD: run CMD until `down`, again RESTART_S after each exit, stamped in NAME.exits.
supervise() {
	local name=$1 cmd=$2
	(
		set +e
		while [ ! -e "$OUT/stop" ]; do
			bash -c "echo \$\$ > '$OUT/$name.pid'; $cmd" >>"$OUT/$name.log" 2>&1
			echo "exit $? $(now)" >>"$OUT/$name.exits"
			[ -e "$OUT/stop" ] || sleep "$RESTART_S"
		done
	) </dev/null &
	echo $! >"$OUT/$name.sup"
}
meter() { echo "python3 -u '$HERE/t91-meter.py' --name $1 --out '$OUT/$1.jsonl'"; }

: "${PRIV_P:?}" "${PRIV_S:?}" "${BIN_PT:?}" "${BIN_MA:?}"
# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
case $ROLE in
primary) ME=$PRIV_P SIDE=0 ;;
secondary) ME=$PRIV_S SIDE=1 ;;
*)
	echo "unknown role $ROLE" >&2
	exit 2
	;;
esac
echo "$(now) $ROLE idle=$IDLE delay=$DELAY cost=$COST restart_s=$RESTART_S" >>"$OUT/build.txt"

# lane NAME BIN PORT: the lane's relays are PORT (primary) and PORT+1 (secondary).
lane() {
	local name=$1 bin=$2 port=$3
	moq_cli_detect "$bin/moq" "$bin/moq-relay"
	local insecure=("${MOQ_DIAL[@]:0:${#MOQ_DIAL[@]}-1}")
	local client="'$bin/moq' ${insecure[*]} --quic-idle-timeout $IDLE"
	local rp=https://$PRIV_P:$port/anon rs=https://$PRIV_S:$((port + 1))/anon
	local imp exp2 exp1
	if [ "$name" = pt ]; then
		imp=--passthrough
		exp2="--passthrough ${MOQ_LAT[*]} $DELAY ${MOQ_FOLLOW[*]} 30s --stitch"
		exp1="--passthrough ${MOQ_LAT[*]} $DELAY"
	else
		imp="--program 1"
		exp2="${MOQ_LAT[*]} $DELAY ${MOQ_FOLLOW[*]} 10s --stitch"
		exp1=$exp2
	fi
	sha256sum "$bin/moq" "$bin/moq-relay" >>"$OUT/build.txt"
	supervise "relay-$name" "exec '$bin/moq-relay' ${RELAY_BIND[*]} $ME:$((port + SIDE)) ${RELAY_TLS[*]} $ME ${RELAY_AUTH[*]@Q} --quic-idle-timeout $IDLE --log-level warn"
	sleep 2
	supervise "import-$name" "tsp -I ip $GROUP --local-address 127.0.0.1 --buffer-size 16777216 -O file - 2>>'$OUT/import-$name.tsp.log' | $client --cluster-connect '$rp,$rs' --broadcast t91.$name import ts $imp"
	[ "$ROLE" = secondary ] || return 0
	sleep 3
	supervise "${name}2" "$client --cluster-connect '$rp?cost=1,$rs?cost=$COST' --cluster-standby --broadcast t91.$name export ts $exp2 | $(meter "${name}2")"
	supervise "${name}1" "$client --connect $rp --broadcast t91.$name export ts $exp1 | $(meter "${name}1")"
}

lane pt "$BIN_PT" 4711
lane ma "$BIN_MA" 4713
echo "$(now) $ROLE up" >>"$OUT/events.txt"
