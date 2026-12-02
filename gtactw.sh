#!/bin/bash

XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}

if [ -d "/mnt/mmc/MUOS/PortMaster/" ]; then
  controlfolder="/mnt/mmc/MUOS/PortMaster"
elif [ -d "/opt/system/Tools/PortMaster/" ]; then
  controlfolder="/opt/system/Tools/PortMaster"
else
  controlfolder="/roms/ports/PortMaster"
fi

source "$controlfolder/control.txt"
[ -f "${controlfolder}/mod_${CFW_NAME}.txt" ] && source "${controlfolder}/mod_${CFW_NAME}.txt"
get_controls

GAMEDIR="/mnt/sdcard/ROMS/Ports/gtactw"
cd "$GAMEDIR"

> "$GAMEDIR/gtactw.log" && exec > >(tee "$GAMEDIR/gtactw.log") 2>&1

# Start volume listener BEFORE polluting LD_LIBRARY_PATH with /usr/lib32 and /opt/python/lib
/usr/bin/python3 -c '
import os, select, struct, subprocess, time

vol = 20
held = None
next_repeat = 0.0
fmt = "llHHI"
size = struct.calcsize(fmt)

def set_vol(v):
    subprocess.run(["amixer", "-c", "0", "sset", "lineout volume", str(v)],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

fds = []
for path in ("/dev/input/event1", "/dev/input/event3"):
    if os.path.exists(path):
        try:
            fds.append(open(path, "rb"))
        except Exception:
            pass

while fds:
    timeout = max(0.0, next_repeat - time.monotonic()) if held else None
    r, _, _ = select.select(fds, [], [], timeout)

    for f in r:
        try:
            data = f.read(size)
        except Exception:
            fds.remove(f)
            continue
        if not data:
            continue
        _, _, ev_type, code, val = struct.unpack(fmt, data)
        if ev_type == 1 and code in (114, 115):
            if val == 1:  # Button pressed
                held = code
                next_repeat = time.monotonic() + 0.35  # Initial hold delay
                vol = min(31, vol + 1) if code == 115 else max(0, vol - 1)
                set_vol(vol)
            elif val == 0 and held == code:  # Button released
                held = None

    # Repeat smoothly while held down
    if held and time.monotonic() >= next_repeat:
        next_repeat = time.monotonic() + 0.08  # Repeat speed
        vol = min(31, vol + 1) if held == 115 else max(0, vol - 1)
        set_vol(vol)
' &
VOL_PID=$!

export SDL_GAMECONTROLLERCONFIG="$sdl_controllerconfig"
export LD_LIBRARY_PATH="/usr/lib32:$GAMEDIR:/opt/muos/extra/lib:/opt/python/lib:/usr/lib/gl4es:/opt/muos/frontend/lib:$LD_LIBRARY_PATH"
export GTACTW_DIR="$GAMEDIR"
export ALSA_CONFIG_PATH="/usr/share/alsa/alsa.conf"

# Stop PipeWire/WirePlumber so card 0 (audiocodec) is free
killall -9 pipewire wireplumber 2>/dev/null || true
sleep 1

# Enable H700 speaker/DAC outputs & set starting volume to 20/31
amixer -c 0 cset numid=1 0 >/dev/null 2>&1
amixer -c 0 sset 'SPK' on >/dev/null 2>&1
amixer -c 0 sset 'LINEOUT' on >/dev/null 2>&1
amixer -c 0 sset 'OutputL Mixer DACL' on >/dev/null 2>&1
amixer -c 0 sset 'OutputR Mixer DACR' on >/dev/null 2>&1
amixer -c 0 sset 'digital volume' 63 >/dev/null 2>&1
amixer -c 0 sset 'lineout volume' 20 >/dev/null 2>&1

$GPTOKEYB "gtactw_r36" -c "$GAMEDIR/gtactw.gptk" &
pm_platform_helper "$GAMEDIR/gtactw_r36"

./gtactw_r36

# Stop volume listener and restart PipeWire for muOS menu audio
kill "$VOL_PID" 2>/dev/null || true
pipewire -c /opt/muos/share/conf/pipewire.conf >/dev/null 2>&1 &
wireplumber >/dev/null 2>&1 &

pm_finish

