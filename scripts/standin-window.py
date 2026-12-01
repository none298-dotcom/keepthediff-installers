#!/usr/bin/env python3
"""A plain window in the app window's place, so the payment window's placement can be seen inside something. NOT the app."""
import gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, GLib

w = Gtk.Window(title="Keep the Diff (stand-in window for placement)")
w.set_default_size(1200, 860)
w.move(120, 60)
label = Gtk.Label(label="Stand-in for the app window")
label.set_margin_top(30)
w.add(label)
w.connect("destroy", Gtk.main_quit)
GLib.timeout_add_seconds(180, Gtk.main_quit)
w.show_all()
Gtk.main()
