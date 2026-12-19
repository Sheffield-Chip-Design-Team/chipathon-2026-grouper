import serial, subprocess, time, random, re, socket, sys, os, glob
# usage: soak.py N [SEED] [IMAGE]   (OpenOCD running with its tcl port on 6666, board in the ROM bootloader)
N = int(sys.argv[1]); SEED = int(sys.argv[2]) if len(sys.argv) > 2 else 1
HERE = os.path.dirname(os.path.abspath(__file__))
IMAGE = sys.argv[3] if len(sys.argv) > 3 else os.path.join(HERE, '..', '..', 'sw', 'build', 'firmware.bin')
random.seed(SEED)
REPO = os.path.abspath(os.path.join(HERE, '..', '..'))
BAUD = int(os.environ.get('BAUD', 19200))
PORT = os.environ.get('PORT') or glob.glob('/dev/serial/by-id/usb-Digilent_*-if01-port0')[0]
def golden(n):
    M = 0xffffffff; x = (0x1234567 + n) & M; buf = []
    for i in range(64): buf.append(x); x = (x*1103515245 + 12345) & M
    s = 0
    for i in range(64): s = (s + (buf[i] ^ ((i*2654435761) & M))) & M
    return (s + ((n*977) & M)//13 + ((n*31) & M) % 7) & M
def ocd(cmd):
    s = socket.create_connection(('127.0.0.1', 6666)); s.sendall(cmd.encode() + b'\x1a'); r = b''
    while not r.endswith(b'\x1a'): r += s.recv(4096)
    s.close(); return r[:-1].decode()
fails = []; stats = {'ok': 0}
for it in range(N):
    # 1. reset into the ROM bootloader by clearing the bank-switch register (skip first: fresh bitstream)
    if it: ocd('mww 0x7ffffffc 0')
    time.sleep(0.3)
    # 2. load + verify the image through the UART bootloader
    r = subprocess.run(['python3', REPO + '/sw/scripts/load_fw.py', '--port', PORT, '--no-boot', '--quiet', '--baud', str(BAUD),
                        '--timeout', '3', IMAGE], capture_output=True, text=True)
    if r.returncode:
        fails.append((it, 'load', (r.stdout + r.stderr)[-120:])); 
        continue
    # 3. boot and check output
    s = serial.Serial(PORT, BAUD, timeout=0.1); s.reset_input_buffer(); s.write(b'B'); s.flush()
    t = time.time(); out = b''
    run = random.uniform(0.3, 1.5)          # reset lands at a random point, often mid-print
    while time.time() - t < run: out += s.read(256)
    s.close()
    lines = [l for l in out.decode(errors='replace').split('\n')[:-1]]  # last line may be cut by the reset
    good = [re.fullmatch(r'SOAK (\d+) ([0-9a-f]{8})', l) for l in lines]
    ok = bool(good) and all(g for g in good)
    if ok:
        ok = all(int(g.group(1)) == i and int(g.group(2), 16) == golden(i) for i, g in enumerate(good))
    if ok and len(lines) >= 3: stats['ok'] += 1
    else: fails.append((it, 'run', repr(out[:160])))
    print(f'iter {it}: {len(lines)} lines in {run:.2f}s', 'ok' if ok else 'BAD', flush=True)
print(f'RESULT: {stats["ok"]}/{N} ok, failures: {len(fails)}')
for f in fails[:10]: print(f)
