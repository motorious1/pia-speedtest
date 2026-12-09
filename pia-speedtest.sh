
#!/usr/bin/env bash

# ==========================================================
# Private Internet Access - US Server Throughput Benchmark
#
# - US servers only
# - OpenVPN UDP
# - 10 MB download tests
# - 2 tests per server
# - Median throughput ranking
# - Graceful Ctrl+C handling
# - Tracks and terminates only its own OpenVPN process
# ==========================================================

set -uo pipefail

# ---------------- CONFIGURATION ----------------

PIA_URL="https://www.privateinternetaccess.com/openvpn/openvpn.zip"

TEST_URL="https://speed.cloudflare.com/__down?bytes=10000000"

TESTS=2
CONNECT_TIMEOUT=30
DOWNLOAD_TIMEOUT=20

# ------------------------------------------------

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: Run with sudo."
    exit 1
fi

for cmd in openvpn curl unzip ip awk sort ps; do
    command -v "$cmd" >/dev/null 2>&1 || {
        echo "Missing dependency: $cmd"
        exit 1
    }
done

WORKDIR=$(mktemp -d)
CONFIGDIR="$WORKDIR/configs"
AUTHFILE="$WORKDIR/auth.txt"
RESULTS="$WORKDIR/results.tsv"
LOG="$WORKDIR/openvpn.log"
RUN_CONFIG="$WORKDIR/server.ovpn"

VPN_PID=""

mkdir -p "$CONFIGDIR"
touch "$RESULTS"

# ------------------------------------------------
# PROCESS CLEANUP
# ------------------------------------------------

stop_vpn() {

    if [[ -z "$VPN_PID" ]]; then
        return
    fi

    if kill -0 "$VPN_PID" 2>/dev/null; then

        echo "Stopping benchmark OpenVPN process..."

        # First request graceful shutdown.
        kill -INT "$VPN_PID" 2>/dev/null || true

        # Wait up to 8 seconds.
        for i in {1..8}; do

            STATE=$(ps -o stat= -p "$VPN_PID" 2>/dev/null || true)

            if [[ -z "$STATE" || "$STATE" == Z* ]]; then
                break
            fi

            sleep 1
        done

        STATE=$(ps -o stat= -p "$VPN_PID" 2>/dev/null || true)

        # Escalate to TERM if necessary.
        if [[ -n "$STATE" && "$STATE" != Z* ]]; then

            echo "OpenVPN did not stop; sending SIGTERM."

            kill -TERM "$VPN_PID" 2>/dev/null || true

            for i in {1..3}; do

                STATE=$(ps -o stat= -p "$VPN_PID" 2>/dev/null || true)

                if [[ -z "$STATE" || "$STATE" == Z* ]]; then
                    break
                fi

                sleep 1
            done
        fi

        STATE=$(ps -o stat= -p "$VPN_PID" 2>/dev/null || true)

        # Last resort: terminate ONLY our tracked child.
        if [[ -n "$STATE" && "$STATE" != Z* ]]; then
            echo "WARNING: Forcing termination of benchmark OpenVPN."
            kill -KILL "$VPN_PID" 2>/dev/null || true
        fi
    fi

    # Reap the child process.
    wait "$VPN_PID" 2>/dev/null || true

    VPN_PID=""

}

# ------------------------------------------------
# EXIT AND INTERRUPT HANDLING
# ------------------------------------------------

