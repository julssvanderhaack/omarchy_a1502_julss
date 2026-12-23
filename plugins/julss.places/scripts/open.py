#!/usr/bin/env python3
"""Abre una carpeta en el explorador de archivos predeterminado del sistema.

Si en el workspace actual ya hay una ventana suya, en una pestaña de esa ventana;
si no (aunque la haya en otros), en una ventana nueva.

Uso: open.py [--dry-run] <ruta o URI>
"""
import configparser
import glob
import json
import os
import pathlib
import shlex
import shutil
import subprocess
import sys
import time

DRY_RUN = False

# Opción de cada explorador para forzar una ventana nueva. En los que no están se
# mira la acción "new-window" de su .desktop.
NEW_WINDOW_FLAGS = {
    "luna": ["--new-window"],
    "nautilus": ["--new-window"],
    "dolphin": ["--new-window"],
    "thunar": ["--window"],
    "nemo": [],  # sin opciones ya abre otra ventana
}


def output(*argv):
    return subprocess.run(argv, capture_output=True, text=True, timeout=5).stdout


def hypr(what):
    return json.loads(output("hyprctl", what, "-j"))


def launch(argv):
    if shutil.which("uwsm-app"):
        argv = ["uwsm-app", "--", *argv]
    if DRY_RUN:
        print(shlex.join(argv))
        return
    subprocess.Popen(argv, start_new_session=True, stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


class Manager:
    """El explorador predeterminado, según su .desktop."""

    def __init__(self):
        name = output("xdg-mime", "query", "default", "inode/directory").strip()
        home = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
        dirs = os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"
        paths = [os.path.join(d, "applications", name) for d in [home, *dirs.split(":")]]
        path = next(p for p in paths if name and os.path.isfile(p))

        desktop = configparser.RawConfigParser(strict=False, delimiters=("=",))
        desktop.optionxform = str
        desktop.read(path, encoding="utf-8")
        entry = desktop["Desktop Entry"]
        self.argv = shlex.split(entry["Exec"])
        app_id = name.removesuffix(".desktop").lower()
        self.key = app_id.split(".")[-1]  # org.gnome.Nautilus -> nautilus
        self.classes = {app_id, self.key, entry.get("StartupWMClass", app_id).lower()}

        self.new_flags = NEW_WINDOW_FLAGS.get(self.key)
        if self.new_flags is None:
            action = desktop.get("Desktop Action new-window", "Exec", fallback="")
            self.new_flags = [w for w in shlex.split(action) if w.startswith("--new")]

    def command(self, target, flags=()):
        argv, placed = [], False
        flags = [f for f in flags if f not in self.argv]
        for word in self.argv:
            if word.startswith(("%", "@@")) and flags:
                argv += flags
                flags = []
            if word in ("%u", "%U", "%f", "%F"):
                argv.append(target)
                placed = True
            elif not (len(word) == 2 and word[0] == "%"):
                argv.append(word)
        return argv + list(flags) + ([] if placed else [target])


def window_here(manager):
    """La ventana del explorador usada más recientemente en el workspace a la vista."""
    monitor = next(m for m in hypr("monitors") if m["focused"])
    special = monitor["specialWorkspace"]["name"]
    workspace = special or monitor["activeWorkspace"]["name"]
    found = [c for c in hypr("clients")
             if c["mapped"] and c["workspace"]["name"] == workspace
             and manager.classes & {c["class"].lower(), c["initialClass"].lower()}]
    return min(found, key=lambda c: c["focusHistoryID"], default=None)


def focus(window, ready):
    """Enfoca la ventana y espera a que `ready`. Insiste: el panel, al cerrarse, puede
    devolver el foco a otra."""
    if DRY_RUN:
        print("enfocar", window["address"], window["title"])
        return True
    action = 'hl.dsp.focus({ window = "address:%s" })' % window["address"]
    for _ in range(10):
        output("hyprctl", "dispatch", action)
        time.sleep(0.1)
        if ready():
            return True
    return False


def open_tab(manager, window, target):
    """Una pestaña en `window`. False si no se ha podido."""
    def focused():
        return hypr("activewindow").get("address") == window["address"]

    if manager.key == "luna":
        # Luna abre lo que le llega en la última ventana usada y apunta cuál es.
        doors = glob.glob("%s/luna-%d-*/%d.sock" % (
            os.environ.get("XDG_RUNTIME_DIR", "/tmp"), os.getuid(), window["pid"]))
        if not doors:
            return False
        last = os.path.join(os.path.dirname(doors[0]), "ultima")

        def is_last():
            try:
                with open(last) as f:
                    return f.read().strip() == str(window["pid"])
            except OSError:
                return False

        if not focus(window, lambda: focused() and is_last()):
            return False
        launch(manager.command(target))
        return True

    if not focus(window, focused):
        return False
    if manager.key == "dolphin":
        url = pathlib.Path(target).as_uri() if target.startswith("/") else target
        call = ["busctl", "--user", "call", "org.kde.dolphin-%d" % window["pid"],
                "/dolphin/Dolphin_1", "org.kde.dolphin.MainWindow", "openDirectories",
                "asb", "1", url, "false"]
        if DRY_RUN:
            print(shlex.join(call))
            return True
        return subprocess.run(call, capture_output=True, timeout=5).returncode == 0
    if manager.key == "nemo":
        launch(manager.command(target, ["--existing-window", "--tabs"]))
    elif manager.key == "thunar":
        launch(manager.command(target))  # en pestaña si así está en sus preferencias
    else:
        # Nautilus no deja pedir una pestaña desde fuera: reutiliza la ventana. Los
        # demás, lo que haga cada uno.
        launch(["gio", "open", target])
    return True


def main():
    global DRY_RUN
    args = sys.argv[1:]
    if args[:1] == ["--dry-run"]:
        DRY_RUN = True
        args = args[1:]
    if len(args) != 1 or not args[0]:
        sys.exit("uso: open.py [--dry-run] <ruta o URI>")
    target = args[0]
    try:
        manager = Manager()
        try:
            window = window_here(manager)
        except Exception as error:
            print("open.py:", error, file=sys.stderr)
            window = None
        if window is None or not open_tab(manager, window, target):
            launch(manager.command(target, manager.new_flags))
    except Exception as error:
        print("open.py:", repr(error), file=sys.stderr)
        launch(["gio", "open", target])


if __name__ == "__main__":
    main()
