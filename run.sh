#!/bin/bash
DEBUG_SLEEP=${DEBUG_SLEEP:-false}
DEBUG_SLEEP_SECONDS=${DEBUG_SLEEP_SECONDS:-1}
DEBUG_SLEEP_LOOPS=${DEBUG_SLEEP_LOOPS:-10000}

export DISPLAY=:1
export tws_path=/opt/ibgateway
export ibc_path=/home/appuser/ibc
export tws_settings_path=/home/appuser/Jts
export TWS_MAJOR_VRSN=1037
export IBC_INI=/home/appuser/ibc/config.ini

cp "${IBC_SRC}" "${IBC_INI}"

. "${SECRET_FILE}"
# Write TOTP secret to config if provided in secrets
if [[ -n "${TWS_TOTP_SECRET}" ]]; then
    if grep -q "^TwsTotpSecret=" "${IBC_INI}"; then
        sed -i "s/^TwsTotpSecret=.*/TwsTotpSecret=${TWS_TOTP_SECRET}/" "${IBC_INI}"
    else
        echo "TwsTotpSecret=${TWS_TOTP_SECRET}" >> "${IBC_INI}"
    fi
fi

if [[ -n "${IbLoginId}" ]]; then
    if grep -q "^IbLoginId=" "${IBC_INI}"; then
        sed -i "s/^IbLoginId=.*/IbLoginId=${IbLoginId}/" "${IBC_INI}"
    else
        echo "IbLoginId=${IbLoginId}" >> "${IBC_INI}"
    fi
fi

if [[ -n "${IbPassword}" ]]; then
    if grep -q "^IbPassword=" "${IBC_INI}"; then
        sed -i "s/^IbPassword=.*/IbPassword=${IbPassword}/" "${IBC_INI}"
    else
        echo "IbPassword=${IbPassword}" >> "${IBC_INI}"
    fi
fi


# Start virtual display


Xvfb :1 -screen 0 1024x768x16 &

# Genereer random wachtwoord (16 chars)
VNC_PASSWORD=$(openssl rand -base64 12 | tr -dc 'A-Za-z0-9' | head -c 16)

echo "====================================="
echo "Generated VNC password:"
echo "$VNC_PASSWORD"
echo "====================================="

# Sla hashed versie op
mkdir -p ~/.vnc
x11vnc -storepasswd "$VNC_PASSWORD" ~/.vnc/passwd

# Start VNC server (zonder wachtwoord is dom — zie hieronder)
x11vnc -display :1 -forever -rfbauth ~/.vnc/passwd -shared -rfbport 5900 &

# Start IBC (die start gateway)
/opt/ibc/gatewaystart.sh 

sleep 20

GATEWAY_PID=$(pgrep -f ibgateway | head -n 1)

echo "Gateway PID: $GATEWAY_PID"
socat TCP-LISTEN:4002,fork,reuseaddr TCP:127.0.0.1:4001 &


tail --pid=$GATEWAY_PID -f /dev/null
echo "Gateway process exited"

if [[ "$DEBUG_SLEEP" == "true" ]]; then
    echo "DEBUG_SLEEP enabled: looping ${DEBUG_SLEEP_LOOPS} times with ${DEBUG_SLEEP_SECONDS}s delay"

    for ((i=1; i<=DEBUG_SLEEP_LOOPS; i++)); do
        echo "DEBUG_SLEEP iteration $i/$DEBUG_SLEEP_LOOPS"
        sleep "$DEBUG_SLEEP_SECONDS"
    done

    echo "DEBUG_SLEEP finished"
fi

