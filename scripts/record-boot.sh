#!/bin/bash
# record-boot.sh - record a real boot + shutdown of an Ammonite Live disk image in headless QEMU/KVM + OVMF,
# with the guest's audio, into two MP4s. Nothing is shown on the desktop (-display none; frames come
# from QMP screendump, audio from -audiodev wav, re-timed against the wall clock).
#
# Usage: bash record-boot.sh [IMG] [OUTDIR]
#   IMG     default ../release/ammonite-live-26.04-amd64.img (an older .iso also works, attached as a disk)
# 2026-12-29 (ammonite-live#3): attach the image as a virtio disk instead of -cdrom; CD boot is dropped.
#   OUTDIR  default ../recordings/<timestamp>
# Env: BOOT_SECS (default 50; seconds after QEMU start before the ACPI power button is pressed),
#      FPS (default 12), SHUT_MAX (default 45), RES (default 1360x768; std VGA rounds the width to a multiple of 8).
# Output: ammonite-real-boot.mp4, ammonite-real-shutdown.mp4, ammonite-real-full.mp4, serial.log
# Rootless (needs /dev/kvm access; python3-pil for the frame letterboxing). 2026-12-13 Grok Bot: first version;
# same day: letterbox off-size frames to WxH before encoding (fixes sheared/grey video after a mode switch).
# same day: -device VGA instead of virtio-vga (live-desktop screendumps over virtio-gpu came out sheared/grey; std VGA is clean).
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")"); LIVE=$(dirname "$HERE")
ISO=$(readlink -f "${1:-$(if [ -f "$LIVE/release/ammonite-live-26.04-amd64.img" ]; then echo "$LIVE/release/ammonite-live-26.04-amd64.img"; else echo "$LIVE/release/ammonite-live-26.04-amd64.iso"; fi)}")
OUT=$(readlink -f -m "${2:-$LIVE/recordings/$(date +%Y%m%d-%H%M%S)}")
[ -f "$ISO" ] || { echo "no image: $ISO" >&2; exit 1; }
[ -w /dev/kvm ] || { echo "no write access to /dev/kvm" >&2; exit 1; }
mkdir -p "$OUT/frames"
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$OUT/vars.fd"
RES=${RES:-1360x768}; XRES=${RES%x*}; YRES=${RES#*x}
qemu-system-x86_64 -name ammonite-rec -enable-kvm -machine q35 -cpu host -smp 4 -m 4096 \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
  -drive if=pflash,format=raw,file="$OUT/vars.fd" \
  -drive file="$ISO",format=raw,if=virtio,readonly=on \
  -device VGA,xres="$XRES",yres="$YRES" -display none \
  -audiodev wav,id=a,path="$OUT/audio.wav",out.frequency=48000,out.channels=2,out.format=s16 \
  -device intel-hda -device hda-output,audiodev=a \
  -nic user,model=virtio-net-pci -serial file:"$OUT/serial.log" \
  -qmp unix:"$OUT/qmp.sock",server=on,wait=off -S &
QPID=$!
trap 'kill $QPID 2>/dev/null || true' EXIT
for _ in $(seq 50); do [ -S "$OUT/qmp.sock" ] && break; sleep 0.1; done
OUT="$OUT" BOOT_SECS="${BOOT_SECS:-50}" FPS="${FPS:-12}" SHUT_MAX="${SHUT_MAX:-45}" python3 - <<'PY'
import json, os, socket, time
out = os.environ["OUT"]; boot = float(os.environ["BOOT_SECS"]); fps = float(os.environ["FPS"])
shut_max = float(os.environ["SHUT_MAX"]); wav = os.path.join(out, "audio.wav")
s = socket.socket(socket.AF_UNIX); s.connect(os.path.join(out, "qmp.sock")); f = s.makefile("rw")
f.readline()
def cmd(c, a=None):
    m = {"execute": c}
    if a: m["arguments"] = a
    f.write(json.dumps(m) + "\n"); f.flush()
    while True:
        r = json.loads(f.readline())
        if "return" in r or "error" in r: return r
cmd("qmp_capabilities")
cmd("cont"); t0 = time.monotonic()
frames, sizes, events = [], [], {}
n = 0; pressed = 0
try:
    while True:
        t = time.monotonic() - t0
        if t >= boot and pressed == 0:
            cmd("system_powerdown"); events["powerdown"] = t; pressed = 1
        elif pressed == 1 and t >= events["powerdown"] + 2.0:
            # GNOME answers the power button with its Power Off dialog: confirm it.
            cmd("send-key", {"keys": [{"type": "qcode", "data": "ret"}]}); pressed = 2
        elif pressed == 2 and t >= events["powerdown"] + 20.0:
            cmd("system_powerdown"); pressed = 3
        elif pressed == 3 and t >= events["powerdown"] + 25.0 and int(t) % 3 == 0:
            # older ISOs without "noprompt": answer casper's "remove the installation medium, press ENTER"
            cmd("send-key", {"keys": [{"type": "qcode", "data": "ret"}]})
        if pressed and t >= events["powerdown"] + shut_max:
            events["timeout"] = t; cmd("quit"); break
        p = os.path.join(out, "frames", "%06d.ppm" % n)
        if "return" in cmd("screendump", {"filename": p}):
            frames.append((t, p)); n += 1
        try: sizes.append((time.monotonic() - t0, os.path.getsize(wav)))
        except OSError: pass
        time.sleep(max(0, (n / fps) - (time.monotonic() - t0)))
except (OSError, json.JSONDecodeError, ValueError):  # QEMU exited (guest powered off)
    pass
events["end"] = time.monotonic() - t0
json.dump({"frames": frames, "sizes": sizes, "events": events}, open(os.path.join(out, "timing.json"), "w"))
print("frames", len(frames), "events", events)
PY
wait $QPID 2>/dev/null || true
trap - EXIT
OUT="$OUT" python3 - <<'PY'
import json, os, struct
out = os.environ["OUT"]; d = json.load(open(os.path.join(out, "timing.json")))
fr = d["frames"]; ev = d["events"]
with open(os.path.join(out, "frames.txt"), "w") as c:
    for i, (t, p) in enumerate(fr):
        nxt = fr[i + 1][0] if i + 1 < len(fr) else t + 0.1
        c.write("file '%s'\nduration %.4f\n" % (p, max(0.001, nxt - t)))
    c.write("file '%s'\n" % fr[-1][1])
# Re-time the wav: QEMU writes samples only while the guest plays, so silence gaps are dropped.
raw = open(os.path.join(out, "audio.wav"), "rb").read()[44:] if os.path.exists(os.path.join(out, "audio.wav")) else b""
bps = 48000 * 4; pcm = bytearray(); prev = 44
for t, sz in d["sizes"]:
    delta = sz - prev
    if delta <= 0: continue
    delta -= delta % 4
    start = int((t - delta / bps) * bps); start -= start % 4
    if len(pcm) < start: pcm += bytes(start - len(pcm))
    pcm += raw[prev - 44: prev - 44 + delta]; prev += delta
pcm += raw[prev - 44:]
end = int(ev["end"] * bps); end -= end % 4
if len(pcm) < end: pcm += bytes(end - len(pcm))
hdr = b"RIFF" + struct.pack("<I", 36 + len(pcm)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 2, 48000, bps, 4, 16) + b"data" + struct.pack("<I", len(pcm))
open(os.path.join(out, "audio-timed.wav"), "wb").write(hdr + pcm)
open(os.path.join(out, "cut.txt"), "w").write("%.2f\n" % ev.get("powerdown", ev["end"]))
# Output size = the desktop's size (last frame before the power button); firmware/early frames are letterboxed.
pd = ev.get("powerdown", ev["end"]); ref = [p for t, p in fr if t <= pd][-1]
with open(ref, "rb") as h:
    h.readline(); line = h.readline()
    while line.startswith(b"#"): line = h.readline()
    w, ht = (int(v) for v in line.split()[:2])
open(os.path.join(out, "size.txt"), "w").write("%d %d\n" % (w - w % 2, ht - ht % 2))
# QEMU screendump frames change size with the guest mode (OVMF 800x600/640x480 -> splash -> desktop).
# ffmpeg's image2/concat reader would decode a larger frame with the first frame's stride (sheared, wrong
# colors), so letterbox every off-size frame to exactly W x H (RGB PPM, in place) before encoding.
from PIL import Image, ImageOps
W, H = w - w % 2, ht - ht % 2; fixed = 0
for t, p in fr:
    with Image.open(p) as im:
        if im.size == (W, H) and im.mode == "RGB": continue
        im = im.convert("RGB")
        ImageOps.pad(im, (W, H), color=(0, 0, 0)).save(p, "PPM"); fixed += 1
print("letterboxed %d of %d frames to %dx%d" % (fixed, len(fr), W, H))
PY
CUT=$(cat "$OUT/cut.txt")
read -r W H < "$OUT/size.txt"
ffmpeg -nostdin -loglevel error -y -f concat -safe 0 -i "$OUT/frames.txt" -i "$OUT/audio-timed.wav" \
  -vf "fps=30,scale=$W:$H:force_original_aspect_ratio=decrease,pad=$W:$H:(ow-iw)/2:(oh-ih)/2,setsar=1,format=yuv420p" -c:v libx264 -preset medium -crf 20 \
  -c:a aac -b:a 160k -shortest "$OUT/ammonite-real-full.mp4"
B_END=$(awk -v c="$CUT" 'BEGIN {printf "%.2f", c - 1}')
S_START=$(awk -v c="$CUT" 'BEGIN {v = c - 4; if (v < 0) v = 0; printf "%.2f", v}')
ffmpeg -nostdin -loglevel error -y -i "$OUT/ammonite-real-full.mp4" -t "$B_END" -c:v libx264 -crf 20 -c:a aac -b:a 160k "$OUT/ammonite-real-boot.mp4"
ffmpeg -nostdin -loglevel error -y -ss "$S_START" -i "$OUT/ammonite-real-full.mp4" -c:v libx264 -crf 20 -c:a aac -b:a 160k "$OUT/ammonite-real-shutdown.mp4"
rm -rf "$OUT/frames" "$OUT/vars.fd"
ls -l "$OUT"/*.mp4
