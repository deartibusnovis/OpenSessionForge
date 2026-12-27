#!/usr/bin/env python3
"""Salvaschermo finto per le prove su Linux (serve python3-gi): prende il nome indicato sul bus di
sessione e annuncia che lo schermo e' bloccato, come GNOME e KDE Plasma.

Uso: finto_salvaschermo.py org.gnome.ScreenSaver /org/gnome/ScreenSaver
"""

import sys

from gi.repository import Gio, GLib

nome, percorso = sys.argv[1:]
ciclo = GLib.MainLoop()
errori = []


def annuncia(bus, _):
    bus.emit_signal(None, percorso, nome, "ActiveChanged", GLib.Variant("(b)", (True,)))
    bus.flush_sync()
    ciclo.quit()


def perso(*_):
    errori.append(f"{nome}: nome non ottenuto, c'e' gia' un salvaschermo vero?")
    ciclo.quit()


Gio.bus_own_name(Gio.BusType.SESSION, nome, Gio.BusNameOwnerFlags.NONE, None, annuncia, perso)
ciclo.run()
sys.exit("\n".join(errori) or 0)
