#!/usr/bin/python3 -IS
"""Miniaturas de ficheros para las carpetas del dock.

miniaturas.py ruta…  escribe una línea JSON por fichero, según van saliendo:
{"p": ruta, "t": miniatura o ""}. Usa la caché de freedesktop
(~/.cache/thumbnails), la misma de Luna y Nautilus, y los programas de
/usr/share/thumbnailers para las que falten, encerrados en bwrap: lo que hay en
una carpeta de descargas no es de fiar.
"""
import os
import sys
from _md5 import md5

CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "thumbnails")
# Lo que GLib deja sin escapar en una ruta, que es lo que da nombre a la caché.
PLAIN = frozenset(b"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!$&'()*+,-./:=@_~")
FAILED = os.path.join(CACHE, "fail", "julss-dock")
SIZE = 256
MAX_BYTES = {"image": 150 << 20, "application": 150 << 20}
TIMEOUT = 20
PNG = b"\x89PNG\r\n\x1a\n"


def load():
    """Lo que solo hace falta para hacer miniaturas, no para encontrarlas."""
    global glob, shlex, shutil, struct, subprocess, tempfile, zlib, ThreadPoolExecutor, Gio, GLib
    import glob, shlex, shutil, struct, subprocess, tempfile, zlib
    from concurrent.futures import ThreadPoolExecutor
    # Con -S arranca en la mitad de tiempo, pero gi está entre lo que no carga.
    import site
    site.main()
    from gi.repository import Gio, GLib


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


def cached_mtime(path):
    """El Thumb::MTime de un PNG de la caché, o None."""
    try:
        with open(path, "rb") as f:
            head = f.read(64 * 1024)
    except OSError:
        return None
    if not head.startswith(PNG):
        return None
    at = 8
    while at + 12 <= len(head):
        size = int.from_bytes(head[at:at + 4], "big")
        kind = head[at + 4:at + 8]
        if kind in (b"IDAT", b"IEND"):
            return None
        data = head[at + 8:at + 8 + size]
        if kind in (b"tEXt", b"iTXt") and data.startswith(b"Thumb::MTime\0"):
            value = data[13:]
            if kind == b"iTXt":
                value = value.rsplit(b"\0", 1)[-1]
            try:
                return int(float(value))
            except ValueError:
                return None
        at += 12 + size
    return None


def save(png, target, uri, mtime):
    """Guarda el PNG en la caché con los datos que pide la norma."""
    end = 8 + 12 + struct.unpack(">I", png[8:12])[0]
    text = chunk(b"tEXt", b"Thumb::URI\0" + uri.encode("ascii", "replace")) + chunk(b"tEXt", b"Thumb::MTime\0%d" % mtime)
    os.makedirs(os.path.dirname(target), mode=0o700, exist_ok=True)
    handle, temp = tempfile.mkstemp(dir=os.path.dirname(target), suffix=".png")
    with os.fdopen(handle, "wb") as f:
        f.write(png[:end] + text + png[end:])
    os.replace(temp, target)


def thumbnailers():
    """Los programas que saben hacer miniaturas, por tipo."""
    found = {}
    folders = [GLib.get_user_data_dir()] + GLib.get_system_data_dirs()
    for folder in reversed(folders):
        for path in sorted(glob.glob(os.path.join(folder, "thumbnailers", "*.thumbnailer"))):
            entry = GLib.KeyFile()
            try:
                entry.load_from_file(path, GLib.KeyFileFlags.NONE)
                command = entry.get_string("Thumbnailer Entry", "Exec")
                types = entry.get_string("Thumbnailer Entry", "MimeType")
            except GLib.Error:
                continue
            if shutil.which(shlex.split(command)[0]):
                for kind in types.split(";"):
                    if kind:
                        found[kind] = command
    return found


def make(command, path, uri):
    """Los bytes de la miniatura que hace el programa, o None."""
    with tempfile.TemporaryDirectory(prefix="julss-dock-") as folder:
        output = os.path.join(folder, "out.png")
        values = {"%i": path, "%u": uri, "%o": output, "%s": str(SIZE), "%%": "%"}
        args = [values.get(word, word) for word in shlex.split(command)]
        if shutil.which("bwrap"):
            args = ["bwrap", "--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc", "--tmpfs", "/tmp",
                    "--tmpfs", GLib.get_user_runtime_dir(), "--ro-bind", path, path, "--bind", folder, folder,
                    "--unshare-all", "--die-with-parent", "--new-session", "--"] + args
        try:
            subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=TIMEOUT, check=True)
            with open(output, "rb") as f:
                png = f.read()
        except (OSError, subprocess.SubprocessError):
            return None
        return png if png.startswith(PNG) and len(png) > 60 else None


def address(path):
    return "file://" + "".join(chr(c) if c in PLAIN else f"%{c:02X}" for c in os.fsencode(path))


def find(path):
    """(miniatura, lo que hace falta para hacerla): una de las dos, o ninguna."""
    try:
        info = os.stat(path)
    except OSError:
        return "", None
    mtime = int(info.st_mtime)
    uri = address(path)
    name = md5(uri.encode()).hexdigest() + ".png"
    for size in ("large", "x-large", "xx-large"):
        cached = os.path.join(CACHE, size, name)
        if cached_mtime(cached) == mtime:
            return cached, None
    if cached_mtime(os.path.join(FAILED, name)) == mtime:
        return "", None
    return "", (path, uri, name, mtime, info.st_size)


def create(job, programs):
    path, uri, name, mtime, size = job
    kind = Gio.content_type_guess(path, None)[0] or ""
    command = programs.get(kind)
    limit = MAX_BYTES.get(kind.split("/")[0])
    if not command or size == 0 or (limit and size > limit):
        return ""
    png = make(command, path, uri)
    if png:
        target = os.path.join(CACHE, "large", name)
        save(png, target, uri, mtime)
        return target
    # Un fichero a medio descargar se volverá a intentar cuando cambie.
    pixel = PNG + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"\0" * 5)) + chunk(b"IEND", b"")
    save(pixel, os.path.join(FAILED, name), uri, mtime)
    return ""


def report(path, found):
    # De una sola escritura, que los hilos no se pisen. Una ruta es texto con
    # cualquier cosa menos NUL; json solo se carga si hay algo que escapar.
    sys.stdout.write(quote(path, found) + "\n")
    sys.stdout.flush()


def quote(path, found):
    def text(value):
        if value.isprintable() and '"' not in value and "\\" not in value:
            return '"' + value + '"'
        import json
        return json.dumps(value)
    return '{"p": ' + text(path) + ', "t": ' + text(found) + "}"


def work(job, programs):
    try:
        found = create(job, programs)
    except Exception as error:  # una mala no deja sin las demás
        print(f"miniaturas: {job[0]}: {error}", file=sys.stderr)
        found = ""
    report(job[0], found)


def main():
    missing = []
    for path in sys.argv[1:]:
        found, job = find(path)
        if job:
            missing.append(job)
        else:
            report(path, found)
    if not missing:
        return
    os.nice(10)
    load()
    programs = thumbnailers()
    with ThreadPoolExecutor(max_workers=3) as pool:
        for job in missing:
            pool.submit(work, job, programs)


main()
