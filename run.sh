#!/bin/bash
set -euo pipefail
umask 077

export DISPLAY=${DISPLAY:-:1}
TWS_PATH=${TWS_PATH:-/home/appuser/Jts}
# This is the installation directory name used by the Dockerfile.
TWS_MAJOR_VRSN=${TWS_MAJOR_VRSN:-1019}
IBC_PATH=${IBC_PATH:-/opt/ibc}
IBC_INI=${IBC_INI:-/home/appuser/ibc/config.ini}
TWS_SETTINGS_PATH=${TWS_SETTINGS_PATH:-$TWS_PATH}

mkdir -p "$(dirname "$IBC_INI")" "$HOME/.vnc"
cp "${IBC_SRC:?IBC_SRC must point to the IBC configuration}" "$IBC_INI"
chmod 600 "$IBC_INI"
source "${SECRET_FILE:?SECRET_FILE must point to the credentials file}"

# Use environment values so passwords containing sed/awk metacharacters survive.
set_config() {
    local key=$1 value=$2
    [[ -n "$value" ]] || return 0
    CONFIG_KEY="$key" CONFIG_VALUE="$value" awk '
        BEGIN { key = ENVIRON["CONFIG_KEY"]; value = ENVIRON["CONFIG_VALUE"] }
        index($0, key "=") == 1 { if (!found++) print key "=" value; next }
        { print }
        END { if (!found) print key "=" value }
    ' "$IBC_INI" > "$IBC_INI.tmp"
    mv "$IBC_INI.tmp" "$IBC_INI"
}
set_config TwsTotpSecret "${TWS_TOTP_SECRET:-}"
set_config IbLoginId "${IbLoginId:-}"
set_config IbPassword "${IbPassword:-}"

pids=()
cleanup() {
    trap - EXIT TERM INT
    if ((${#pids[@]})); then
        kill -TERM "${pids[@]}" 2>/dev/null || true
        wait "${pids[@]}" 2>/dev/null || true
    fi
}
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

Xvfb "$DISPLAY" -screen 0 1024x768x16 -nolisten tcp &
pids+=("$!")
display_ready=false
for ((attempt=0; attempt<100; attempt++)); do
    if xdpyinfo -display "$DISPLAY" >/dev/null 2>&1; then
        display_ready=true
        break
    fi
    sleep 0.1
done
if [[ "$display_ready" != true ]]; then
    echo "Virtual display failed to start" >&2
    exit 1
fi

VNC_PASSWORD=$(openssl rand -hex 8)
x11vnc -storepasswd "$VNC_PASSWORD" "$HOME/.vnc/passwd"
echo "Generated VNC password: $VNC_PASSWORD"
unset VNC_PASSWORD
x11vnc -display "$DISPLAY" -forever -rfbauth "$HOME/.vnc/passwd" -shared -rfbport 5900 -quiet &
pids+=("$!")

socat TCP-LISTEN:4002,fork,reuseaddr TCP:127.0.0.1:4001 &
pids+=("$!")

# Run the launcher directly: gatewaystart.sh overrides environment settings and
# starts an xterm, hiding startup errors from the container log.
"$IBC_PATH/scripts/ibcstart.sh" "$TWS_MAJOR_VRSN" -g \
    "--tws-path=$TWS_PATH" "--tws-settings-path=$TWS_SETTINGS_PATH" \
    "--ibc-path=$IBC_PATH" "--ibc-ini=$IBC_INI" \
    "--on2fatimeout=${TWOFA_TIMEOUT_ACTION:-exit}" &
pids+=("$!")

# Keep PID 1 alive for the actual launcher, and fail if any required service dies.
set +e
wait -n "${pids[@]}"
status=$?
set -e
echo "Gateway or a required supporting process exited (status $status)" >&2
exit "$status"
