#!/usr/bin/env bash
# T91: the lanes' relay failover in shadow. One import per lane on the primary, each publishing the
# live feed to two standalone relays there; on the secondary, per lane, an export reading both
# relays under `--cluster-standby` (relay 1 preferred by cost) and a control export reading relay 1
# alone, as the lanes read their one relay today. Each export's output goes to t91-meter.py.
#
#   primary    relays :4711 and :4712; import pt (`import ts --passthrough`, lane 3's) and import ma
#              (`import ts --program 1`, lane 2's), each `--cluster-connect` to both
#   secondary  exports pt2, ma2 (both relays, `--cluster-standby`) and pt1, ma1 (relay 1 alone),
#              with lane 3's and lane 2's export options; meters into OUT/<name>.jsonl
#
# Usage: PRIV_P=<primary private address> BIN=<bin dir> t91-shadow.sh primary|secondary|down
# Env: OUT (~/t91), GROUP (239.255.0.1:5000), DELAY (2s), IDLE (2s, every relay and client),
#      COST (100, relay 2's for the two-relay exports), RESTART_S (2, as the lanes' units).
# Launch under `setsid`; `down` ends the launch's session.
set -euo pipefail

ROLE=${1:?primary|secondary|down}
OUT=${OUT:-$HOME/t91}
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

: "${PRIV_P:?}" "${BIN:?}"
# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
INSECURE=("${MOQ_DIAL[@]:0:${#MOQ_DIAL[@]}-1}")
{ echo "$(now) $ROLE idle=$IDLE delay=$DELAY cost=$COST restart_s=$RESTART_S"; sha256sum "$BIN/moq" "$BIN/moq-relay"; } >>"$OUT/build.txt"
R1=https://$PRIV_P:4711/anon R2=https://$PRIV_P:4712/anon
CLIENT="'$BIN/moq' ${INSECURE[*]} --quic-idle-timeout $IDLE"

case $ROLE in
primary)
	for n in 1 2; do
		supervise "relay$n" "exec '$BIN/moq-relay' ${RELAY_BIND[*]} $PRIV_P:471$n ${RELAY_TLS[*]} $PRIV_P ${RELAY_AUTH[*]@Q} --quic-idle-timeout $IDLE --log-level warn"
	done
	sleep 2
	supervise import-pt "tsp -I ip $GROUP --local-address 127.0.0.1 --buffer-size 16777216 -O file - 2>>'$OUT/import-pt.tsp.log' | $CLIENT --cluster-connect '$R1,$R2' --broadcast t91.pt import ts --passthrough"
	supervise import-ma "tsp -I ip $GROUP --local-address 127.0.0.1 -O file - 2>>'$OUT/import-ma.tsp.log' | $CLIENT --cluster-connect '$R1,$R2' --broadcast t91.ma import ts --program 1"
	;;
secondary)
	PEERS="$R1?cost=1,$R2?cost=$COST"
	meter() { echo "python3 -u '$HERE/t91-meter.py' --name $1 --out '$OUT/$1.jsonl'"; }
	supervise pt2 "$CLIENT --cluster-connect '$PEERS' --cluster-standby --broadcast t91.pt export ts --passthrough ${MOQ_LAT[*]} $DELAY ${MOQ_FOLLOW[*]} 30s --stitch | $(meter pt2)"
	supervise pt1 "$CLIENT --connect $R1 --broadcast t91.pt export ts --passthrough ${MOQ_LAT[*]} $DELAY | $(meter pt1)"
	supervise ma2 "$CLIENT --cluster-connect '$PEERS' --cluster-standby --broadcast t91.ma export ts ${MOQ_LAT[*]} $DELAY ${MOQ_FOLLOW[*]} 10s --stitch | $(meter ma2)"
	supervise ma1 "$CLIENT --connect $R1 --broadcast t91.ma export ts ${MOQ_LAT[*]} $DELAY ${MOQ_FOLLOW[*]} 10s --stitch | $(meter ma1)"
	;;
*)
	echo "unknown role $ROLE" >&2
	exit 2
	;;
esac
echo "$(now) $ROLE up" >>"$OUT/events.txt"
