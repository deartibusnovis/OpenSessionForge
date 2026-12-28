#!/usr/bin/env python3
"""Riapre le finestre ridotte a icona, per le prove su Linux (X11, serve python3-gi)."""

import gi

gi.require_version("Gdk", "3.0")
from gi.repository import Gdk

for finestra in Gdk.Screen.get_default().get_window_stack():
    finestra.deiconify()
Gdk.Display.get_default().sync()