cleanup() {

    trap - EXIT INT TERM

    echo
    echo "Cleaning up..."

    stop_vpn

    rm -rf "$WORKDIR"

    echo "Cleanup complete."
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ------------------------------------------------
# INITIALIZATION
# ------------------------------------------------

echo
echo "============================================"
echo " PIA US SERVER SPEED BENCHMARK"
echo "============================================"
echo

BASELINE_IP=$(curl -4 -fsS --max-time 15 https://api.ipify.org) || {
    echo "ERROR: Cannot determine baseline public IP."
    exit 1
}

echo "Original public IP: $BASELINE_IP"
echo

read -rp "PIA Username: " PIA_USER
read -rsp "PIA Password: " PIA_PASS
echo

printf '%s\n%s\n' "$PIA_USER" "$PIA_PASS" > "$AUTHFILE"

chmod 600 "$AUTHFILE"

unset PIA_PASS

echo
echo "Downloading PIA OpenVPN configurations..."

curl -fLsS --retry 2 \
    "$PIA_URL" \
    -o "$WORKDIR/pia.zip" || exit 1

unzip -q "$WORKDIR/pia.zip" -d "$CONFIGDIR" || exit 1

# ------------------------------------------------
# US SERVERS ONLY
# ------------------------------------------------

mapfile -t CONFIGS < <(
    find "$CONFIGDIR" -type f -iname 'us_*.ovpn' | sort
)

TOTAL=${#CONFIGS[@]}

if [[ $TOTAL -eq 0 ]]; then
    echo "ERROR: No US OpenVPN configurations found."
    exit 1
fi

echo
echo "US servers found: $TOTAL"
echo "Download tests per server: $TESTS"
echo "Download size: 10 MB per test"
echo "Maximum download time: ${DOWNLOAD_TIMEOUT}s"
echo
echo "Press CTRL+C at any time to stop."
echo

COUNT=0

# ------------------------------------------------
# SERVER TESTING
# ------------------------------------------------

for CONFIG in "${CONFIGS[@]}"; do

    COUNT=$((COUNT + 1))

    REGION=$(basename "$CONFIG" .ovpn)

    echo
    echo "--------------------------------------------"
    echo "[$COUNT/$TOTAL] $REGION"
    echo "--------------------------------------------"

    stop_vpn

    rm -f "$LOG"

    # Remove daemonization and conflicting process
    # directives so OpenVPN stays our foreground child.
    awk '
    !/^[[:space:]]*(daemon|auth-user-pass|writepid|log|log-append)([[:space:]]|$)/
    ' "$CONFIG" > "$RUN_CONFIG"

    # Launch OpenVPN as a tracked child process.
    openvpn \
        --config "$RUN_CONFIG" \
        --auth-user-pass "$AUTHFILE" \
        --auth-nocache \
        --verb 3 \
        > "$LOG" 2>&1 &

    VPN_PID=$!

    # Wait for successful connection.
    CONNECTED=false
    DEADLINE=$((SECONDS + CONNECT_TIMEOUT))

    while (( SECONDS < DEADLINE )); do

        if grep -q "Initialization Sequence Completed" "$LOG" 2>/dev/null; then
            CONNECTED=true
            break
        fi

        if ! kill -0 "$VPN_PID" 2>/dev/null; then
            wait "$VPN_PID" 2>/dev/null || true
            VPN_PID=""
            break
        fi

        if grep -qiE \
            "AUTH_FAILED|TLS Error|Exiting due to fatal error" \
            "$LOG" 2>/dev/null; then
            break
        fi

        sleep 1
    done

    if ! $CONNECTED; then

        echo "Connection failed or timed out."

        tail -5 "$LOG" 2>/dev/null || true

        stop_vpn

        continue
    fi

    # --------------------------------------------
    # IDENTIFY VPN INTERFACE
    # --------------------------------------------

    TUN_IF=$(
        ip -4 route get 1.1.1.1 2>/dev/null |
        awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}'
    )

    if [[ -z "$TUN_IF" || "$TUN_IF" != tun* ]]; then

        echo "ERROR: Traffic is not routed through an OpenVPN tunnel."

        stop_vpn

        continue
    fi

    # --------------------------------------------
    # VERIFY VPN PUBLIC IP
    # --------------------------------------------

    VPN_IP=$(curl -4 -fsS \
        --interface "$TUN_IF" \
        --max-time 10 \
        https://api.ipify.org 2>/dev/null || true)

    if [[ -z "$VPN_IP" || "$VPN_IP" == "$BASELINE_IP" ]]; then

        echo "VPN IP verification failed."

        stop_vpn

        continue
    fi

    echo "Tunnel: $TUN_IF"
    echo "Exit IP: $VPN_IP"

    # --------------------------------------------
    # DOWNLOAD TESTS
    # --------------------------------------------

    SPEEDS=()

    for TEST in $(seq 1 "$TESTS"); do

        echo -n "Test $TEST/$TESTS: "

        SPEED=$(
            curl -4 -fLsS \
                --interface "$TUN_IF" \
                --connect-timeout 8 \
                --max-time "$DOWNLOAD_TIMEOUT" \
                -o /dev/null \
                -w '%{speed_download}' \
                "$TEST_URL" 2>/dev/null || true
        )

        if [[ "$SPEED" =~ ^[0-9]+([.][0-9]+)?$ ]] &&
           awk -v s="$SPEED" 'BEGIN {exit !(s > 0)}'; then

            MBPS=$(awk -v s="$SPEED" \
                'BEGIN {printf "%.2f", s*8/1000000}')

            SPEEDS+=("$MBPS")

            echo "$MBPS Mbps"

        else

            echo "FAILED"

        fi

        sleep 1

    done

    # --------------------------------------------
    # CALCULATE MEDIAN
    # --------------------------------------------

    if [[ ${#SPEEDS[@]} -gt 0 ]]; then

        MEDIAN=$(
            printf '%s\n' "${SPEEDS[@]}" |
            sort -n |
            awk '
                {a[NR]=$1}
                END {
                    if(NR%2)
                        printf "%.2f\n",a[(NR+1)/2]
                    else
                        printf "%.2f\n",(a[NR/2]+a[NR/2+1])/2
                }
            '
        )

        printf "%s\t%s\t%s\n" \
            "$MEDIAN" "$REGION" "$VPN_IP" >> "$RESULTS"

        echo
        echo "Median speed: $MEDIAN Mbps"

    else

        echo "No successful download tests."

    fi

    # Disconnect before next server.
    stop_vpn

done

# ------------------------------------------------
# FINAL RESULTS
# ------------------------------------------------

echo
echo "============================================"
echo " FINAL RESULTS - US SERVERS"
echo "============================================"
echo

if [[ ! -s "$RESULTS" ]]; then
    echo "No successful server tests."
    exit 1
fi

SORTED="$WORKDIR/sorted.tsv"

sort -rn "$RESULTS" > "$SORTED"

printf "%-6s %-35s %-15s\n" \
    "RANK" "REGION" "MEDIAN Mbps"

echo "------------------------------------------------------------"

RANK=0

while IFS=$'\t' read -r SPEED REGION IP; do

    RANK=$((RANK + 1))

    printf "%-6s %-35s %-15s\n" \
        "$RANK" "$REGION" "$SPEED"

done < "$SORTED"

# ------------------------------------------------
# WINNER
# ------------------------------------------------

IFS=$'\t' read -r BEST_SPEED BEST_REGION BEST_IP < "$SORTED"

echo
echo "============================================"
echo " FASTEST PIA US SERVER"
echo "============================================"

echo "Region:       $BEST_REGION"
echo "Exit IP:      $BEST_IP"
echo "Median speed: $BEST_SPEED Mbps"

# ------------------------------------------------
# CSV EXPORT
# ------------------------------------------------

CSV="$PWD/pia-speedtest-$(date +%Y%m%d-%H%M%S).csv"

{
    echo "Rank,Region,Median_Mbps,Exit_IP"

    RANK=0

    while IFS=$'\t' read -r SPEED REGION IP; do

        RANK=$((RANK + 1))

        printf '%s,"%s",%s,%s\n' \
            "$RANK" "$REGION" "$SPEED" "$IP"

    done < "$SORTED"

} > "$CSV"

echo
echo "CSV results: $CSV"
echo
echo "Benchmark completed successfully."
