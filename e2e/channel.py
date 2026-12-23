"""Serves an M3U tuner with one live MPEG-2 channel carrying CEA-608 captions, which are made up."""
import os, subprocess, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST, PORT, FFMPEG = sys.argv[1], 8099, os.environ.get('FFMPEG', 'ffmpeg')
SECONDS, FPS = 60, 30


def parity(b):
    return b if bin(b).count('1') % 2 else b | 0x80


def caption_pairs():
    """A pop-on caption every three seconds, shown for two."""
    pairs = [(0x80, 0x80)] * (SECONDS * FPS)
    for n, start in enumerate(range(0, SECONDS * FPS - 90, 90), 1):
        text = f'CAPTION TEST {n:02}'
        codes = [(0x14, 0x20)] * 2 + [(0x14, 0x2e)] * 2 + [(0x14, 0x60)] * 2
        codes += [(ord(text[i]), ord((text + ' ')[i + 1])) for i in range(0, len(text), 2)]
        codes += [(0x14, 0x2f)] * 2
        for i, (a, b) in enumerate(codes):
            pairs[start + i] = (parity(a), parity(b))
        pairs[start + 85] = pairs[start + 86] = (parity(0x14), parity(0x2c))
    return pairs


def build():
    subprocess.run([FFMPEG, '-v', 'error', '-y', '-f', 'lavfi', '-i', f'testsrc2=s=1280x720:r={FPS}:d={SECONDS}',
                    '-c:v', 'mpeg2video', '-pix_fmt', 'yuv420p', '-b:v', '6M', '-bf', '0', '-g', '15', 'plain.m2v'], check=True)
    data, out, pairs = open('plain.m2v', 'rb').read(), bytearray(), iter(caption_pairs())
    # User data belongs between the extensions of a picture and its first slice
    pos = 0
    while (picture := data.find(b'\0\0\1\0', pos)) >= 0:
        slice_start = data.find(b'\0\0\1\1', picture)
        a, b = next(pairs)
        out += data[pos:slice_start] + b'\0\0\1\xb2GA94\x03' + bytes([0x41, 0xff, 0xfc, a, b, 0xff])
        pos = slice_start
    out += data[pos:]
    open('captioned.m2v', 'wb').write(out)
    subprocess.run([FFMPEG, '-v', 'error', '-y', '-r', str(FPS), '-i', 'captioned.m2v', '-f', 'lavfi', '-i',
                    f'sine=frequency=220:sample_rate=48000:d={SECONDS}', '-c:v', 'copy', '-bsf:v', f'setts=ts=N/{FPS}/TB', '-c:a', 'ac3', '-shortest',
                    '-f', 'mpegts', 'channel.ts'], check=True)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        if self.path.endswith('.m3u'):
            self.end_headers()
            self.wfile.write(f'#EXTM3U\n#EXTINF:-1 tvg-chno="1.1" tvg-name="Caption Test",Caption Test\n'
                             f'http://{HOST}:{PORT}/channel.ts\n'.encode())
            return
        self.send_header('Content-Type', 'video/mp2t')
        self.end_headers()
        process = subprocess.Popen([FFMPEG, '-v', 'error', '-re', '-stream_loop', '-1', '-i', 'channel.ts',
                                    '-c', 'copy', '-f', 'mpegts', 'pipe:1'], stdout=subprocess.PIPE)
        try:
            while chunk := process.stdout.read(65536):
                self.wfile.write(chunk)
        except OSError:
            pass
        finally:
            process.kill()


build()
print('ready', flush=True)
ThreadingHTTPServer(('0.0.0.0', PORT), Handler).serve_forever()
